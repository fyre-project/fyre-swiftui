import Foundation
import Observation
import os
import FyreBridge

/// Synchronizes SwiftUI navigation state (`NavigationStack`, sheets, and
/// full-screen covers) with engine-driven ``FyreNavigationEvent`` transitions
/// and keeps the pages that the user can come back to.
@Observable
@MainActor
public final class NavigationCoordinator {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    private static let logger = Logger(subsystem: "FyreSwiftUI", category: "Navigation")

    /// Represents a single entry in the native navigation hierarchy.
    ///
    /// Equality and hashing use only the stable ``id`` so metadata updates such as
    /// `sameDocumentReplace` updating `url` or `title` never tear down mounted SwiftUI
    /// `NavigationStack` destinations or modals.
    public struct StackEntry: Identifiable, Hashable, Sendable {
        public let id: String
        public let entryIndex: Int
        public let url: URL
        public var title: String?
        public let presentationHint: FyrePresentationHint?

        public init(
            id: String,
            entryIndex: Int,
            url: URL,
            title: String? = nil,
            presentationHint: FyrePresentationHint? = nil
        ) {
            self.id = id
            self.entryIndex = entryIndex
            self.url = url
            self.title = title
            self.presentationHint = presentationHint
        }

        public static func == (lhs: StackEntry, rhs: StackEntry) -> Bool {
            lhs.id == rhs.id
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(id)
        }
    }

    /// Entries pushed onto the client's own stack after ``rootEntry``. Those in a stack further inside a page are in
    /// ``innerStacks``.
    public var path: [StackEntry] = [] {
        didSet {
            guard !isApplyingEngineNavigation, path.count < oldValue.count else { return }
            userHasLeftPlace { $0.path = oldValue }
        }
    }

    /// The root entry of the current navigation stack, if loaded.
    public private(set) var rootEntry: StackEntry?

    /// The stacks inside of a page in which the user has opened other pages.
    private(set) var innerStacks: [FyreInnerStack] = []

    /// For each place with such stacks, the last page that has been opened there. It also draws what is around them.
    private var frontEntries: [StackEntry.ID: StackEntry] = [:]

    /// The page in another inner stack that the user has gone to, until the engine has followed.
    private var nextEntry: StackEntry?

    /// What is in front of everything else: the first page of a cover, of a sheet or of the client's own stack.
    var topPlace: StackEntry? { activeFullScreenCover ?? activeSheet ?? path.last ?? rootEntry }

    /// Everything that is in front of each other, from the top.
    var places: [StackEntry] {
        [activeFullScreenCover, activeSheet].compactMap(\.self) + path.reversed() + [rootEntry].compactMap(\.self)
    }

    /// The page that the user can use.
    var topEntry: StackEntry? { nextEntry ?? topPlace.map(frontEntry) }

    /// The page whose elements a place shows around its inner stacks: its own page, or one that has been opened inside.
    func frontEntry(of place: StackEntry) -> StackEntry { frontEntries[place.id] ?? place }

    /// The address of the page on top.
    var activeURL: URL? { topEntry?.url }

    /// Currently presented modal sheet entry, if any.
    public var activeSheet: StackEntry? {
        didSet {
            guard !isApplyingEngineNavigation, oldValue != nil, activeSheet == nil else { return }
            userHasLeftPlace { $0.sheet = oldValue }
        }
    }

    /// Currently presented full-screen cover entry, if any.
    public var activeFullScreenCover: StackEntry? {
        didSet {
            guard !isApplyingEngineNavigation, oldValue != nil, activeFullScreenCover == nil else { return }
            userHasLeftPlace { $0.cover = oldValue }
        }
    }

    /// The current history entry index reported by the engine.
    public private(set) var currentEntryIndex: Int = 0

    /// The entry key of the most recently committed engine document.
    public private(set) var activeCommittedEntryKey: String?

    /// The pages that the user can come back to. The one that was covered last is at the end.
    private var coveredPages: [FyreCoveredPage] = []

    /// The views that pages have opened in front of themselves, in the order in which that happened.
    var openedViews: [FyreOpenedView] = []

    var coveredRoots: [FyreNode] { coveredPages.map(\.root) }

    /// How many covered pages the client keeps.
    public var coveredPageCount: Int { coveredPages.count }

    /// How many covered pages the client keeps at most. An older one is empty until the engine has sent it again.
    @ObservationIgnored
    public var maxCoveredPages: Int = 16 {
        didSet { dropOldestPages() }
    }

