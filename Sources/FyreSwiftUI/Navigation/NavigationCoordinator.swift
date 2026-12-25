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
            guard !isApplyingEngineNavigation, !isHandlingUserNavigation, path.count < oldValue.count else { return }
            let steps = userWentBack(from: stack(path: oldValue))
            if steps > 0 { onUserPop?(steps) }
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
            guard !isApplyingEngineNavigation, !isHandlingUserNavigation else { return }
            guard oldValue != nil, activeSheet == nil else { return }
            let stack = stack(path: path, sheet: oldValue)
            closeCoverOnSheet()
            let steps = userWentBack(from: stack)
            if steps > 1, let onUserPop {
                onUserPop(steps)
            } else if steps > 0 {
                onUserDismissSheet?()
            }
        }
    }

    /// Currently presented full-screen cover entry, if any.
    public var activeFullScreenCover: StackEntry? {
        didSet {
            guard !isApplyingEngineNavigation, !isHandlingUserNavigation else { return }
            guard oldValue != nil, activeFullScreenCover == nil else { return }
            let steps = userWentBack(from: stack(path: path, sheet: activeSheet, cover: oldValue))
            if steps > 1, let onUserPop {
                onUserPop(steps)
            } else if steps > 0 {
                onUserDismissFullScreenCover?()
            }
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

    /// Shows an address in another window. Without it, the tab shows the address itself.
    @ObservationIgnored
    public var onWindowOpen: (@MainActor (FyreWindowOpenRequest) -> Void)?

    /// Callback invoked when the user pops `popCount` entries interactively (e.g. swipe-back or Back button).
    @ObservationIgnored
    public var onUserPop: (@MainActor (Int) -> Void)?

    /// Callback invoked when the user dismisses the active sheet interactively.
    @ObservationIgnored
    public var onUserDismissSheet: (@MainActor () -> Void)?

    /// Callback invoked when the user dismisses the active full-screen cover interactively.
    @ObservationIgnored
    public var onUserDismissFullScreenCover: (@MainActor () -> Void)?

    @ObservationIgnored
    private var isApplyingEngineNavigation: Bool = false

    @ObservationIgnored
    private var isHandlingUserNavigation: Bool = false

    /// What the user sees, and what is below.
    private struct Stack {
        var path: [StackEntry]
        var sheet: StackEntry?
        var cover: StackEntry?
        var innerStacks: [FyreInnerStack]
        var nextEntry: StackEntry?
        var top: StackEntry?
    }

    private func stack(path: [StackEntry], sheet: StackEntry? = nil, cover: StackEntry? = nil) -> Stack {
        let sheet = sheet ?? activeSheet
        let cover = cover ?? activeFullScreenCover
        let top = nextEntry ?? (cover ?? sheet ?? path.last ?? rootEntry).map(frontEntry)
        return Stack(path: path, sheet: sheet, cover: cover, innerStacks: innerStacks, nextEntry: nextEntry, top: top)
    }

    private func show(_ stack: Stack) {
        let wasApplying = isApplyingEngineNavigation
        isApplyingEngineNavigation = true
        defer { isApplyingEngineNavigation = wasApplying }
        path = stack.path
        activeSheet = stack.sheet
        activeFullScreenCover = stack.cover
        innerStacks = stack.innerStacks
        nextEntry = stack.nextEntry
        currentEntryIndex = stack.top?.entryIndex ?? 0
    }

    /// What the user saw before going to another page that is still there, until the engine has followed.
    @ObservationIgnored
    private var stackBeforePop: Stack?

    /// The first entry of the page that can ask before the user leaves it (client-spec 9.5). `nil` if none can.
    var entryThatCanAsk: Int?

    /// What the user wants to see after a step back. Until the engine has agreed, the page stays.
    @ObservationIgnored
    private var heldStep: Stack?

    var isHoldingStep: Bool { heldStep != nil }

    /// The pages of the engine's history, by their place in it.
    @ObservationIgnored
    private var history: [Int: StackEntry.ID] = [:]

    private func isInHistory(_ entry: StackEntry) -> Bool { history[entry.entryIndex] == entry.id }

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
        defer { isApplyingEngineNavigation = false }

        let isStep = event.presentationHint == nil && [.sameDocumentTraverse, .committed].contains(event.kind)
        if isStep, isHoldingStep, event.entryIndex < topEntry?.entryIndex ?? 0 {
            // The engine has agreed. From here on, this is a step like any other.
            takeHeldStep()
        } else if event.kind == .sameDocumentTraverse, event.entryIndex == committedEntryIndex, event.entryIndex > currentEntryIndex {
            // It ends where it began. The user has left the page already.
            undoUserPop()
        }
        // A page can change its address meanwhile.
        if event.kind != .sameDocumentReplace { heldStep = nil }

        let resolvedEntryKey: String
        if event.entryKey.isEmpty {
            let canReuseExistingID: Bool = switch event.kind {
            case .sameDocumentTraverse, .sameDocumentReplace:
                event.presentationHint != .popToRoot
            case .committed:
                event.presentationHint != .popToRoot && event.entryIndex <= currentEntryIndex
            case .sameDocumentPush:
                false
            }
            if canReuseExistingID, let existingID = existingEntryID(at: event.entryIndex) {
                resolvedEntryKey = existingID
            } else {
                syntheticKeyCounter &+= 1
                resolvedEntryKey = "fyre-entry-\(event.entryIndex)-\(syntheticKeyCounter)"
            }
        } else {
            resolvedEntryKey = event.entryKey
        }

        let isKnown = history[event.entryIndex] == resolvedEntryKey
        let isReplacement = !history.isEmpty && event.entryIndex == committedEntryIndex
        if !isReplacement, event.presentationHint != .popToRoot, maxCoveredPages > 0,
           let key = activeCommittedEntryKey ?? activeEntryKey, key != resolvedEntryKey, let page = leavePage()
        {
            cover(page.root, url: page.url, files: page.files)
        }
        // What came after a new page in the history is gone.
        if !isKnown, !isReplacement { history = history.filter { $0.key < event.entryIndex } }
        history[event.entryIndex] = resolvedEntryKey

        let entry = StackEntry(
            id: resolvedEntryKey,
            entryIndex: event.entryIndex,
            url: event.url,
            title: event.title,
            presentationHint: event.presentationHint
        )

        // What the user has not used stays as it is.
        let isFromUser = stackBeforePop != nil
        if let stackBeforePop {
            // An engine that goes back step by step reports pages that the user has already left.
            let isOnTheWay = (event.kind == .sameDocumentTraverse || event.kind == .committed)
                && event.presentationHint == nil
                && event.entryIndex > currentEntryIndex
                && event.entryIndex < stackBeforePop.top?.entryIndex ?? 0
            if isOnTheWay {
                activeCommittedEntryKey = resolvedEntryKey
                committedEntryIndex = event.entryIndex
                Self.logger.debug("Passed index \(event.entryIndex) on the way back to \(self.currentEntryIndex)")
                return .whereItWas
            }
            self.stackBeforePop = nil
        }

        let sharedStack = sharedStack()
        // A page that is not new appears where it was. If that is gone, or if it covered everything there, it does so now.
        let hasCoveredAll = isKnown && lastStacks[entry.id] == nil
        var arrival = Arrival.whereItWas
        if !isReplacement { leaveLaterPages(than: entry, isFromUser: isFromUser) }
        if let nextEntry, !isInHistory(nextEntry), let topPlace {
            // The history had lost the page to which the user has gone. So it has another place there now.
            replace(nextEntry, with: entry)
            frontEntries[topPlace.id] = entry
            for page in coveredPages.indices where coveredPages[page].entryKey == nextEntry.id { coveredPages[page].entryKey = entry.id }
        } else if entry.presentationHint == .popToRoot {
            popToRoot(entry)
            arrival = sharedStack == nil ? .inFront : .inSharedStack
        } else if comeBack(to: entry, isFromUser: isFromUser) {
            // It is in the stack in which it was.
        } else if isReplacement {
            replaceFront(with: entry, keepsPlace: sharedStack != nil || event.kind == .sameDocumentReplace)
            if !isKnown { arrival = sharedStack == nil ? .inFront : .inSharedStack }
        } else if !isKnown, push(entry, onto: sharedStack) {
            arrival = .inSharedStack
        } else {
            showInFront(entry, isPush: event.kind == .sameDocumentPush)
            if !hasCoveredAll { arrival = .inFront }
        }
        if arrival == .inFront { lastStacks[entry.id] = nil }
        nextEntry = nil
        let places = Set(places.map(\.id))
        innerStacks.removeAll { !places.contains($0.placeID) }
        frontEntries = frontEntries.filter { places.contains($0.key) }
        if places.contains(entry.id) { frontEntries[entry.id] = nil }
        // Nobody can come back to a page that is neither in the history nor in a stack.
        func isGone(_ entryKey: StackEntry.ID) -> Bool {
            !history.values.contains(entryKey) && !innerStacks.contains { $0.shows(entryKey) }
        }
        coveredPages.removeAll { isGone($0.entryKey) }
        lastStacks = lastStacks.filter { !isGone($0.key) }

        currentEntryIndex = event.entryIndex
        activeCommittedEntryKey = resolvedEntryKey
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

    // MARK: - User-Driven Pop & Modal Dismissal

    /// Handles an interactive user pop (such as swipe-back or Back button tap).
    ///
    /// Ignored while an engine-driven navigation event is being applied so we
    /// never issue duplicate `goBack()` commands to the engine.
    public func handleUserPop(newPathCount: Int, goBackHandler: (Int) -> Void) {
        guard !isApplyingEngineNavigation, newPathCount < path.count else { return }
        let stack = stack(path: path)
        isHandlingUserNavigation = true
        path.removeLast(path.count - max(0, newPathCount))
        isHandlingUserNavigation = false
        let steps = userWentBack(from: stack)
        if steps > 0 { goBackHandler(steps) }
    }

    /// Handles user dismissal of the currently presented sheet.
    ///
    /// When the sheet owns a nested full-screen cover, dismisses the nested cover as well.
    public func handleSheetDismissed(goBackHandler: () -> Void) {
        guard !isApplyingEngineNavigation, activeSheet != nil else { return }
        let stack = stack(path: path)
        isHandlingUserNavigation = true
        activeSheet = nil
        isHandlingUserNavigation = false
        closeCoverOnSheet()
        if userWentBack(from: stack) > 0 { goBackHandler() }
    }

    /// Handles user dismissal of the currently presented full-screen cover.
    public func handleFullScreenCoverDismissed(goBackHandler: () -> Void) {
        guard !isApplyingEngineNavigation, activeFullScreenCover != nil else { return }
        let stack = stack(path: path)
        isHandlingUserNavigation = true
        activeFullScreenCover = nil
        isHandlingUserNavigation = false
        if userWentBack(from: stack) > 0 { goBackHandler() }
    }

    /// Notes that the user has left the pages in `stack` that are no longer there, and returns how many steps back that
    /// is in the history. It is 0 if the engine is already busy with such a step.
    private func userWentBack(from stack: Stack) -> Int {
        nextEntry = nil
        let previousIndex = stack.top?.entryIndex ?? currentEntryIndex
        let index = topEntry?.entryIndex ?? max(0, previousIndex - 1)
        let steps = max(1, previousIndex - index)
        if canAsk(onTheWayFrom: previousIndex, to: index) { return hold(stepFrom: stack) ? steps : 0 }
        currentEntryIndex = index
        // The user can go back once more before the engine has followed.
        stackBeforePop = stackBeforePop ?? stack
        return steps
    }

    // MARK: - Pages That Can Ask

    /// Whether a page that can ask is lost if the user goes back from one entry to another.
    func canAsk(onTheWayFrom current: Int, to target: Int) -> Bool {
        guard let entryThatCanAsk else { return false }
        return target < entryThatCanAsk && entryThatCanAsk <= current
    }

    /// The same for a step back from a place, for example when the user closes a sheet.
    func canAsk(beforeLeaving place: StackEntry) -> Bool {
        // This comes first, so that a view does not follow the whole stack while no page can ask.
        guard entryThatCanAsk != nil else { return false }
        let places = places
        guard let current = topEntry, let index = places.firstIndex(of: place), index + 1 < places.count else { return false }
        return canAsk(onTheWayFrom: current.entryIndex, to: frontEntry(of: places[index + 1]).entryIndex)
    }

    /// Shows the pages again, and keeps the step for later. Returns `false` if there is such a step already: somebody who taps
    /// twice wants to go back once.
    private func hold(stepFrom before: Stack) -> Bool {
        let isFirst = heldStep == nil
        if isFirst { heldStep = stack(path: path) }
        show(before)
        return isFirst
    }

    /// The user goes back, because the engine has agreed or says nothing.
    func takeHeldStep() {
        guard let heldStep else { return }
        self.heldStep = nil
        stackBeforePop = stackBeforePop ?? stack(path: path)
        show(heldStep)
    }

    /// The user stays.
    func dropHeldStep() { heldStep = nil }

    /// A question comes when the user has already left the page. Then the page comes back.
    func bringBackPage() {
        guard stackBeforePop != nil else { return }
        let step = stack(path: path)
        undoUserPop()
        heldStep = step
    }

    /// Without this, a cover on a sheet would open again on the page when the sheet closes.
    private func closeCoverOnSheet() {
        isHandlingUserNavigation = true
        activeFullScreenCover = nil
        isHandlingUserNavigation = false
    }

    /// Opens the pages, the sheet and the cover again that the user has left, because the engine could not go back.
    func undoUserPop() {
        guard var stack = stackBeforePop else { return }
        stackBeforePop = nil
        heldStep = nil
        // The engine can have gone a part of the way.
        func isLeft(_ entry: StackEntry) -> Bool { entry.entryIndex > committedEntryIndex }
        stack.path.removeAll(where: isLeft)
        if stack.sheet.map(isLeft) == true { stack.sheet = nil }
        if stack.cover.map(isLeft) == true { stack.cover = nil }
        stack.nextEntry = nil
        show(stack)
        currentEntryIndex = committedEntryIndex
    }

    // MARK: - Stacks Inside of a Page

    /// What the engine has to do so that the user can use another page that is still there.
    enum Move: Equatable {
        case none
        case go(steps: Int)
        /// The page is in another stack, or the history does not have it any more.
        case show(StackEntry)
    }

    func innerStack(_ id: FyreNodeID) -> FyreInnerStack? { innerStacks.first { $0.id == id } }

    /// The user has gone back in an inner stack, so that `count` pages are left in front of its first one.
    func goBack(inInnerStack id: FyreNodeID, to count: Int) -> Move {
        guard let index = innerStacks.firstIndex(where: { $0.id == id }), count < innerStacks[index].path.count else {
            return .none
        }
        let before = stack(path: path)
        innerStacks[index].path.removeSubrange(count...)
        return go(to: innerStacks[index].path.last ?? innerStacks[index].first, from: before, isLeaving: true)
    }

    /// The user goes on with an inner stack, whose page the engine has left for one in another stack.
    func use(innerStack id: FyreNodeID) -> Move {
        guard let last = innerStack(id)?.path.last else { return .none }
        return go(to: last, from: stack(path: path), isLeaving: false)
    }

    /// `isLeaving` is false if the pages in between stay where they are.
    private func go(to entry: StackEntry, from before: Stack, isLeaving: Bool) -> Move {
        guard entry.id != before.top?.id else { return .none }
        let steps = entry.entryIndex - currentEntryIndex
        nextEntry = entry
        if isLeaving, isInHistory(entry), canAsk(onTheWayFrom: currentEntryIndex, to: entry.entryIndex) {
            return hold(stepFrom: before) ? .go(steps: steps) : .none
        }
        stackBeforePop = stackBeforePop ?? before
        guard isInHistory(entry) else { return .show(entry) }
        currentEntryIndex = entry.entryIndex
        return isLeaving ? .go(steps: steps) : .show(entry)
    }

    /// Opens a new page in an inner stack. Returns `false` if it covers everything.
    private func push(_ entry: StackEntry, onto id: FyreNodeID?) -> Bool {
        guard let id, let topPlace, ![.sheet, .fullScreenCover].contains(entry.presentationHint) else { return false }
        let front = frontEntry(of: topPlace)
        var stack = innerStack(id) ?? FyreInnerStack(id: id, placeID: topPlace.id, first: front, path: [])
        if stack.path.isEmpty { stack.first = front }
        stack.path.append(entry)
        show(stack)
        return true
    }

    /// Shows a page again in the inner stack in which it was. Returns `false` if it was in none, or if that is gone.
    private func comeBack(to entry: StackEntry, isFromUser: Bool) -> Bool {
        guard let topPlace, topPlace != entry else { return false }
        let isSeen = isFromUser && entry == topEntry
        if isSeen { frontEntries[topPlace.id] = entry }
        var stack = innerStacks.first { $0.path.contains(entry) }
        if stack == nil, let last = lastStacks[entry.id], !isSeen || innerStack(last.id)?.path.isEmpty != false {
            // The user has left it there.
            stack = last
            stack?.path.removeAll { !isInHistory($0) }
        } else if isSeen {
            // The user has gone back to it in another stack. The one that also has it stays as it is.
            return true
        }
        guard var stack, stack.placeID == topPlace.id, let position = stack.path.firstIndex(of: entry) else { return isSeen }
        stack.path.replaceSubrange(position..., with: [entry])
        show(stack)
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
            replace(front, with: entry)
        } else if activeSheet == nil, activeFullScreenCover == nil, front != topPlace {
            // It covers everything.
            removeFromInnerStacks { $0 == front }
            path.append(entry)
        } else {
            replace(topPlace, with: entry, keepsStacks: false)
        }
    }

    private func show(_ stack: FyreInnerStack) {
        guard let entry = stack.path.last else { return }
        innerStacks.removeAll { $0.id == stack.id }
        innerStacks.append(stack)
        frontEntries[stack.placeID] = entry
        lastStacks[entry.id] = stack
    }

    /// Where one of these pages was in front, the stack in which it was shows the page before.
    private func removeFromInnerStacks(where isLeft: (StackEntry) -> Bool) {
        for index in innerStacks.indices { innerStacks[index].path.removeAll(where: isLeft) }
        for place in places {
            while let front = frontEntries[place.id], isLeft(front) {
                frontEntries[place.id] = lastStacks[front.id].flatMap { innerStack($0.id)?.path.last ?? $0.first }
            }
        }
    }

    /// Puts another page in the place of `old`, wherever that is. `keepsStacks` says whether it has the same stacks inside.
    private func replace(_ old: StackEntry, with new: StackEntry, keepsStacks: Bool = true) {
        func renamed(_ entry: StackEntry) -> StackEntry { entry == old ? new : entry }
        rootEntry = rootEntry.map(renamed)
        path = path.map(renamed)
        activeSheet = activeSheet.map(renamed)
        activeFullScreenCover = activeFullScreenCover.map(renamed)
        guard keepsStacks else { return }
        innerStacks = innerStacks.map { $0.replacing(old, with: new) }
        lastStacks = lastStacks.mapValues { $0.replacing(old, with: new) }
        if let stack = lastStacks.removeValue(forKey: old.id) { lastStacks[new.id] = stack }
        frontEntries = frontEntries.mapValues(renamed)
        if let front = frontEntries.removeValue(forKey: old.id) { frontEntries[new.id] = front }
    }

    /// A way through the history also leads out of the pages that come later there. If the user has only gone back in one
    /// stack, or to another one, the others stay as they are.
    private func leaveLaterPages(than entry: StackEntry, isFromUser: Bool) {
        if let cover = activeFullScreenCover, cover.entryIndex > entry.entryIndex { activeFullScreenCover = nil }
        if let sheet = activeSheet, sheet.entryIndex > entry.entryIndex { activeSheet = nil }
        path.removeAll { $0.entryIndex > entry.entryIndex }
        guard !isFromUser else { return }
        // What a new page has pushed out of the history stays, too.
        removeFromInnerStacks { $0.entryIndex > entry.entryIndex && isInHistory($0) }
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
        stackBeforePop = nil
        heldStep = nil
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

    private func existingEntryID(at entryIndex: Int) -> String? {
        if let cover = activeFullScreenCover, cover.entryIndex == entryIndex {
            return cover.id
        }
        if let sheet = activeSheet, sheet.entryIndex == entryIndex {
            return sheet.id
        }
        if let match = path.last(where: { $0.entryIndex == entryIndex }) {
            return match.id
        }
        if let root = rootEntry, root.entryIndex == entryIndex {
            return root.id
        }
        return innerStacks.flatMap(\.path).first { $0.entryIndex == entryIndex && isInHistory($0) }?.id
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
            replace(topPlace, with: entry, keepsStacks: topPlace == entry)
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
