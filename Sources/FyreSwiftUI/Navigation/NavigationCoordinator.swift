import Foundation
import Observation
import os
import FyreBridge

/// Synchronizes SwiftUI navigation state (`NavigationStack`, sheets, and
/// full-screen covers) with engine-driven ``FyreNavigationEvent`` transitions
/// and keeps the pages that the user can come back to.
@Observable
@MainActor
final class NavigationCoordinator {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    private static let logger = Logger(subsystem: "FyreSwiftUI", category: "Navigation")

    /// A page of a native stack, or a sheet or a cover.
    ///
    /// The next page comes in place unless the developer asks for a push. So a native page can stand for several entries of the
    /// history, and shows one of them. Two are equal if they have the same ``id``, whatever they show, so that SwiftUI keeps the
    /// views.
    struct StackEntry: Codable, Identifiable, Hashable, Sendable {
        /// The key of the entry with which the native page has been opened.
        let id: String
        /// The key of the entry that it shows now.
        let entryKey: String
        let entryIndex: Int
        let url: URL
        var title: String?
        /// How the native page has been opened.
        let presentationHint: FyrePresentationHint?

        init(
            id: String,
            entryKey: String? = nil,
            entryIndex: Int,
            url: URL,
            title: String? = nil,
            presentationHint: FyrePresentationHint? = nil
        ) {
            self.id = id
            self.entryKey = entryKey ?? id
            self.entryIndex = entryIndex
            self.url = url
            self.title = title
            self.presentationHint = presentationHint
        }

        static func == (lhs: StackEntry, rhs: StackEntry) -> Bool {
            lhs.id == rhs.id
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(id)
        }
    }

    /// Entries pushed onto the client's own stack after ``rootEntry``. Those in a stack further inside a page are in
    /// ``innerStacks``.
    var path: [StackEntry] = [] {
        didSet {
            guard !isApplyingEngineNavigation, path.count < oldValue.count else { return }
            userHasLeftPlace { $0.path = oldValue }
        }
    }

    /// The root entry of the current navigation stack, if loaded.
    private(set) var rootEntry: StackEntry?

    /// The stacks inside of a page in which the user has opened other pages.
    private(set) var innerStacks: [FyreInnerStack] = []

    /// For each place with such stacks, the last page that has been opened there. It also draws what is around them.
    private var frontEntries: [StackEntry.ID: StackEntry] = [:]

    /// The page in another inner stack that the user has gone to, until the engine has followed.
    private var nextEntry: StackEntry?

    /// What is in front of everything else: the first page of a cover, of a sheet or of the client's own stack.
    var topPlace: StackEntry? { modals.last ?? path.last ?? rootEntry }

    /// Everything that is in front of each other, from the top.
    var places: [StackEntry] { modals.reversed() + path.reversed() + [rootEntry].compactMap(\.self) }

    /// The page that the user can use.
    var topEntry: StackEntry? {
        _ = shownEntriesRevision
        return nextEntry ?? topPlace.map(frontEntry)
    }

    /// What each native page shows now, or has shown last, by its ``StackEntry/id``.
    @ObservationIgnored
    private var shownEntries: [StackEntry.ID: StackEntry] = [:]

    /// Grows with each event. Whatever a native page shows, it is equal to what it was, so nobody would hear of the change otherwise.
    private var shownEntriesRevision = 0

    /// What a native page shows now. A view only has the entry of the time when SwiftUI has built it.
    func current(_ page: StackEntry) -> StackEntry {
        _ = shownEntriesRevision
        return shownEntries[page.id] ?? page
    }

    /// The page whose elements a place shows around its inner stacks: its own page, or one that has been opened inside.
    func frontEntry(of place: StackEntry) -> StackEntry { frontEntries[place.id] ?? leavingStacks.frontEntries[place.id] ?? place }

    /// The address of the page on top.
    var activeURL: URL? { topEntry?.url }

    /// The sheets and covers that navigations have opened, each one in front of the one before. ``StackEntry/presentationHint`` says which of
    /// the two it is.
    var modals: [StackEntry] = [] {
        didSet {
            guard !isApplyingEngineNavigation, modals.count < oldValue.count else { return }
            userHasLeftPlace { $0.modals = oldValue }
        }
    }

    /// The current history entry index reported by the engine.
    private(set) var currentEntryIndex: Int = 0

    /// The entry key of the most recently committed engine document.
    private(set) var activeCommittedEntryKey: String?

    /// The pages that the user can come back to. The one that was covered last is at the end.
    private var coveredPages: [FyreCoveredPage] = []

    /// Pages to which nobody can come back, but which are still on the screen, for example on a sheet that closes.
    @ObservationIgnored
    private(set) var leavingPages: [FyreCoveredPage] = []

    /// The stacks around such pages, and what is in front of each place.
    @ObservationIgnored
    private(set) var leavingStacks: (stacks: [FyreInnerStack], frontEntries: [StackEntry.ID: StackEntry]) = ([], [:])

    /// What each covered page has, by the key of its entry. The client still knows it when it has given the page up, so that those in
    /// front of it stay in their native stacks.
    @ObservationIgnored
    private(set) var lastKinds: [String: FyrePageKind] = [:]

    /// The views that pages have opened in front of themselves, in the order in which that happened.
    var openedViews: [FyreOpenedView] = []

    var coveredRoots: [FyreNode] { coveredPages.compactMap(\.root) }

    /// How many covered pages the client keeps.
    var coveredPageCount: Int { coveredPages.count }

    /// The files of the page in front.
    @ObservationIgnored
    var filesInFront: () -> FyrePageFiles? = { nil }

    /// How many covered pages the client keeps at most. An older one is empty until the engine has sent it again.
    @ObservationIgnored
    var maxCoveredPages: Int = 16 {
        didSet { dropOldestPages() }
    }