    /// Callback invoked when an external URL should be opened outside the engine.
    @ObservationIgnored
    public var onOpenExternalURL: (@MainActor (URL) -> Void)?

    /// Callback invoked when `window.open` requests a new window/tab.
    @ObservationIgnored
    public var onWindowOpen: (@MainActor (URL) -> Void)?

    /// Lets the engine follow the user.
    @ObservationIgnored
    var onMove: ((Move) -> Void)?

    /// Tells the engine that nobody can come back to a page any more, although the user has not gone back from it.
    @ObservationIgnored
    var onForget: ((StackEntry.ID) -> Void)?

    @ObservationIgnored
    private var isApplyingEngineNavigation: Bool = false

    /// What the user sees, and what is below.
    private struct Stack {
        var root: StackEntry?
        var path: [StackEntry]
        var sheet: StackEntry?
        var cover: StackEntry?
        var innerStacks: [FyreInnerStack]
        var frontEntries: [StackEntry.ID: StackEntry]
        var nextEntry: StackEntry?

        var places: [StackEntry] { [cover, sheet].compactMap(\.self) + path.reversed() + [root].compactMap(\.self) }

        /// The page that the user can use.
        var top: StackEntry? { nextEntry ?? places.first.map { frontEntries[$0.id] ?? $0 } }

        /// Every page that a stack shows, or to which it goes back, the upper ones first. Some are there twice.
        var pages: [StackEntry] {
            places.flatMap { place -> [StackEntry] in
                let stacks = innerStacks.filter { $0.placeID == place.id && !$0.path.isEmpty }
                let front = place == places.first ? top : frontEntries[place.id]
                return stacks.flatMap { $0.path.reversed() + [$0.first] } + [front, place].compactMap(\.self)
            }
        }

        /// Takes a place away, and everything in front of it.
        mutating func close(_ place: StackEntry) {
            nextEntry = nil
            for one in places {
                if one == cover { cover = nil } else if one == sheet { sheet = nil } else { _ = path.popLast() }
                if one == place { return }
            }
        }

        /// Takes away all but `count` pages in front of the first one of an inner stack.
        mutating func goBack(inInnerStack id: FyreNodeID, to count: Int) {
            guard let index = innerStacks.firstIndex(where: { $0.id == id }) else { return }
            innerStacks[index].path.removeSubrange(count...)
            nextEntry = innerStacks[index].path.last ?? innerStacks[index].first
        }

        /// Puts another page in the place of an old one, wherever that is. `keepsStacks` says whether it has the same stacks inside.
        mutating func replace(_ old: StackEntry.ID, with new: StackEntry, keepsStacks: Bool = true) {
            func renamed(_ entry: StackEntry) -> StackEntry { entry.id == old ? new : entry }
            root = root.map(renamed)
            path = path.map(renamed)
            sheet = sheet.map(renamed)
            cover = cover.map(renamed)
            nextEntry = nextEntry.map(renamed)
            guard keepsStacks else { return }
            innerStacks = innerStacks.map { $0.replacing(old, with: new) }
            frontEntries = frontEntries.mapValues(renamed)
            if let front = frontEntries.removeValue(forKey: old) { frontEntries[new.id] = front }
        }

        /// The same, once the engine shows the page to which the user has gone.
        func settled(at entry: StackEntry) -> Stack {
            var stack = self
            stack.replace(entry.id, with: entry)
            stack.nextEntry = nil
            if let place = places.first { stack.frontEntries[place.id] = place == entry ? nil : entry }
            return stack
        }
    }

    private var stack: Stack {
        Stack(
            root: rootEntry, path: path, sheet: activeSheet, cover: activeFullScreenCover, innerStacks: innerStacks,
            frontEntries: frontEntries, nextEntry: nextEntry
        )
    }

    private func show(_ stack: Stack) {
        let wasApplying = isApplyingEngineNavigation
        isApplyingEngineNavigation = true
        defer { isApplyingEngineNavigation = wasApplying }
        // A view that follows one of these does not have to run again for the others.
        if path != stack.path { path = stack.path }
        if activeSheet != stack.sheet { activeSheet = stack.sheet }
        if activeFullScreenCover != stack.cover { activeFullScreenCover = stack.cover }
        if innerStacks != stack.innerStacks { innerStacks = stack.innerStacks }
        if frontEntries != stack.frontEntries { frontEntries = stack.frontEntries }
        if nextEntry != stack.nextEntry { nextEntry = stack.nextEntry }
        currentEntryIndex = stack.top.map { history[$0.id] ?? $0.entryIndex } ?? 0
    }

