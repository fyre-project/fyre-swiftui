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
            onUserPop?(userWentBack(from: stack(path: oldValue)))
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

    /// The address of the page that the engine shows. After the user has gone back, the engine needs a moment to follow.
    private var enginePageURL: URL? { stackBeforePop?.top?.url ?? activeURL }

    /// The address of the page with `node`.
    func pageURL(of node: FyreNode) -> URL? {
        coveredPage(with: node)?.url ?? enginePageURL
    }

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
            } else {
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
            } else {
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

    /// Callback invoked when `window.open` requests a new window/tab.
    @ObservationIgnored
    public var onWindowOpen: (@MainActor (URL) -> Void)?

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
        var top: StackEntry?
    }

    private func stack(path: [StackEntry], sheet: StackEntry? = nil, cover: StackEntry? = nil) -> Stack {
        let sheet = sheet ?? activeSheet
        let cover = cover ?? activeFullScreenCover
        let top = nextEntry ?? (cover ?? sheet ?? path.last ?? rootEntry).map(frontEntry)
        return Stack(path: path, sheet: sheet, cover: cover, innerStacks: innerStacks, top: top)
    }

    /// What the user saw before going to another page that is still there, until the engine has followed.
    @ObservationIgnored
    private var stackBeforePop: Stack?

    /// The pages of the engine's history, by their place in it, each with the inner stack in which it was opened.
    @ObservationIgnored
    private var history: [Int: (entryKey: StackEntry.ID, innerStackID: FyreNodeID?)] = [:]

    private func isInHistory(_ entry: StackEntry) -> Bool { history[entry.entryIndex]?.entryKey == entry.id }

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
        handleNavigationEvent(event) { currentRoot.map { ($0, FyrePageFiles()) } }
    }

    /// Processes a navigation event of the engine.
    ///
    /// `leavePage` returns the page that the user leaves, if that has not been ``cover(_:)``ed yet. Nothing calls it if
    /// the user stays on the page, or cannot come back to it. `innerStack` returns the ``FyreNode/viewID`` of the stack in
    /// which a new page appears, or `nil` if it covers everything.
    func handleNavigationEvent(
        _ event: FyreNavigationEvent,
        innerStack: () -> FyreNodeID? = { nil },
        leavePage: () -> (root: FyreNode, files: FyrePageFiles)?
    ) {
        isApplyingEngineNavigation = true
        defer { isApplyingEngineNavigation = false }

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

        let isReplacement = event.kind == .sameDocumentReplace
            || event.presentationHint == .replace || event.presentationHint == .popToRoot
        if !isReplacement, maxCoveredPages > 0, let key = activeCommittedEntryKey ?? activeEntryKey,
           key != resolvedEntryKey, let page = leavePage()
        {
            cover(page.root, files: page.files)
        }
        let isKnown = coveredPages.contains { $0.entryKey == resolvedEntryKey }
            || ([rootEntry, activeSheet, activeFullScreenCover] + path).contains { $0?.id == resolvedEntryKey }
            || innerStacks.contains { $0.path.contains { $0.id == resolvedEntryKey } }
        if !isKnown {
            // What came after this place in the history is gone. The other inner stacks still show it.
            history = history.filter { $0.key < event.entryIndex }
            coveredPages.removeAll { page in
                page.entryIndex >= event.entryIndex && !innerStacks.contains { $0.shows(page.entryKey) }
            }
        }
        history[event.entryIndex] = (resolvedEntryKey, history[event.entryIndex]?.innerStackID)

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
                return
            }
            self.stackBeforePop = nil
        }

        let expectedEntry = nextEntry
        nextEntry = nil
        switch event.kind {
        case _ where showInInnerStack(entry, event: event, insteadOf: expectedEntry, in: innerStack):
            history[event.entryIndex]?.innerStackID = innerStacks.first { $0.path.contains(entry) }?.id

        case .committed:
            applyCommittedOrPush(entry: entry, allowTraversal: true)

        case .sameDocumentPush:
            applyCommittedOrPush(entry: entry, allowTraversal: false)

        case .sameDocumentReplace:
            applyReplace(entry: entry)

        case .sameDocumentTraverse:
            applyTraverse(entry: entry)
        }

        if entry.presentationHint == .popToRoot {
            coveredPages.removeAll { $0.entryKey != rootEntry?.id }
        }
        tidyInnerStacks(after: entry, keepsOthers: isFromUser)

        currentEntryIndex = event.entryIndex
        activeCommittedEntryKey = resolvedEntryKey
        committedEntryIndex = event.entryIndex
        Self.logger.debug(
            "Navigation \(event.kind.rawValue, privacy: .public) -> index \(event.entryIndex) (\(event.url.schemeAndHost, privacy: .public))"
        )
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
        goBackHandler(userWentBack(from: stack))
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
        _ = userWentBack(from: stack)
        goBackHandler()
    }

    /// Handles user dismissal of the currently presented full-screen cover.
    public func handleFullScreenCoverDismissed(goBackHandler: () -> Void) {
        guard !isApplyingEngineNavigation, activeFullScreenCover != nil else { return }
        let stack = stack(path: path)
        isHandlingUserNavigation = true
        activeFullScreenCover = nil
        isHandlingUserNavigation = false
        _ = userWentBack(from: stack)
        goBackHandler()
    }

    /// Notes that the user has left the pages in `stack` that are no longer there, and returns how many steps back that
    /// is in the history.
    private func userWentBack(from stack: Stack) -> Int {
        nextEntry = nil
        let previousIndex = stack.top?.entryIndex ?? currentEntryIndex
        currentEntryIndex = topEntry?.entryIndex ?? max(0, previousIndex - 1)
        // The user can go back once more before the engine has followed.
        stackBeforePop = stackBeforePop ?? stack
        return max(1, previousIndex - currentEntryIndex)
    }

    /// Without this, a cover on a sheet would open again on the page when the sheet closes.
    private func closeCoverOnSheet() {
        isHandlingUserNavigation = true
        activeFullScreenCover = nil
        isHandlingUserNavigation = false
    }

    /// Opens the pages, the sheet and the cover again that the user has left, because the engine could not go back.
    func undoUserPop() {
        guard let stack = stackBeforePop else { return }
        stackBeforePop = nil
        isApplyingEngineNavigation = true
        defer { isApplyingEngineNavigation = false }
        // The engine can have gone a part of the way.
        func isLeft(_ entry: StackEntry) -> Bool { entry.entryIndex <= committedEntryIndex }
        path = stack.path.filter(isLeft)
        activeSheet = stack.sheet.flatMap { isLeft($0) ? $0 : nil }
        activeFullScreenCover = stack.cover.flatMap { isLeft($0) ? $0 : nil }
        innerStacks = stack.innerStacks
        nextEntry = nil
        currentEntryIndex = committedEntryIndex
    }

    // MARK: - Stacks Inside of a Page

    /// What the engine has to do so that the user can use another page that is still there.
    enum Move: Equatable {
        case none
        case go(steps: Int)
        /// The history does not have the page any more.
        case open(URL)
    }

    func innerStack(_ id: FyreNodeID) -> FyreInnerStack? { innerStacks.first { $0.id == id } }

    /// The user has gone back in an inner stack, so that `count` pages are left in front of its first one.
    func goBack(inInnerStack id: FyreNodeID, to count: Int) -> Move {
        guard let index = innerStacks.firstIndex(where: { $0.id == id }), count < innerStacks[index].path.count else {
            return .none
        }
        let before = stack(path: path)
        let left = innerStacks[index].path[count...]
        innerStacks[index].path.removeSubrange(count...)
        if let last = innerStacks[index].path.last { return go(to: last, from: before) }
        // Without another page in front, a stack shows what the page of the tab has in it.
        return left.contains { $0.id == before.top?.id } ? go(to: innerStacks[index].first, from: before) : .none
    }

    /// The user goes on with an inner stack, whose page the engine has left for one in another stack.
    func use(innerStack id: FyreNodeID) -> Move {
        guard let last = innerStack(id)?.path.last else { return .none }
        return go(to: last, from: stack(path: path))
    }

    private func go(to entry: StackEntry, from before: Stack) -> Move {
        guard entry.id != before.top?.id else { return .none }
        stackBeforePop = stackBeforePop ?? before
        nextEntry = entry
        guard isInHistory(entry) else { return .open(entry.url) }
        let steps = entry.entryIndex - currentEntryIndex
        currentEntryIndex = entry.entryIndex
        return .go(steps: steps)
    }

    /// Shows an entry in one of the inner stacks. Returns `false` if it belongs somewhere else.
    ///
    /// `expected` is the page that the user has gone to. If the history did not have it any more, the engine has opened its
    /// address again, and the new page takes its place.
    private func showInInnerStack(
        _ entry: StackEntry, event: FyreNavigationEvent, insteadOf expected: StackEntry?, in stackID: () -> FyreNodeID?
    ) -> Bool {
        guard entry.presentationHint != .popToRoot, let topPlace else { return false }
        let known = expected.flatMap { isInHistory($0) ? nil : $0 } ?? entry
        if let index = innerStacks.firstIndex(where: { $0.path.contains(known) }) {
            closePlaces(above: innerStacks[index].placeID)
            replace(known, with: entry, inInnerStackAt: index)
            return true
        }
        let front = frontEntry(of: topPlace)
        let isReplacement = event.kind == .sameDocumentReplace || entry.presentationHint == .replace
            || (event.kind == .committed && entry.entryIndex == currentEntryIndex)
        if isReplacement {
            guard let index = innerStacks.firstIndex(where: { $0.path.contains(front) }) else { return false }
            if event.kind == .sameDocumentReplace || stackID() == innerStacks[index].id {
                replace(front, with: entry, inInnerStackAt: index)
                return true
            }
            innerStacks[index].path.removeAll { $0 == front }
            frontEntries[topPlace.id] = innerStacks[index].path.last ?? innerStacks[index].first
            guard activeSheet == nil, activeFullScreenCover == nil else { return false }
            appendOrUpdatePath(entry)
            return true
        }
        guard event.kind == .sameDocumentPush || entry.entryIndex > currentEntryIndex,
              entry.presentationHint == nil || entry.presentationHint == .push,
              let stackID = event.kind == .sameDocumentTraverse ? history[entry.entryIndex]?.innerStackID : stackID()
        else {
            return false
        }
        let index = innerStacks.firstIndex { $0.id == stackID } ?? innerStacks.endIndex
        if index == innerStacks.endIndex {
            innerStacks.append(FyreInnerStack(id: stackID, placeID: topPlace.id, first: front, path: []))
        } else if innerStacks[index].path.isEmpty {
            innerStacks[index].first = front
        }
        innerStacks[index].path.append(entry)
        frontEntries[topPlace.id] = entry
        return true
    }

    private func replace(_ old: StackEntry, with entry: StackEntry, inInnerStackAt index: Int) {
        innerStacks[index].path = innerStacks[index].path.map { $0 == old ? entry : $0 }
        frontEntries[innerStacks[index].placeID] = entry
        guard old.id != entry.id else { return }
        // The new page goes on with the views of the old one.
        for page in coveredPages.indices where coveredPages[page].entryKey == old.id { coveredPages[page].entryKey = entry.id }
    }

    private func closePlaces(above placeID: StackEntry.ID) {
        guard activeFullScreenCover?.id != placeID else { return }
        activeFullScreenCover = nil
        guard activeSheet?.id != placeID else { return }
        activeSheet = nil
        path.removeSubrange(((path.firstIndex { $0.id == placeID }).map { $0 + 1 } ?? 0)...)
    }

    /// Removes what the user has left with the way to `entry`.
    private func tidyInnerStacks(after entry: StackEntry, keepsOthers: Bool) {
        let places = Set(places.map(\.id))
        innerStacks.removeAll { !places.contains($0.placeID) }
        frontEntries = frontEntries.filter { places.contains($0.key) }
        if places.contains(entry.id) { frontEntries[entry.id] = nil }
        for index in innerStacks.indices where innerStacks[index].placeID == topPlace?.id {
            if let position = innerStacks[index].path.firstIndex(of: entry) {
                innerStacks[index].path.removeSubrange((position + 1)...)
            } else if !keepsOthers, entry.entryIndex < committedEntryIndex {
                innerStacks[index].path.removeAll { $0.entryIndex > entry.entryIndex && isInHistory($0) }
            }
        }
    }

    /// Forgets the stacks that show only what the page around them has inside of them.
    func dropEmptyInnerStacks(keeping: (FyreInnerStack) -> Bool = { _ in true }) {
        innerStacks.removeAll { $0.path.isEmpty || !keeping($0) }
    }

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
    func cover(_ root: FyreNode, files: FyrePageFiles) {
        guard maxCoveredPages > 0, let key = activeCommittedEntryKey ?? activeEntryKey else { return }
        coveredPages.removeAll { $0.entryKey == key }
        coveredPages.append(
            FyreCoveredPage(
                entryKey: key, entryIndex: committedEntryIndex, url: enginePageURL, files: files, root: root
            )
        )
        dropOldestPages()
    }

    /// Takes the page away that the engine shows again.
    func uncover() -> FyreCoveredPage? {
        guard let index = coveredPages.firstIndex(where: { $0.entryKey == activeCommittedEntryKey }) else { return nil }
        return coveredPages.remove(at: index)
    }

    /// Forgets all covered pages, for example when memory is short. One that is still on the screen stays.
    public func dropCoveredPages() {
        let shown = [path.last ?? rootEntry, activeSheet, activeFullScreenCover].compactMap { $0.map(frontEntry)?.id }
        coveredPages.removeAll { page in
            !shown.contains(page.entryKey) && !innerStacks.contains { $0.shows(page.entryKey) }
        }
    }

    /// Lets go of the files of all covered pages.
    func dropFiles() {
        for index in coveredPages.indices { coveredPages[index].files = FyrePageFiles() }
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
        coveredPages.removeAll()
        openedViews.removeAll()
        innerStacks.removeAll()
        frontEntries.removeAll()
        nextEntry = nil
        history.removeAll()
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

    private func applyCommittedOrPush(entry: StackEntry, allowTraversal: Bool) {
        if entry.presentationHint == .popToRoot {
            activeSheet = nil
            activeFullScreenCover = nil
            path.removeAll()
            rootEntry = entry
            return
        }

        // Check backward traversal BEFORE modal presentation branches so a backward `.committed`
        // returning to an earlier `.sheet` / `.fullScreenCover` trims newer `path` entries first.
        if rootEntry != nil && allowTraversal && entry.entryIndex < currentEntryIndex {
            applyTraverse(entry: entry)
            return
        }

        switch entry.presentationHint {
        case .sheet:
            if rootEntry == nil {
                rootEntry = entry
            } else {
                activeFullScreenCover = nil
                activeSheet = entry
            }
            return

        case .fullScreenCover:
            if rootEntry == nil {
                rootEntry = entry
            } else {
                activeFullScreenCover = entry
            }
            return

        case .popToRoot:
            activeSheet = nil
            activeFullScreenCover = nil
            path.removeAll()
            rootEntry = entry
            return

        case .replace:
            replaceActiveEntry(with: entry)
            return

        case .push, .none:
            break
        }

        guard let existingRoot = rootEntry else {
            rootEntry = entry
            return
        }

        if allowTraversal && entry.entryIndex == currentEntryIndex {
            if existingRoot.id == entry.id && path.isEmpty && activeSheet == nil && activeFullScreenCover == nil {
                rootEntry = entry
            } else {
                replaceActiveEntry(with: entry)
            }
            return
        }

        activeSheet = nil
        activeFullScreenCover = nil
        appendOrUpdatePath(entry)
    }

    private func applyReplace(entry: StackEntry) {
        switch entry.presentationHint {
        case .sheet:
            if rootEntry == nil {
                rootEntry = entry
            } else {
                activeFullScreenCover = nil
                activeSheet = entry
            }
        case .fullScreenCover:
            if rootEntry == nil {
                rootEntry = entry
            } else {
                activeFullScreenCover = entry
            }
        case .popToRoot:
            activeSheet = nil
            activeFullScreenCover = nil
            path.removeAll()
            rootEntry = entry
        case .replace, .push, .none:
            replaceActiveEntry(with: entry)
        }
    }

    private func applyTraverse(entry: StackEntry) {
        if entry.presentationHint == .popToRoot {
            activeSheet = nil
            activeFullScreenCover = nil
            path.removeAll()
            rootEntry = entry
            return
        }

        if entry.entryIndex < currentEntryIndex {
            // Backward traversal (e.g. history.back() or history.go(-N)):
            // dismiss modals and pop stack entries newer than target entryIndex.
            if let cover = activeFullScreenCover, cover.entryIndex > entry.entryIndex {
                activeFullScreenCover = nil
            }
            if let sheet = activeSheet, sheet.entryIndex > entry.entryIndex {
                activeSheet = nil
            }

            path.removeAll { $0.entryIndex > entry.entryIndex }

            if let cover = activeFullScreenCover, cover.entryIndex == entry.entryIndex {
                if cover.id != entry.id || cover.url != entry.url || cover.title != entry.title {
                    activeFullScreenCover = entry
                }
            } else if let sheet = activeSheet, sheet.entryIndex == entry.entryIndex {
                if sheet.id != entry.id || sheet.url != entry.url || sheet.title != entry.title {
                    activeSheet = entry
                }
            } else if let last = path.last, last.entryIndex == entry.entryIndex {
                // Avoid replacing an already-mounted stack destination when only
                // presentationHint metadata differs (e.g. returning from a sheet),
                // so SwiftUI NavigationStack does not tear down and re-push the view.
                if last.id != entry.id || last.url != entry.url || last.title != entry.title {
                    path[path.count - 1] = entry
                }
            } else if let root = rootEntry, entry.entryIndex <= root.entryIndex {
                if root.id != entry.id || root.url != entry.url || root.title != entry.title {
                    rootEntry = entry
                }
            } else if rootEntry == nil {
                rootEntry = entry
            } else {
                // Entry sits between root and previously popped entries.
                switch entry.presentationHint {
                case .sheet:
                    activeFullScreenCover = nil
                    activeSheet = entry
                case .fullScreenCover:
                    activeFullScreenCover = entry
                default:
                    appendOrUpdatePath(entry)
                }
            }
        } else if entry.entryIndex > currentEntryIndex {
            // Forward traversal (e.g. history.forward() or history.go(+N)).
            switch entry.presentationHint {
            case .sheet:
                activeFullScreenCover = nil
                activeSheet = entry
            case .fullScreenCover:
                activeFullScreenCover = entry
            case .replace:
                replaceActiveEntry(with: entry)
            case .popToRoot:
                activeSheet = nil
                activeFullScreenCover = nil
                path.removeAll()
                rootEntry = entry
            case .push, .none:
                activeSheet = nil
                activeFullScreenCover = nil
                if rootEntry == nil {
                    rootEntry = entry
                } else {
                    appendOrUpdatePath(entry)
                }
            }
        } else {
            // Same index traversal: update metadata in place.
            replaceActiveEntry(with: entry)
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

    private func replaceActiveEntry(with entry: StackEntry) {
        if let cover = activeFullScreenCover {
            if cover.id != entry.id || cover.url != entry.url || cover.title != entry.title || cover.entryIndex != entry.entryIndex {
                activeFullScreenCover = entry
            }
        } else if let sheet = activeSheet {
            if sheet.id != entry.id || sheet.url != entry.url || sheet.title != entry.title || sheet.entryIndex != entry.entryIndex {
                activeSheet = entry
            }
        } else if let last = path.last {
            if last.id != entry.id || last.url != entry.url || last.title != entry.title || last.entryIndex != entry.entryIndex {
                path[path.count - 1] = entry
            }
        } else if let root = rootEntry {
            if root.id != entry.id || root.url != entry.url || root.title != entry.title || root.entryIndex != entry.entryIndex {
                rootEntry = entry
            }
        } else {
            rootEntry = entry
        }
    }

    private func dropOldestPages() {
        coveredPages.removeFirst(max(0, coveredPages.count - max(0, maxCoveredPages)))
    }
}