    /// The native page, the sheet or the cover of a page that is on its way.
    var nextScreen: FyreNextScreen?

    /// Callback invoked when an external URL should be opened outside the engine.
    @ObservationIgnored
    var onOpenExternalURL: (@MainActor (URL) -> Void)?

    /// Shows an address in another window. Without it, the tab shows the address itself.
    @ObservationIgnored
    var onWindowOpen: (@MainActor (FyreWindowOpenRequest) -> Void)?

    /// Lets the engine follow the user.
    @ObservationIgnored
    var onMove: ((Move) -> Void)?

    /// Tells the engine that nobody can come back to an entry any more, although the user has not gone back from it.
    @ObservationIgnored
    var onForget: ((String) -> Void)?

    @ObservationIgnored
    private var isApplyingEngineNavigation: Bool = false

    /// What the user sees, and what is below.
    fileprivate struct Stack: Codable {
        var root: StackEntry?
        var path: [StackEntry]
        var modals: [StackEntry]
        var innerStacks: [FyreInnerStack]
        var frontEntries: [StackEntry.ID: StackEntry]
        var nextEntry: StackEntry?

        var places: [StackEntry] { modals.reversed() + path.reversed() + [root].compactMap(\.self) }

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
                if modals.popLast() == nil { _ = path.popLast() }
                if one == place { return }
            }
        }

        /// The same without its sheets and covers.
        var belowModals: Stack {
            var stack = self
            stack.modals.removeAll()
            let places = Set(stack.places.map(\.id))
            stack.innerStacks.removeAll { !places.contains($0.placeID) }
            stack.frontEntries = stack.frontEntries.filter { places.contains($0.key) }
            return stack
        }

        /// Takes away all but `count` pages in front of the first one of an inner stack.
        mutating func goBack(inInnerStack id: FyreNodeID, to count: Int) {
            guard let index = innerStacks.firstIndex(where: { $0.id == id }) else { return }
            innerStacks[index].path.removeSubrange(count...)
            nextEntry = innerStacks[index].path.last ?? innerStacks[index].first
        }

        /// Lets a native page show another entry, wherever it is.
        mutating func update(_ entry: StackEntry) {
            func updated(_ old: StackEntry) -> StackEntry { old == entry ? entry : old }
            root = root.map(updated)
            path = path.map(updated)
            modals = modals.map(updated)
            nextEntry = nextEntry.map(updated)
            innerStacks = innerStacks.map { $0.updating(entry) }
            frontEntries = frontEntries.mapValues(updated)
        }

        /// The same, once the engine shows the page to which the user has gone.
        func settled(at entry: StackEntry) -> Stack {
            var stack = self
            stack.update(entry)
            stack.nextEntry = nil
            if let place = places.first { stack.frontEntries[place.id] = place == entry ? nil : entry }
            return stack
        }
    }

    private var stack: Stack {
        Stack(
            root: rootEntry, path: path, modals: modals, innerStacks: innerStacks, frontEntries: frontEntries, nextEntry: nextEntry
        )
    }

    private func show(_ stack: Stack) {
        let wasApplying = isApplyingEngineNavigation
        isApplyingEngineNavigation = true
        defer { isApplyingEngineNavigation = wasApplying }
        // A view that follows one of these does not have to run again for the others.
        if path != stack.path { path = stack.path }
        if modals != stack.modals { modals = stack.modals }
        if innerStacks != stack.innerStacks { innerStacks = stack.innerStacks }
        if frontEntries != stack.frontEntries { frontEntries = stack.frontEntries }
        if nextEntry != stack.nextEntry { nextEntry = stack.nextEntry }
        currentEntryIndex = stack.top.map { history[$0.entryKey] ?? $0.entryIndex } ?? 0
    }

    /// Where the user goes, and the keys of the entries that no stack shows any more after that, the upper ones first.
    struct Move: Equatable {
        let entry: StackEntry
        let left: [String]
    }

    /// A step of the user that the engine has not answered yet.
    private struct Step {
        let move: Move
        /// What the user sees after it.
        var stack: Stack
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

    /// The entries in the history of the engine by their keys, and where they are. As in a browser, a new one drops those after it, but
    /// another stack can still show them (client-spec 9.1).
    @ObservationIgnored
    private var history: [String: Int] = [:]

    fileprivate struct NativePage: Codable {
        let id: StackEntry.ID
        let hint: FyrePresentationHint?
    }

    /// The native page that stands for each entry to which somebody can still come back.
    @ObservationIgnored
    private var nativePages: [String: NativePage] = [:]

    /// For each native page, the entries before the one that it shows, once the history has dropped them. The last one comes first.
    @ObservationIgnored
    private var entriesOutside: [StackEntry.ID: [String]] = [:]

    /// The inner stack in which each native page was last, as it was then. One that covers everything has none. If the stack is gone for
    /// good, nothing is in it.
    @ObservationIgnored
    private var lastStacks: [StackEntry.ID: FyreInnerStack] = [:]

    /// The inner stacks of a page that has made room for one without them, by the key of the entry that was in front.
    @ObservationIgnored
    private var hiddenStacks: [String: HiddenStacks] = [:]

    fileprivate struct HiddenStacks: Codable {
        let place: StackEntry
        var stacks: [FyreInnerStack]
    }

    /// If the last event has shown a new entry of the same document in place, what the native page has shown before that.
    @ObservationIgnored
    private var entryBefore: StackEntry?

    /// Whether the last event has brought such stacks back. Then everything there is as the user has left it.
    @ObservationIgnored
    private(set) var hasBroughtBackStacks = false

    /// The place of the ``activeCommittedEntryKey`` in the history.
    @ObservationIgnored
    private var committedEntryIndex: Int = 0

    /// What a restored tab has shown. Each of its sheets and covers waits until the page below is there.
    @ObservationIgnored
    private var restoredStack: Stack?

    @ObservationIgnored
    private var syntheticKeyCounter: UInt64 = 0

    init(maxCoveredPages: Int = 16) {
        self.maxCoveredPages = maxCoveredPages
    }

    /// The native page that the engine has in front.
    var committedPageID: StackEntry.ID? { activeCommittedEntryKey.flatMap { nativePages[$0]?.id } }

    /// The entry key currently active at the top of the visual hierarchy.
    var activeEntryKey: String? { topEntry?.entryKey }

    // MARK: - Engine-Driven Navigation

    /// Processes a navigation event of the engine, and keeps the page with `currentRoot`, which the user leaves.
    func handleNavigationEvent(_ event: FyreNavigationEvent, currentRoot: FyreNode?) {
        handleNavigationEvent(event) { currentRoot.map { ($0, activeURL, FyrePageFiles()) } }
    }

    /// Processes a navigation event of the engine. A new page takes over the `nextScreen`, if there is one.
    ///
    /// `leavePage` returns the page that the user leaves, if that has not been ``cover(_:)``ed yet. Nothing calls it if
    /// the native page stays, or if the user cannot come back to it. `sharedStack` returns the stack that the user is in, if the page
    /// of the engine has the same one. `losesStack` says whether it lacks one that another page has.
    @discardableResult
    func handleNavigationEvent(
        _ event: FyreNavigationEvent,
        nextScreen: FyreNextScreen? = nil,
        sharedStack: () -> FyreStackOnPage? = { nil },
        losesStack: (FyreInnerStack) -> Bool = { _ in false },
        leavePage: () -> (root: FyreNode, url: URL?, files: FyrePageFiles)?
    ) -> Arrival {
        isApplyingEngineNavigation = true
        hasBroughtBackStacks = false
        if event.kind != .sameDocumentReplace { entryBefore = nil }
        defer {
            for entry in stack.pages.reversed() { shownEntries[entry.id] = entry }
            shownEntriesRevision &+= 1
            isApplyingEngineNavigation = false
            sendSteps()
        }

        let known = knownEntries
        let key = key(of: event)
        let answer = event.kind == .sameDocumentReplace ? nil : steps.lastIndex { $0.isSent && $0.move.entry.entryKey == key }
        if let answer, steps[answer].isHeld {
            // The engine has agreed. From here on, this is a step like any other.
            takeHeldStep()
        } else if event.kind == .sameDocumentTraverse, answer == nil, key == activeCommittedEntryKey {
            // It ends where it began. The user has left the page already.
            undoSteps()
        }

        let isWhereItWas = history[key] == event.entryIndex
        // One that comes back from outside of the history has another place there now.
        let isKnown = isWhereItWas || answer != nil || known.contains(key)
        let isReplacement = !history.isEmpty && event.entryIndex == committedEntryIndex && (isWhereItWas || !isKnown)
        let isPopToRoot = event.presentationHint == .popToRoot
        // What the engine has had in front. The user can already be elsewhere.
        let before = stackBeforeSteps ?? stack
        let lastKey = activeCommittedEntryKey
        let newPageID = nextScreen?.entry.id ?? key
        let page = nativePages[key] ?? nativePage(
            withID: newPageID, hint: isReplacement && !isPopToRoot ? .replace : event.presentationHint, in: before, losesStack: losesStack
        )
        let isInPlace = !isKnown && page.id != newPageID
        let entry = StackEntry(
            id: page.id, entryKey: key, entryIndex: event.entryIndex, url: event.url, title: event.title, presentationHint: page.hint
        )
        let lastPageID = lastKey.flatMap { nativePages[$0]?.id }
        let staysOnPage = page.id == lastPageID || isPopToRoot && rootEntry?.id == lastPageID
        if !isReplacement, !staysOnPage, maxCoveredPages > 0, activeCommittedEntryKey ?? activeEntryKey != nil, let page = leavePage() {
            cover(page.root, url: page.url, files: page.files)
        }
        nativePages[key] = page
        if isPopToRoot {
            history = [:]
        } else if !isWhereItWas, isReplacement {
            history = history.filter { $0.value != event.entryIndex }
        } else if !isWhereItWas {
            dropHistory(from: event.entryIndex)
        }
        history[key] = event.entryIndex
        defer { forgetEntries(from: known) }
        if isReplacement, let lastKey, lastKey != key {
            let isOnSamePage = nativePages[lastKey]?.id == page.id
            for (id, stack) in lastStacks where stack.shows(lastKey) {
                if isOnSamePage, !losesStack(stack) {
                    lastStacks[id] = stack.replacing(lastKey, with: entry)
                } else if stack.pages(below: id).contains(where: { $0.entryKey == lastKey }) {
                    // The stack is gone with it. When somebody comes back to the page, that covers everything.
                    lastStacks[id]?.path = []
                }
            }
        }

        if stackBeforeSteps != nil, isInPlace || event.kind == .sameDocumentReplace {
            // The user has already gone on from the page that shows something else now.
            update(entry)
            activeCommittedEntryKey = key
            committedEntryIndex = event.entryIndex
            return .whereItWas
        }
        let step = answer.map { steps[$0] }
        if let answer, let step {
            steps.removeSubrange(...answer)
            if stackBeforeSteps != nil, entry != topEntry || steps.contains(where: { !$0.isHeld }) {
                // The user has already gone on from there. If they are back by now, the engine can also have skipped the steps between.
                update(entry)
                stackBeforeSteps = (entry == topEntry ? stack : step.stack).settled(at: entry)
                activeCommittedEntryKey = key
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

        var arrival = Arrival.whereItWas
        let left = isReplacement ? [] : leaveLaterPages(than: entry, step: step)
        if isPopToRoot {
            // All others go off the screen, and look as before until then.
            leavingStacks = (
                before.innerStacks.filter { $0.placeID != before.root?.id }, before.frontEntries.filter { $0.key != before.root?.id }
            )
            arrival = sharedStack() != nil ? .inSharedStack : before.places.count > 1 ? .inFront : .inPlace
            popToRoot(entry)
        } else if !isKnown, !isInPlace {
            arrival = push(entry, onto: sharedStack()) ? .inSharedStack : .inFront
            if arrival == .inFront { showInFront(entry) }
        } else {
            // The native page in front shows something else, or it is one further below.
            // If the page around the stacks comes later than the one in them, a page in between has hidden the stacks.
            let front = topPlace == entry ? frontEntries[entry.id].flatMap { history[$0.entryKey] } : nil
            let isPastStacks = isKnown && front.map { $0 < event.entryIndex } == true
            let isSeen = answer != nil && entry == topEntry
            let hasHiddenStacks = !isSeen && hiddenStacks[key].map { $0.place == topPlace } == true
            let isSamePage = isInPlace || isPastStacks || hasHiddenStacks || key != lastKey && before.top == entry
            if isInPlace || topPlace == entry { hideStacks { isPastStacks || losesStack($0) } }
            update(entry)
            // A page that is not new appears where it was. If that is gone, or if it covered everything there, it does so now.
            let hasCoveredAll = lastStacks[entry.id] == nil
            if isInPlace {
                if event.kind == .sameDocumentPush { entryBefore = before.top }
                if let topPlace { frontEntries[topPlace.id] = entry }
            } else if !comeBack(to: entry, isFromUser: answer != nil), topPlace != entry {
                showInFront(entry)
                if !hasCoveredAll { arrival = .inFront }
            }
            if isSamePage { arrival = .inPlace }
        }
        if arrival == .inFront {
            // It gets views of its own. So it leaves the stack in which it was, further below.
            removeFromInnerStacks { $0 == entry }
            lastStacks[entry.id] = nil
        }
        nextEntry = nil
        let places = Set(places.map(\.id))
        innerStacks.removeAll { !places.contains($0.placeID) }
        frontEntries = frontEntries.filter { places.contains($0.key) }
        if places.contains(entry.id) { frontEntries[entry.id] = nil }
        // A step of the user names only entries that no stack shows any more.
        let gone = step == nil ? left : []
        replaceFirstPages { gone.contains($0.entryKey) || arrival == .inFront && $0 == entry }
        // Nobody sees the last page any more.
        if arrival == .inPlace, let index = coveredPages.firstIndex(where: { $0.entryKey == lastKey }) { coveredPages[index].dropElements() }

        currentEntryIndex = event.entryIndex
        activeCommittedEntryKey = key
        committedEntryIndex = event.entryIndex
        Self.logger.debug(
            "Navigation \(event.kind.rawValue, privacy: .public) -> index \(event.entryIndex) (\(event.url.schemeAndHost, privacy: .public))"
        )
        return arrival
    }

    /// A script says only now that the entry with this key opens on a native page of its own. So the one in front shows again what it has
    /// shown before, and the entry is a new one. Returns the entry before it, or `nil` if the user is not at this entry any more.
    func takeBackEntry(_ key: String) -> StackEntry? {
        guard let before = entryBefore, key == activeCommittedEntryKey, stackBeforeSteps == nil else { return nil }
        entryBefore = nil
        (history[key], nativePages[key]) = (nil, nil)
        update(before)
        shownEntries[before.id] = before
        activeCommittedEntryKey = before.entryKey
        committedEntryIndex = before.entryIndex
        return before
    }

    /// A new entry drops those after it. The user has not left a page that a stack still shows, nor what it has shown before.
    private func dropHistory(from index: Int) {
        let dropped = history.filter { $0.value >= index }.sorted { $0.value > $1.value }
        for page in Set(stack.pages) {
            let earlier = dropped.drop { $0.key != page.entryKey }.dropFirst().filter { nativePages[$0.key]?.id == page.id }
            if !earlier.isEmpty { entriesOutside[page.id, default: []].insert(contentsOf: earlier.map(\.key), at: 0) }
        }
        history = history.filter { $0.value < index }
    }

    /// Where the page of a navigation event has appeared.
    enum Arrival {
        case whereItWas
        /// The native page is the same as before, and only what it shows is another one.
        case inPlace
        /// Another page is in the stack that the user is in, and everything around that stays.
        case inSharedStack
        /// Another page covers everything.
        case inFront
    }

    // MARK: - Where the User Goes

    /// The user has taken a place away, for example with the back button. `restore` puts back what was there.
    private func userHasLeftPlace(_ restore: (inout Stack) -> Void) {
        var before = stack
        restore(&before)
        var after = stack
        after.nextEntry = nil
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
        // Whoever goes elsewhere does not wait for the rest of a restored tab.
        restoredStack = nil
        let left = isBack ? entriesLost(from: before, to: after) : []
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

    /// The entries that no stack shows any more after a step back, the upper ones first. A native page is left with all entries that it
    /// stands for. Those that the step goes over count, too, even if no stack has shown them before, such as one on a sheet that a new
    /// page has closed.
    private func entriesLost(from before: Stack, to after: Stack) -> [String] {
        let shown = Set(after.pages.map(\.id))
        var left = Set(before.pages.filter { !shown.contains($0.id) }.map(\.entryKey))
        // The user has gone back from the later ones before.
        for page in before.pages where !shown.contains(page.id) {
            left.formUnion(entriesOutside[page.id] ?? [])
            guard let last = history[page.entryKey] else { continue }
            left.formUnion(history.filter { $0.value < last && nativePages[$0.key]?.id == page.id }.keys)
        }
        if let target = after.top.flatMap({ history[$0.entryKey] }) {
            let start = before.top.flatMap { history[$0.entryKey] } ?? committedEntryIndex
            left.formUnion(history.filter { entry in
                entry.value > target && entry.value <= start && nativePages[entry.key].map { shown.contains($0.id) } != true
            }.keys)
        }
        // One from outside of the history comes right after the page above it.
        var places: [String: (Int, Int)] = [:]
        var last = Int.max
        for (position, key) in keys(of: before.pages).enumerated() where places[key] == nil {
            last = history[key] ?? last
            places[key] = (last, -position)
        }
        func place(_ key: String) -> (Int, Int) { places[key] ?? (history[key] ?? 0, 0) }
        return left.sorted { place($0) > place($1) }
    }

    /// Shows the pages, the sheet and the cover again that the user has left, because the engine could not go there.
    func undoSteps() {
        steps.removeAll()
        guard let stackBeforeSteps else { return }
        (self.stackBeforeSteps, restoredStack) = (nil, nil)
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
        return canAsk(beforeLeaving: entriesLost(from: before, to: after))
    }

    private func canAsk(beforeLeaving entries: [String]) -> Bool {
        guard let entryThatCanAsk else { return false }
        return entries.contains { history[$0] ?? Self.outsideOfHistory == entryThatCanAsk }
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

    /// Opens the screen of a page that is on its way. If there is one at this place already, that stays.
    func openNextScreen(for url: URL, hint: FyrePresentationHint, stackID: FyreNodeID?, link: FyreNode?) {
        let last = nextScreen.flatMap { $0.hint == hint && $0.stackID == stackID ? $0.entry : nil }
        if last == nil { syntheticKeyCounter &+= 1 }
        let id = last?.id ?? "fyre-next-\(syntheticKeyCounter)"
        let entry = StackEntry(id: id, entryIndex: currentEntryIndex + 1, url: url, presentationHint: hint)
        nextScreen = FyreNextScreen(entry: entry, stackID: stackID, link: link)
    }

    /// The user has gone back from the page in front, before it was there.
    func goBackFromNewPage() {
        if let stack = innerStacks.first(where: { !$0.path.isEmpty && $0.path.last == topEntry }) {
            goBack(inInnerStack: stack.id, to: stack.path.count - 1)
        } else if modals.popLast() == nil {
            _ = path.popLast()
        }
    }

    // MARK: - Stacks Inside of a Page

    func innerStack(_ id: FyreNodeID) -> FyreInnerStack? {
        innerStacks.first { $0.id == id } ?? leavingStacks.stacks.first { $0.id == id }
    }

    /// Opens a new page in an inner stack. Returns `false` if it covers everything.
    private func push(_ entry: StackEntry, onto target: FyreStackOnPage?) -> Bool {
        guard let target, let topPlace, ![.sheet, .fullScreenCover].contains(entry.presentationHint) else { return false }
        let front = frontEntry(of: topPlace)
        var stack = innerStack(target.id) ?? FyreInnerStack(stack: target, placeID: topPlace.id, first: front, path: [])
        if stack.path.isEmpty { stack.first = front }
        stack.path.append(entry)
        put(stack)
        lastStacks[entry.id] = stack
        frontEntries[stack.placeID] = entry
        return true
    }

    /// Lets a page be in front again in the inner stack in which it was, without the pages above it. Returns `false` if it was in none, or if
    /// that is gone.
    private func comeBack(to entry: StackEntry, isFromUser: Bool) -> Bool {
        let isInFront = entry == topEntry
        let isSeen = isFromUser && isInFront
        if let hidden = hiddenStacks.removeValue(forKey: entry.entryKey), hidden.place == topPlace, !isSeen {
            // The page with these stacks is there again.
            hasBroughtBackStacks = true
            update(hidden.place)
            hidden.stacks.forEach(put)
            update(entry)
        }
        guard let topPlace, topPlace != entry else { return false }
        if var stack = innerStacks.first(where: { $0.path.contains(entry) }) {
            guard isSeen || stack.placeID == topPlace.id else { return false }
            if !isSeen, let position = stack.path.firstIndex(of: entry) {
                stack.path.removeSubrange((position + 1)...)
                put(stack)
            }
        } else if let last = lastStack(of: entry), last.placeID == topPlace.id,
                  !isSeen || !innerStacks.contains(where: { $0.isSame(as: last) && !$0.path.isEmpty })
        {
            // The user has left it there. What is below it is there again, too, unless it is gone for good.
            let known = knownEntries
            let below = last.pages(below: entry.id).filter { known.contains($0.entryKey) }
            if let first = below.first {
                put(FyreInnerStack(stack: last.stack, placeID: last.placeID, first: first, path: below.dropFirst() + [entry]))
                // Behind the stack, there can have been another page in the meantime.
                if first == topPlace { update(first) }
            }
        } else if !isInFront {
            return false
        }
        frontEntries[topPlace.id] = entry
        return true
    }

    /// The stacks inside of a page that the next one lacks go off the screen. If the user comes back to the entry, they are there again.
    private func hideStacks(where isLost: (FyreInnerStack) -> Bool) {
        guard let topPlace else { return }
        let lost = innerStacks.filter { $0.placeID == topPlace.id && isLost($0) }
        innerStacks.removeAll(where: lost.contains)
        guard lost.contains(where: { !$0.path.isEmpty }) else { return }
        hiddenStacks[frontEntry(of: topPlace).entryKey] = HiddenStacks(place: topPlace, stacks: lost)
    }

    /// The stack in which a native page was last, unless that is gone.
    private func lastStack(of page: StackEntry) -> FyreInnerStack? {
        lastStacks[page.id].flatMap { $0.path.isEmpty ? nil : $0 }
    }

    private func put(_ stack: FyreInnerStack) {
        innerStacks.removeAll { $0.isSame(as: stack) }
        innerStacks.append(stack)
    }

    /// Where one of these pages was in front, the stack in which it was shows the page before, unless that is gone for good.
    private func removeFromInnerStacks(where isGone: (StackEntry) -> Bool) {
        let known = knownEntries
        let shown = innerStacks.filter { !$0.path.isEmpty }
        for index in innerStacks.indices { innerStacks[index].path.removeAll(where: isGone) }
        for place in places {
            var seen: Set<StackEntry.ID> = []
            while let front = frontEntries[place.id], isGone(front) {
                let stack = seen.insert(front.id).inserted ? lastStack(of: front) : nil
                let next = stack.map { last in
                    innerStacks.first { $0.isSame(as: last) }?.path.last ?? (shown.first { $0.isSame(as: last) } ?? last).first
                }
                frontEntries[place.id] = next.flatMap { known.contains($0.entryKey) ? $0 : nil }
            }
        }
    }

    /// The page in front takes the place of the first one of a stack, if that is one of these.
    private func replaceFirstPages(where isGone: (StackEntry) -> Bool) {
        for index in innerStacks.indices where isGone(innerStacks[index].first) {
            guard let place = places.first(where: { $0.id == innerStacks[index].placeID }) else { continue }
            innerStacks[index].first = frontEntry(of: place)
        }
    }

    /// Lets a native page show another entry, wherever it is.
    private func update(_ entry: StackEntry) {
        stackBeforeSteps?.update(entry)
        for index in steps.indices { steps[index].stack.update(entry) }
        var stack = stack
        stack.update(entry)
        let wasApplying = isApplyingEngineNavigation
        isApplyingEngineNavigation = true
        defer { isApplyingEngineNavigation = wasApplying }
        // For `==`, it is still the same native page.
        if rootEntry == entry { rootEntry = entry }
        if path.contains(entry) { path = stack.path }
        if modals.contains(entry) { modals = stack.modals }
        if nextEntry == entry { nextEntry = entry }
        innerStacks = stack.innerStacks
        frontEntries = stack.frontEntries
    }

    /// Closes what is in front of the place where the page of `entry` is or was last, and everything that comes later in the history.
    /// Returns the entries that the user or a script leaves on the way back, whose pages go off all stacks. The others stay, wherever they
    /// are in the history, because the user can still see them (client-spec 9.1).
    private func leaveLaterPages(than entry: StackEntry, step: Step?) -> Set<String> {
        let home = places.first { $0 == entry || frontEntry(of: $0) == entry }?.id
            ?? hiddenStacks[entry.entryKey]?.place.id ?? lastStack(of: entry)?.placeID
        if let position = places.firstIndex(where: { $0.id == home }), position > 0 {
            var stack = stack
            stack.close(places[position - 1])
            show(stack)
        }
        func isLater(_ place: StackEntry) -> Bool { place.id != home && frontEntry(of: place).entryIndex > entry.entryIndex }
        modals = modals.filter { !isLater($0) }
        path.removeAll(where: isLater)
        let left = step.map { Set($0.move.left) }
            ?? Set(history.filter { $0.value > entry.entryIndex && $0.value <= committedEntryIndex }.keys)
        guard !left.isEmpty else { return [] }
        for key in left { hiddenStacks[key] = nil }
        removeFromInnerStacks { left.contains($0.entryKey) && $0 != entry }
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

    /// The covered page that is the same document as the one with this root. Its elements can be gone.
    func coveredPage(withDocument id: FyreNodeID) -> FyreCoveredPage? { coveredPages.first { $0.documentID == id } }

    /// Keeps the page that the engine has shown so far, because another one covers it.
    func cover(_ root: FyreNode, url: URL?, files: FyrePageFiles) {
        guard maxCoveredPages > 0, let key = activeCommittedEntryKey ?? activeEntryKey else { return }
        coveredPages.removeAll { $0.entryKey == key }
        let page = FyreCoveredPage(entryKey: key, entryIndex: committedEntryIndex, url: url, files: files, root: root)
        coveredPages.append(page)
        lastKinds[key] = page.kind
        dropOldestPages()
    }

    /// The root of a covered page. If the same document is there several times, after `history.pushState`, it is the page that
    /// the user goes to. If a script goes, the user has left the document in the state of the last one.
    func coveredRoot(_ id: FyreNodeID) -> FyreNode? {
        let pages = coveredPages.filter { $0.root?.id == id }
        return (pages.first { $0.entryKey == activeEntryKey } ?? pages.last)?.root
    }

    /// Takes the page away that the engine shows again. `root` is the page of the engine, which can have the nodes of a
    /// covered one. A page without a view can also come back for another one of its entries.
    func uncover(_ root: FyreNode?) -> FyreCoveredPage? {
        func isShown(_ page: FyreCoveredPage) -> Bool {
            page.entryKey == activeCommittedEntryKey || (page.root.map { $0 === root } ?? (page.documentID == root?.id))
        }
        let shown = coveredPages.filter(isShown)
        guard !shown.isEmpty else { return nil }
        coveredPages.removeAll(where: isShown)
        return shown.first { $0.entryKey == activeCommittedEntryKey } ?? shown.first { $0.root == nil }
    }

    /// Forgets all covered pages, for example when memory is short. One that is still on the screen stays.
    func dropCoveredPages() {
        let shown = ([path.last ?? rootEntry].compactMap(\.self) + modals).map { frontEntry(of: $0).entryKey }
        coveredPages = coveredPages.compactMap { page in
            let isShown = shown.contains(page.entryKey) || innerStacks.contains { $0.shows(page.entryKey) } || hasOpenView(page)
            return isShown ? page : onlyWithFiles(page)
        }
    }

    /// What is left of a page whose elements go before the page. The engine can still have it with all its scripts, and these know the files that
    /// the user has given to it (client-spec 8.2). If it is the same document as the one in front, that has them.
    private func onlyWithFiles(_ page: FyreCoveredPage) -> FyreCoveredPage? {
        guard page.files.hasFiles, page.files !== filesInFront() else { return nil }
        var page = page
        page.dropElements()
        return page
    }

    /// Whether the page has opened a view that is still there. Without its page, that would leave the native stack, and SwiftUI would
    /// build the pages in front of it again.
    private func hasOpenView(_ page: FyreCoveredPage) -> Bool {
        openedViews.contains { $0.isOpen && $0.node.root === page.root }
    }

    /// The new start has these stacks, too, and they are empty there.
    func emptyLeavingStacks(_ ids: Set<FyreNodeID>) { leavingStacks.stacks.removeAll { ids.contains($0.id) } }

    /// Forgets the pages that nobody can come back to, apart from those that are still on the screen.
    func forgetLeavingPages(except isOnScreen: (FyreNode) -> Bool) {
        leavingPages.removeAll { $0.root.map(isOnScreen) != true }
        if leavingPages.isEmpty { leavingStacks = ([], [:]) }
    }

    /// Lets go of the files of all covered pages.
    func closeFiles() {
        for page in coveredPages { page.files.close() }
    }

    /// Lets go of all elements, because the tab is closed. It still knows where the user was.
    func dropElements() {
        coveredRoots.forEach { $0.unlinkSubtreeIteratively() }
        coveredPages.removeAll()
        leavingPages.removeAll()
        leavingStacks = ([], [:])
        openedViews.removeAll()
    }

    /// Resets all navigation stack state, active modals, and covered pages.
    func reset() {
        isApplyingEngineNavigation = true
        defer { isApplyingEngineNavigation = false }

        path.removeAll()
        rootEntry = nil
        modals = []
        currentEntryIndex = 0
        activeCommittedEntryKey = nil
        committedEntryIndex = 0
        entryBefore = nil
        steps.removeAll()
        stackBeforeSteps = nil
        entryThatCanAsk = nil
        coveredPages.removeAll()
        leavingPages.removeAll()
        leavingStacks = ([], [:])
        lastKinds.removeAll()
        openedViews.removeAll()
        innerStacks.removeAll()
        frontEntries.removeAll()
        nextEntry = nil
        nextScreen = nil
        history.removeAll()
        nativePages.removeAll()
        entriesOutside.removeAll()
        lastStacks.removeAll()
        hiddenStacks.removeAll()
        shownEntries.removeAll()
        restoredStack = nil
    }

    // MARK: - After a Restart

    /// All native pages, and what the client has to know of those without elements.
    struct Saved: Codable {
        fileprivate var stack: Stack
        fileprivate var history: [String: Int]
        fileprivate var nativePages: [String: NativePage]
        fileprivate let entriesOutside: [StackEntry.ID: [String]]
        fileprivate var hiddenStacks: [String: HiddenStacks]
        fileprivate let kinds: [String: FyrePageKind]

        /// The addresses of all pages to which the user can come from here, also in the stacks that a page without them covers
        var urls: [URL] {
            let hidden = hiddenStacks.values.flatMap { [$0.place] + $0.stacks.flatMap { [$0.first] + $0.path } }
            return (stack.pages + hidden).map(\.url)
        }

        /// The older half of the pages in the client's own stack goes. "Back" then leads to the first page. After them, it is the older half of the
        /// sheets and covers, but never the one in front. Returns `false` if there are none.
        mutating func dropOldPages() -> Bool {
            let gone = stack.path.isEmpty ? stack.modals.prefix(stack.modals.count / 2) : stack.path.prefix((stack.path.count + 1) / 2)
            guard !gone.isEmpty else { return false }
            stack.path.removeAll(where: gone.contains)
            stack.modals.removeAll(where: gone.contains)
            stack.innerStacks.removeAll { stack in gone.contains { $0.id == stack.placeID } }
            for page in gone { stack.frontEntries[page.id] = nil }
            for (key, page) in nativePages where gone.contains(where: { $0.id == page.id }) { (nativePages[key], history[key]) = (nil, nil) }
            return true
        }
    }

    /// `nil` if there is no page yet.
    var saved: Saved? {
        guard let top = stack.top else { return restoredStack.map(saved) }
        return saved(restoredStack ?? stack.settled(at: top))
    }

    private func saved(_ stack: Stack) -> Saved {
        Saved(stack: stack, history: history, nativePages: nativePages, entriesOutside: entriesOutside, hiddenStacks: hiddenStacks, kinds: lastKinds)
    }

    /// Shows all these pages without their elements. Returns the one that has to load first: the one in front, or the one below a sheet or a
    /// cover, so that nobody sees an empty window behind that.
    func restore(_ saved: Saved) -> StackEntry? {
        reset()
        var stack = saved.stack
        // The numbers of the elements begin anew, and none of them is that high.
        var ids: [FyreNodeID: FyreNodeID] = [:]
        func renumber(_ stacks: inout [FyreInnerStack]) {
            for index in stacks.indices {
                let id = ids[stacks[index].id] ?? ~FyreNode.allocateInstanceID()
                ids[stacks[index].id] = id
                stacks[index].stack.id = id
            }
        }
        renumber(&stack.innerStacks)
        (history, nativePages, entriesOutside, hiddenStacks, lastKinds) = (saved.history, saved.nativePages, saved.entriesOutside, saved.hiddenStacks, saved.kinds)
        for key in hiddenStacks.keys { renumber(&hiddenStacks[key]!.stacks) }
        for inner in stack.innerStacks {
            for (count, page) in inner.path.enumerated() {
                lastStacks[page.id] = FyreInnerStack(stack: inner.stack, placeID: inner.placeID, first: inner.first, path: Array(inner.path[...count]))
            }
        }
        for page in stack.pages.reversed() { shownEntries[page.id] = page }

        let below = stack.belowModals
        guard let first = below.top else { return nil }
        rootEntry = below.root
        show(below)
        (activeCommittedEntryKey, committedEntryIndex) = (first.entryKey, currentEntryIndex)
        if !stack.modals.isEmpty { restoredStack = stack }
        return first
    }

    /// The page in front is there now. So the sheet or the cover that was in front of it opens again, and the engine follows.
    func openRestoredModal() {
        guard let restored = restoredStack else { return }
        restoredStack = nil
        guard steps.isEmpty, restored.modals.starts(with: modals), let next = restored.modals.dropFirst(modals.count).first else { return }
        var after = stack
        after.modals.append(next)
        after.innerStacks += restored.innerStacks.filter { $0.placeID == next.id }
        after.frontEntries[next.id] = restored.frontEntries[next.id]
        go(from: stack, to: after, isBack: false)
        if next != restored.modals.last { restoredStack = restored }
    }

    // MARK: - Private Transition Helpers

    /// The key of the entry that an event is about. An engine that gives none still means the same one at the same place.
    private func key(of event: FyreNavigationEvent) -> String {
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

    /// The native page for a new entry: the one that the engine had in front, unless the developer has asked for one of its own.
    private func nativePage(
        withID id: StackEntry.ID, hint: FyrePresentationHint?, in stack: Stack, losesStack: (FyreInnerStack) -> Bool
    ) -> NativePage {
        guard [nil, .replace].contains(hint), let last = activeCommittedEntryKey.flatMap({ nativePages[$0] }) else {
            return NativePage(id: id, hint: hint)
        }
        // It can only stay in a stack that the next page has, too. Otherwise, everything around that goes with it.
        let lost = stack.innerStacks.first { $0.path.contains { $0.id == last.id } && losesStack($0) }
        let place = stack.places.first { $0.id == lost?.placeID }
        return place.map { NativePage(id: $0.id, hint: $0.presentationHint) } ?? last
    }

    /// The entries to which somebody can still come back: those in the history, those that a stack shows, and those to which the engine
    /// still follows the user.
    private var knownEntries: Set<String> { Set(history.keys).union(keys(of: knownPages)) }

    /// The same without the history.
    private var knownPages: [StackEntry] {
        let hidden = hiddenStacks.values.flatMap { $0.stacks.flatMap { [$0.first] + $0.path } }
        return stack.pages + (stackBeforeSteps?.pages ?? []) + steps.map(\.move.entry) + hidden
    }

    private func keys(of pages: [StackEntry]) -> [String] { pages.flatMap { [$0.entryKey] + (entriesOutside[$0.id] ?? []) } }

    /// Forgets those of these entries to which nobody can come back any more.
    private func forgetEntries(from before: Set<String>) {
        hiddenStacks = hiddenStacks.filter { history[$0.key] != nil }
        let gone = before.subtracting(knownEntries)
        guard !gone.isEmpty else { return }
        leavingPages += coveredPages.filter { gone.contains($0.entryKey) && $0.root != nil }
        coveredPages.removeAll { gone.contains($0.entryKey) }
        for key in gone { (nativePages[key], lastKinds[key]) = (nil, nil) }
        let known = Set(knownPages.map(\.id))
        entriesOutside = entriesOutside.filter { known.contains($0.key) }
        let pages = Set(nativePages.values.map(\.id))
        lastStacks = lastStacks.filter { pages.contains($0.key) }
        shownEntries = shownEntries.filter { page in
            pages.contains(page.key) || leavingPages.contains { $0.entryKey == page.value.entryKey }
        }
        gone.sorted().forEach { onForget?($0) }
    }

    private func popToRoot(_ entry: StackEntry) {
        modals = []
        path.removeAll()
        rootEntry = entry
    }

    /// Shows a page that covers everything, or comes back to it.
    private func showInFront(_ entry: StackEntry) {
        guard rootEntry != nil else {
            rootEntry = entry
            return
        }
        switch entry.presentationHint {
        case .sheet, .fullScreenCover:
            modals = modals.prefix { $0 != entry } + [entry]
        case .push, .replace, .popToRoot, .none:
            modals = []
            appendOrUpdatePath(entry)
        }
    }

    private func appendOrUpdatePath(_ entry: StackEntry) {
        if let existingIndex = path.firstIndex(where: { $0.id == entry.id }) {
            let existing = path[existingIndex]
            if existing.entryKey != entry.entryKey || existing.url != entry.url || existing.title != entry.title
                || existing.entryIndex != entry.entryIndex
            {
                path[existingIndex] = entry
            }
            if existingIndex + 1 < path.count {
                path.removeSubrange((existingIndex + 1)...)
            }
            return
        }
        // Enforce strictly monotonic entryIndex along `path`.
        while let last = path.last, frontEntry(of: last).entryIndex >= entry.entryIndex {
            path.removeLast()
        }
        path.append(entry)
    }

    private func dropOldestPages() {
        func hasOnlyFiles(_ page: FyreCoveredPage) -> Bool { page.root == nil && page.files.hasFiles }
        while coveredPages.count(where: { !hasOnlyFiles($0) }) > max(0, maxCoveredPages),
              let index = coveredPages.firstIndex(where: { !hasOnlyFiles($0) && !hasOpenView($0) }) {
            let page = coveredPages.remove(at: index)
            onlyWithFiles(page).map { coveredPages.insert($0, at: index) }
        }
    }
}