    /// Where the user goes, and which pages no stack shows any more after that, the upper ones first.
    struct Move: Equatable {
        let entry: StackEntry
        let left: [StackEntry.ID]
    }

    /// A step of the user that the engine has not answered yet.
    private struct Step {
        let move: Move
        /// What the user sees after it.
        let stack: Stack
        /// Whether the page stays until the engine has agreed.
        var isHeld: Bool
        /// Whether the engine knows of it.
        var isSent = false
        /// Whether the engine has gone elsewhere since. It can still answer, but maybe it never does.
        var isLate = false
    }

    @ObservationIgnored
    private var steps: [Step] = []

    /// What the user has seen before these steps. `nil` if none of them has moved anything yet.
    @ObservationIgnored
    private var stackBeforeSteps: Stack?

    var isHoldingStep: Bool { steps.contains(where: \.isHeld) }

    /// The first entry of the page that can ask before the user leaves it (client-spec 9.5). `nil` if none can.
    var entryThatCanAsk: Int?

    /// What the engine says instead of the place of a page that is outside of the history.
    private static let outsideOfHistory = Int(Int32.max)

    /// The pages in the history of the engine, and where they are. As in a browser, a new page drops those after it, but another stack
    /// can still show them (client-spec 9.1).
    @ObservationIgnored
    private var history: [StackEntry.ID: Int] = [:]

    /// The inner stack in which each page was last, as it was then. A page that covers everything has none.
    @ObservationIgnored
    private var lastStacks: [StackEntry.ID: FyreInnerStack] = [:]

    /// The place of the ``activeCommittedEntryKey`` in the history.
    @ObservationIgnored
    private var committedEntryIndex: Int = 0

    @ObservationIgnored
    private var syntheticKeyCounter: UInt64 = 0

    public init(maxCoveredPages: Int = 16) {
        self.maxCoveredPages = maxCoveredPages
    }

    /// The entry key currently active at the top of the visual hierarchy.
    public var activeEntryKey: String? { topEntry?.id }

    // MARK: - Engine-Driven Navigation

    /// Processes a navigation event of the engine, and keeps the page with `currentRoot`, which the user leaves.
    public func handleNavigationEvent(_ event: FyreNavigationEvent, currentRoot: FyreNode?) {
        handleNavigationEvent(event) { currentRoot.map { ($0, activeURL, FyrePageFiles()) } }
    }

    /// Processes a navigation event of the engine.
    ///
    /// `leavePage` returns the page that the user leaves, if that has not been ``cover(_:)``ed yet. Nothing calls it if
    /// the user stays on the page, or cannot come back to it. `sharedStack` returns the ``FyreNode/viewID`` of the stack that
    /// the user is in, if the page of the engine has the same one.
    @discardableResult
    func handleNavigationEvent(
        _ event: FyreNavigationEvent,
        sharedStack: () -> FyreNodeID? = { nil },
        leavePage: () -> (root: FyreNode, url: URL?, files: FyrePageFiles)?
    ) -> Arrival {
        isApplyingEngineNavigation = true
        defer {
            isApplyingEngineNavigation = false
            sendSteps()
        }

        let known = knownPages
        let entry = StackEntry(
            id: key(of: event), entryIndex: event.entryIndex, url: event.url, title: event.title, presentationHint: event.presentationHint
        )
        let answer = event.kind == .sameDocumentReplace ? nil : steps.lastIndex { $0.isSent && $0.move.entry == entry }
        if let answer, steps[answer].isHeld {
            // The engine has agreed. From here on, this is a step like any other.
            takeHeldStep()
        } else if event.kind == .sameDocumentTraverse, answer == nil, entry.id == activeCommittedEntryKey {
            // It ends where it began. The user has left the page already.
            undoSteps()
        }

        let isInPlace = history[entry.id] == event.entryIndex
        // One that comes back from outside of the history has another place there now.
        let isKnown = isInPlace || answer != nil || known.contains(entry.id)
        let isReplacement = !history.isEmpty && event.entryIndex == committedEntryIndex && (isInPlace || !isKnown)
        if !isReplacement, event.presentationHint != .popToRoot, maxCoveredPages > 0,
           let key = activeCommittedEntryKey ?? activeEntryKey, key != entry.id, let page = leavePage()
        {
            cover(page.root, url: page.url, files: page.files)
        }
        if event.presentationHint == .popToRoot {
            history = [:]
        } else if !isInPlace {
            // What came after it is no longer in the history.
            history = history.filter { isReplacement ? $0.value != event.entryIndex : $0.value < event.entryIndex }
        }
        history[entry.id] = event.entryIndex
        defer { forgetPages(from: known) }
        if isKnown { replace(entry.id, with: entry) }

        if stackBeforeSteps != nil, event.kind == .sameDocumentReplace {
            // The user has already gone on from the page that changes its address.
            if let key = activeCommittedEntryKey, key != entry.id { replace(key, with: entry) }
            activeCommittedEntryKey = entry.id
            return .whereItWas
        }
        let step = answer.map { steps[$0] }
        if let answer, let step {
            steps.removeSubrange(...answer)
            if stackBeforeSteps != nil, entry != topEntry || steps.contains(where: { !$0.isHeld }) {
                // The user has already gone on from there. If they are back by now, the engine can also have skipped the steps between.
                stackBeforeSteps = (entry == topEntry ? stack : step.stack).settled(at: entry)
                activeCommittedEntryKey = entry.id
                committedEntryIndex = event.entryIndex
                Self.logger.debug("Passed index \(event.entryIndex) on the way to \(self.currentEntryIndex)")
                return .whereItWas
            }
        }
        // From here on, the user sees what the engine has. The answer to an earlier step can still come.
        if event.kind != .sameDocumentReplace {
            // The engine has gone elsewhere by itself. A step of which it has not heard is over then.
            if step == nil { steps.removeAll { !$0.isSent } }
            for index in steps.indices { (steps[index].isHeld, steps[index].isLate) = (false, true) }
        }
        stackBeforeSteps = nil

        let sharedStack = sharedStack()
        // A page that is not new appears where it was. If that is gone, or if it covered everything there, it does so now.
        let hasCoveredAll = isKnown && lastStacks[entry.id] == nil
        var arrival = Arrival.whereItWas
        let left = isReplacement ? [] : leaveLaterPages(than: entry, step: step)
        if entry.presentationHint == .popToRoot {
            popToRoot(entry)
            arrival = sharedStack == nil ? .inFront : .inSharedStack
        } else if comeBack(to: entry, isFromUser: answer != nil) {
            // It is in the stack in which it was.
        } else if isReplacement {
            replaceFront(with: entry, keepsPlace: sharedStack != nil || event.kind == .sameDocumentReplace)
            if !isKnown { arrival = sharedStack == nil ? .inFront : .inSharedStack }
        } else if !isKnown, push(entry, onto: sharedStack) {
            arrival = .inSharedStack
        } else {
            showInFront(entry, isPush: !isKnown && event.kind == .sameDocumentPush)
            if !hasCoveredAll { arrival = .inFront }
        }
        // A step of the user names only pages that no stack shows any more.
        var gone = step == nil ? left : []
        if arrival == .inFront {
            // It gets views of its own. So it leaves the stack in which it was, further below.
            removeFromInnerStacks([entry.id])
            lastStacks[entry.id] = nil
            gone.insert(entry.id)
        }
        nextEntry = nil
        let places = Set(places.map(\.id))
        innerStacks.removeAll { !places.contains($0.placeID) }
        frontEntries = frontEntries.filter { places.contains($0.key) }
        if places.contains(entry.id) { frontEntries[entry.id] = nil }
        replaceFirstPages(in: gone)

        currentEntryIndex = event.entryIndex
        activeCommittedEntryKey = entry.id
        committedEntryIndex = event.entryIndex
        Self.logger.debug(
            "Navigation \(event.kind.rawValue, privacy: .public) -> index \(event.entryIndex) (\(event.url.schemeAndHost, privacy: .public))"
        )
        return arrival
    }

    /// Where the page of a navigation event has appeared.
    enum Arrival {
        case whereItWas
        /// Another page is in the stack that the user is in, and everything around that stays.
        case inSharedStack
        /// Another page covers everything, or takes the place of one that did.
        case inFront
    }

    // MARK: - Where the User Goes

    /// The user has taken a place away, for example with the back button. `restore` puts back what was there.
    private func userHasLeftPlace(_ restore: (inout Stack) -> Void) {
        var before = stack
        restore(&before)
        var after = stack
        after.nextEntry = nil
        // Without this, a cover on a sheet would open again on the page when the sheet closes.
        if before.sheet != nil, after.sheet == nil { after.cover = nil }
        go(from: before, to: after)
    }

    /// The user has gone back in an inner stack, so that `count` pages are left in front of its first one.
    func goBack(inInnerStack id: FyreNodeID, to count: Int) {
        guard let stack = innerStack(id), count < stack.path.count else { return }
        var after = self.stack
        after.goBack(inInnerStack: id, to: count)
        go(from: self.stack, to: after)
    }

    /// The user goes on with an inner stack, whose page the engine has left for one in another stack.
    func use(innerStack id: FyreNodeID) {
        guard let last = innerStack(id)?.path.last, last != topEntry else { return }
        var after = stack
        after.nextEntry = last
        go(from: stack, to: after, isBack: false)
    }

    /// Lets the engine follow the user. If a page that can ask is lost, the user sees everything as `before` until the engine has
    /// agreed.
    private func go(from before: Stack, to after: Stack, isBack: Bool = true) {
        guard let entry = after.top else { return }
        let left = isBack ? pagesLost(from: before, to: after) : []
        let isHeld = canAsk(beforeLeaving: left)
        show(isHeld ? before : after)
        // Somebody who taps twice wants to go back once.
        if isHeld, isHoldingStep { return }
        if !isHeld { stackBeforeSteps = stackBeforeSteps ?? before }
        steps.append(Step(move: Move(entry: entry, left: left), stack: after, isHeld: isHeld))
        sendSteps()
    }

    /// Lets the engine follow the user. A step waits while the engine still has another one to the same page. Its answer only names the
    /// page, and it can also skip steps, so nobody could say which of the two it means.
    private func sendSteps() {
        for index in steps.indices where !steps[index].isSent {
            let entry = steps[index].move.entry
            guard !steps[..<index].contains(where: { $0.move.entry == entry && !$0.isLate }) else { return }
            steps[index].isSent = true
            onMove?(steps[index].move)
        }
    }

    /// The pages that no stack shows any more after a step back, the upper ones first. Those that the step goes over count, too, even
    /// if no stack has shown them before, such as one on a sheet that a new page has closed.
    private func pagesLost(from before: Stack, to after: Stack) -> [StackEntry.ID] {
        var shown = Set(after.pages.map(\.id))
        let left = before.pages.map(\.id).filter { shown.insert($0).inserted }
        guard let target = after.top.flatMap({ history[$0.id] }) else { return left }
        let start = before.top.flatMap { history[$0.id] } ?? committedEntryIndex
        let hidden = history.filter { $0.value > target && $0.value <= start && !shown.contains($0.key) }
        return left + hidden.sorted { $0.value > $1.value }.map(\.key)
    }

    /// Shows the pages, the sheet and the cover again that the user has left, because the engine could not go there.
    func undoSteps() {
        steps.removeAll()
        guard let stackBeforeSteps else { return }
        self.stackBeforeSteps = nil
        show(stackBeforeSteps)
    }

    // MARK: - Pages That Can Ask

    /// Whether a page that can ask is lost if the user leaves a place, for example by closing a sheet.
    func canAsk(beforeLeaving place: StackEntry) -> Bool {
        // This comes first, so that a view does not follow the whole stack while no page can ask.
        guard entryThatCanAsk != nil else { return false }
        return canAsk { $0.close(place) }
    }

    /// The same for the way back from a page in an inner stack.
    func canAsk(beforeLeaving entry: StackEntry, inInnerStack id: FyreNodeID) -> Bool {
        guard entryThatCanAsk != nil, let count = innerStack(id)?.path.firstIndex(of: entry) else { return false }
        return canAsk { $0.goBack(inInnerStack: id, to: count) }
    }

    private func canAsk(before change: (inout Stack) -> Void) -> Bool {
        let before = stack
        var after = before
        change(&after)
        return canAsk(beforeLeaving: pagesLost(from: before, to: after))
    }

    private func canAsk(beforeLeaving pages: [StackEntry.ID]) -> Bool {
        guard let entryThatCanAsk else { return false }
        return pages.contains { history[$0] ?? Self.outsideOfHistory == entryThatCanAsk }
    }

    /// The user goes back, because the engine has agreed or says nothing.
    func takeHeldStep() {
        guard let index = steps.firstIndex(where: \.isHeld) else { return }
        steps[index].isHeld = false
        stackBeforeSteps = stackBeforeSteps ?? stack
        show(steps[index].stack)
    }

    /// The user stays. A step of which the engine has not heard is over, too.
    func dropHeldStep() { steps.removeAll { $0.isHeld || !$0.isSent } }

    /// A question comes when the user has already left the page. Then the page comes back. Until the user has answered, the engine
    /// ignores all later steps (client-spec 9.5).
    func bringBackPage() {
        guard let stackBeforeSteps else { return }
        self.stackBeforeSteps = nil
        show(stackBeforeSteps)
        steps.removeSubrange(min(1, steps.count)...)
        if !steps.isEmpty { steps[0].isHeld = true }
    }

    // MARK: - Stacks Inside of a Page

    func innerStack(_ id: FyreNodeID) -> FyreInnerStack? { innerStacks.first { $0.id == id } }

    /// Opens a new page in an inner stack. Returns `false` if it covers everything.
    private func push(_ entry: StackEntry, onto id: FyreNodeID?) -> Bool {
        guard let id, let topPlace, ![.sheet, .fullScreenCover].contains(entry.presentationHint) else { return false }
        let front = frontEntry(of: topPlace)
        var stack = innerStack(id) ?? FyreInnerStack(id: id, placeID: topPlace.id, first: front, path: [])
        if stack.path.isEmpty { stack.first = front }
        stack.path.append(entry)
        put(stack)
        lastStacks[entry.id] = stack
        frontEntries[stack.placeID] = entry
        return true
    }

    /// Lets a page be in front again in the inner stack in which it was. Returns `false` if it was in none, or if that is gone.
    ///
    /// The user sees it. A script leaves the pages above it where they are.
    private func comeBack(to entry: StackEntry, isFromUser: Bool) -> Bool {
        guard let topPlace, topPlace != entry else { return false }
        let isSeen = isFromUser && entry == topEntry
        if var stack = innerStacks.first(where: { $0.path.contains(entry) }) {
            guard isSeen || stack.placeID == topPlace.id else { return false }
            if isFromUser, !isSeen, let position = stack.path.firstIndex(of: entry) {
                stack.path.removeSubrange((position + 1)...)
                put(stack)
            }
        } else if let last = lastStacks[entry.id], last.placeID == topPlace.id, !isSeen || innerStack(last.id)?.path.isEmpty != false {
            // The user has left it there. What is below it is there again, too, unless it is gone for good.
            let known = knownPages
            let below = ([last.first] + last.path).prefix { $0 != entry }.filter { known.contains($0.id) }
            if let first = below.first {
                put(FyreInnerStack(id: last.id, placeID: last.placeID, first: first, path: below.dropFirst() + [entry]))
            }
        } else if !isSeen {
            return false
        }
        frontEntries[topPlace.id] = entry
        return true
    }

    /// Puts a page in the place of the one in front. `keepsPlace` says whether the stack of that one can show it.
    private func replaceFront(with entry: StackEntry, keepsPlace: Bool) {
        guard let topPlace else {
            rootEntry = entry
            return
        }
        let front = frontEntry(of: topPlace)
        if keepsPlace || front == entry {
            replace(front.id, with: entry)
        } else if activeSheet == nil, activeFullScreenCover == nil, front != topPlace {
            // It covers everything.
            removeFromInnerStacks([front.id])
            replaceFirstPages(in: [front.id])
            path.append(entry)
        } else {
            replace(topPlace.id, with: entry, keepsStacks: false)
        }
    }

    private func put(_ stack: FyreInnerStack) {
        innerStacks.removeAll { $0.id == stack.id }
        innerStacks.append(stack)
    }

    /// Where one of these pages was in front, the stack in which it was shows the page before, unless that is gone for good.
    private func removeFromInnerStacks(_ pages: Set<StackEntry.ID>) {
        let known = knownPages
        let shown = innerStacks.filter { !$0.path.isEmpty }
        for index in innerStacks.indices { innerStacks[index].path.removeAll { pages.contains($0.id) } }
        for place in places {
            var seen: Set<StackEntry.ID> = []
            while let front = frontEntries[place.id], pages.contains(front.id) {
                let stack = seen.insert(front.id).inserted ? lastStacks[front.id] : nil
                let next = stack.map { last in innerStack(last.id)?.path.last ?? (shown.first { $0.id == last.id } ?? last).first }
                frontEntries[place.id] = next.flatMap { known.contains($0.id) ? $0 : nil }
            }
        }
    }

    /// The page in front takes the place of the first one of a stack, if that is one of these.
    private func replaceFirstPages(in pages: Set<StackEntry.ID>) {
        for index in innerStacks.indices where pages.contains(innerStacks[index].first.id) {
            guard let place = places.first(where: { $0.id == innerStacks[index].placeID }) else { continue }
            innerStacks[index].first = frontEntry(of: place)
        }
    }

    /// Puts another page in the place of an old one, wherever that is. `keepsStacks` says whether it has the same stacks inside.
    private func replace(_ old: StackEntry.ID, with new: StackEntry, keepsStacks: Bool = true) {
        stackBeforeSteps?.replace(old, with: new)
        var stack = stack
        stack.replace(old, with: new, keepsStacks: keepsStacks)
        let wasApplying = isApplyingEngineNavigation
        isApplyingEngineNavigation = true
        defer { isApplyingEngineNavigation = wasApplying }
        // `==` only compares the keys, but the address or the place in the history can be another one.
        if rootEntry?.id == old { rootEntry = stack.root }
        if path.contains(where: { $0.id == old }) { path = stack.path }
        if activeSheet?.id == old { activeSheet = stack.sheet }
        if activeFullScreenCover?.id == old { activeFullScreenCover = stack.cover }
        if nextEntry?.id == old { nextEntry = stack.nextEntry }
        guard keepsStacks else { return }
        innerStacks = stack.innerStacks
        frontEntries = stack.frontEntries
        lastStacks = lastStacks.mapValues { $0.replacing(old, with: new) }
        if let stack = lastStacks.removeValue(forKey: old) { lastStacks[new.id] = stack }
    }

    /// Closes the places that come later in the history than a page. Returns the pages that the user or a script leaves on the way back
    /// to it, which go off all stacks. The others stay, wherever they are in the history, because the user can still see them (client-spec
    /// 9.1).
    private func leaveLaterPages(than entry: StackEntry, step: Step?) -> Set<StackEntry.ID> {
        if let cover = activeFullScreenCover, cover.entryIndex > entry.entryIndex { activeFullScreenCover = nil }
        if let sheet = activeSheet, sheet.entryIndex > entry.entryIndex { activeSheet = nil }
        path.removeAll { $0.entryIndex > entry.entryIndex }
        let left = step.map { Set($0.move.left) }
            ?? Set(history.filter { $0.value > entry.entryIndex && $0.value <= committedEntryIndex }.keys)
        guard !left.isEmpty else { return [] }
        removeFromInnerStacks(left)
        return left
    }

    /// Forgets the stacks that show only what the page around them has inside of them.
    func dropEmptyInnerStacks() { innerStacks.removeAll(where: \.path.isEmpty) }

    // MARK: - Covered Pages

    func coveredPage(for entryKey: String) -> FyreCoveredPage? {
        coveredPages.first { $0.entryKey == entryKey }
    }

    /// The covered page with `node`.
    func coveredPage(with node: FyreNode) -> FyreCoveredPage? {
        let root = node.root
        return coveredPages.first { $0.root === root }
    }

    /// Keeps the page that the engine has shown so far, because another one covers it.
    func cover(_ root: FyreNode, url: URL?, files: FyrePageFiles) {
        guard maxCoveredPages > 0, let key = activeCommittedEntryKey ?? activeEntryKey else { return }
        coveredPages.removeAll { $0.entryKey == key }
        coveredPages.append(
            FyreCoveredPage(entryKey: key, entryIndex: committedEntryIndex, url: url, files: files, root: root)
        )
        dropOldestPages()
    }

    /// The root of a covered page. If the same document is there several times, after `history.pushState`, it is the page that
    /// the user goes to. If a script goes, the user has left the document in the state of the last one.
    func coveredRoot(_ id: FyreNodeID) -> FyreNode? {
        let pages = coveredPages.filter { $0.root.id == id }
        return (pages.first { $0.entryKey == topEntry?.id } ?? pages.last)?.root
    }

    /// Takes the page away that the engine shows again. `root` is the page of the engine, which can have the nodes of a
    /// covered one.
    func uncover(_ root: FyreNode?) -> FyreCoveredPage? {
        func isShown(_ page: FyreCoveredPage) -> Bool { page.entryKey == activeCommittedEntryKey || page.root === root }
        guard coveredPages.contains(where: isShown) else { return nil }
        defer { coveredPages.removeAll(where: isShown) }
        return coveredPages.first { $0.entryKey == activeCommittedEntryKey }
    }

    /// Forgets all covered pages, for example when memory is short. One that is still on the screen stays.
    public func dropCoveredPages() {
        let shown = [path.last ?? rootEntry, activeSheet, activeFullScreenCover].compactMap { $0.map(frontEntry)?.id }
        coveredPages.removeAll { page in
            !shown.contains(page.entryKey) && !innerStacks.contains { $0.shows(page.entryKey) }
        }
    }

    /// Lets go of the files of all covered pages.
    func closeFiles() {
        for page in coveredPages { page.files.close() }
    }

    /// Lets go of all elements, because the tab is closed. It still knows where the user was.
    func dropElements() {
        for page in coveredPages { page.root.unlinkSubtreeIteratively() }
        coveredPages.removeAll()
        openedViews.removeAll()
    }

    /// Resets all navigation stack state, active modals, and covered pages.
    public func reset() {
        isApplyingEngineNavigation = true
        defer { isApplyingEngineNavigation = false }

        path.removeAll()
        rootEntry = nil
        activeSheet = nil
        activeFullScreenCover = nil
        currentEntryIndex = 0
        activeCommittedEntryKey = nil
        committedEntryIndex = 0
        steps.removeAll()
        stackBeforeSteps = nil
        entryThatCanAsk = nil
        coveredPages.removeAll()
        openedViews.removeAll()
        innerStacks.removeAll()
        frontEntries.removeAll()
        nextEntry = nil
        history.removeAll()
        lastStacks.removeAll()
    }

    // MARK: - Private Transition Helpers

    /// The key of the page that an event is about. An engine that gives none still means the same page at the same place.
    private func key(of event: FyreNavigationEvent) -> StackEntry.ID {
        guard event.entryKey.isEmpty else { return event.entryKey }
        let canBeKnown = switch event.kind {
        case .sameDocumentTraverse, .sameDocumentReplace: true
        case .committed: event.entryIndex <= currentEntryIndex
        case .sameDocumentPush: false
        }
        if canBeKnown, event.presentationHint != .popToRoot,
           let known = history.first(where: { $0.value == event.entryIndex })?.key { return known }
        syntheticKeyCounter &+= 1
        return "fyre-entry-\(event.entryIndex)-\(syntheticKeyCounter)"
    }

    /// The pages to which somebody can still come back: those in the history, those that a stack shows, and those to which the engine
    /// still follows the user.
    private var knownPages: Set<StackEntry.ID> {
        Set(history.keys).union((stack.pages + (stackBeforeSteps?.pages ?? []) + steps.map(\.move.entry)).map(\.id))
    }

    /// Forgets those of these pages to which nobody can come back any more.
    private func forgetPages(from before: Set<StackEntry.ID>) {
        let known = knownPages
        let gone = before.subtracting(known)
        guard !gone.isEmpty else { return }
        coveredPages.removeAll { gone.contains($0.entryKey) }
        lastStacks = lastStacks.filter { !gone.contains($0.key) }
        gone.sorted().forEach { onForget?($0) }
    }

    private func popToRoot(_ entry: StackEntry) {
        activeSheet = nil
        activeFullScreenCover = nil
        path.removeAll()
        rootEntry = entry
    }

    /// Shows a page that covers everything, or comes back to it.
    private func showInFront(_ entry: StackEntry, isPush: Bool) {
        guard let rootEntry else {
            self.rootEntry = entry
            return
        }
        if !isPush, let topPlace, topPlace.entryIndex == entry.entryIndex || entry.entryIndex <= rootEntry.entryIndex {
            replace(topPlace.id, with: entry, keepsStacks: topPlace == entry)
            return
        }
        switch entry.presentationHint {
        case .sheet:
            activeFullScreenCover = nil
            activeSheet = entry
        case .fullScreenCover:
            activeFullScreenCover = entry
        case .push, .replace, .popToRoot, .none:
            activeSheet = nil
            activeFullScreenCover = nil
            appendOrUpdatePath(entry)
        }
    }

    private func appendOrUpdatePath(_ entry: StackEntry) {
        if let existingIndex = path.firstIndex(where: { $0.id == entry.id }) {
            let existing = path[existingIndex]
            if existing.id != entry.id || existing.url != entry.url || existing.title != entry.title || existing.entryIndex != entry.entryIndex {
                path[existingIndex] = entry
            }
            if existingIndex + 1 < path.count {
                path.removeSubrange((existingIndex + 1)...)
            }
            return
        }
        // Enforce strictly monotonic entryIndex along `path`.
        while let last = path.last, last.entryIndex >= entry.entryIndex {
            path.removeLast()
        }
        path.append(entry)
    }

    private func dropOldestPages() {
        coveredPages.removeFirst(max(0, coveredPages.count - max(0, maxCoveredPages)))
    }
}
