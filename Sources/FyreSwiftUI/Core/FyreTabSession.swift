import Foundation
import Observation
import os
import Synchronization
import FyreBridge
#if os(macOS)
import AppKit
#elseif os(iOS) || os(tvOS) || os(visionOS)
import UIKit
#endif

/// A non-blocking diagnostic message surfaced for debugging in development builds.
struct FyreDebugDiagnostic: Identifiable, Sendable, Equatable {
    let id: UUID
    let timestamp: Date
    let severity: FyreDiagnosticSeverity
    let code: String?
    let category: String
    let message: String
    let hint: String?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        severity: FyreDiagnosticSeverity = .warning,
        code: String? = nil,
        category: String,
        message: String,
        hint: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.severity = severity
        self.code = code
        self.category = category
        self.message = message
        self.hint = hint
    }
}

/// Programmatic scroll command dispatched from the engine (`scrollTo` / `scrollIntoView`).
///
/// One `<ScrollView>`, `<List>`, `<Table>` or `<Form>` carries out `scrollTo`. For `scrollIntoView`, all of them
/// around the element have their turn, from the outside to the inside.
struct FyreScrollCommand: Identifiable, Sendable, Equatable {
    enum Target: Sendable, Equatable {
        case offset(containerNodeID: FyreNodeID, x: Double, y: Double)
        case node(nodeID: FyreNodeID, anchor: FyreScrollAnchor)
    }

    let id: UInt64
    let target: Target
    /// Whether to scroll smoothly. Never with Reduce Motion, even if the page asks for it.
    let animated: Bool
    /// The container inside the first one that has its turn now.
    var innerContainerID: FyreNodeID?
    /// Whether this says where the user has left the page. A view that is still there has never left that place.
    var isForNewViews = false

    init(id: UInt64, target: Target, animated: Bool) {
        self.id = id
        self.target = target
        self.animated = animated
    }
}

/// A tab: its page, its history, and what the user does in it.
///
/// A ``FyreView`` with an address opens a tab by itself. For a bar with the address, or a button that goes back, open one with
/// ``FyreEngine/openTab(url:isScriptClosable:)``, and give it to the ``FyreView``.
@Observable
@MainActor
public final class FyreTabSession: Identifiable {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    private static let maxDiagnostics = 20
    private static let maxHistoryTraversalSteps = 1_024

    private struct PendingGeometryUpdate {
        let nodeID: FyreNodeID
        let instanceID: UInt64
        let frame: FyreRect
        let isRendered: Bool
        let zOrderBase: Int
        let renderedText: String?
    }

    private struct LifecycleState: Sendable {
        var isInvalidated: Bool = false
        var watchdogTasks: [String: Task<Void, Never>] = [:]
        /// The calls of the page that native code has not answered yet.
        var calls: [UInt64: RunningCall] = [:]
    }

    private struct RunningCall: Sendable {
        let work: Task<FyreCallResponse, Never>
        /// Whether the user has to do something in a dialog of the system.
        let opensDialog: Bool
    }

    public let id: FyreTabID
    public let engine: FyreEngine

    /// What the window of this tab looks like. Media queries and the `Accept` header of requests come from it.
    public private(set) var clientProfile: FyreClientProfile

    public let store: FyreNodeStore
    /// Where the elements were when the engine last asked. Scroll positions and the viewport are always up to date.
    let geometry: GeometrySnapshot
    let measurement = FyreMeasurement()
    let navigation: NavigationCoordinator

    #if os(visionOS)
    /// The states of the manipulation gestures of the page.
    let manipulations = FyreManipulations()

    #endif
    /// Currently active modal dialog requested by the engine, if any.
    var activeDialog: FyreDialogRequest? {
        didSet {
            guard let oldValue else { return }
            guestQuestions[oldValue.id]?.dialogs.hasShownOne = true
            if isFromScript(oldValue) { hasShownScriptDialog = true }
        }
    }

    /// The page has shown a dialog, so the next one offers to show no more of them.
    private var hasShownScriptDialog = false

    /// The user wants no more dialogs of this page, so the client answers them as cancelled.
    var blocksScriptDialogs = false {
        didSet {
            if blocksScriptDialogs { cancelWaitingScriptDialogs() }
        }
    }

    /// The dialogs of guests on the page, such as a website inside of it, by their number.
    @ObservationIgnored
    private var guestQuestions: [UInt64: FyreGuestQuestion] = [:]
    @ObservationIgnored
    private var lastGuestQuestion = FyreWrongValues.dialogID

    /// Where a dialog of a script can appear, in the order in which it opened. The last one shows ``activeDialog``.
    var dialogHosts: [FyreDialogHost] = []
    /// Whether ``activeDialog`` is away for a moment, so that SwiftUI opens it as a new one.
    private(set) var isDialogAway = false

    /// The message at a control of a form whose value is wrong.
    @ObservationIgnored
    private(set) lazy var wrongValues = FyreWrongValues(session: self)

    /// Holds back what the page opens while an alert opens.
    @ObservationIgnored
    private(set) lazy var alerts = FyreAlerts(session: self)

    /// Lets a page ask before the user leaves it.
    @ObservationIgnored
    private(set) lazy var leaving = FyreLeaving(session: self)

    /// Says when the spinners go of the elements that the user has pulled down.
    @ObservationIgnored
    let refreshes = FyreRefreshes()

    /// How each link that the user has tapped looks as before again. The engine says when the click is over, whatever comes of it.
    @ObservationIgnored
    var letGoOfLink: [FyreNodeID: @MainActor () -> Void] = [:]

    /// Whether a script can close the tab, as in a window that a script has opened.
    @ObservationIgnored
    var isScriptClosable = false

    /// Whether the tab is over, because a script has closed it, or because its only file is done. Then what is around it closes, too.
    private(set) var isOver = false

    #if os(iOS)
    /// The styles of the page that let the system ask before the window closes. Then the client does not.
    var dismissalDialogs: Set<UUID> = []
    #endif

    /// What the styles on the page can open: sheets, covers, popovers, inspectors, alerts and confirmation dialogs.
    @ObservationIgnored
    let contentsOfStyles = NSHashTable<FyreStyleContentState>.weakObjects()

    /// Observable count of dialogs currently queued behind ``activeDialog``.
    private(set) var pendingDialogCount: Int = 0

    /// Bounded ring of recent diagnostic messages (capped at 20 entries).
    var debugDiagnostics: [FyreDebugDiagnostic] = []

    /// Monotonically incremented whenever a new diagnostic is recorded, enabling
    /// dismissible overlays to resurface reliably even after the 20-entry ring wraps.
    private(set) var diagnosticsRevision: UInt64 = 0

    #if DEBUG
    /// Node currently highlighted by DevTools `Overlay.highlightNode` inspection, if any.
    private(set) var highlightedNodeID: FyreNodeID? {
        didSet { updateWhoAsks() }
    }

    /// Optional custom label displayed in the DevTools highlight callout pill.
    private(set) var highlightLabel: String?

    /// Incremented on geometry flushes ONLY while ``highlightedNodeID`` is active
    /// so the DevTools highlight overlay tracks layout updates with zero overhead when off.
    private(set) var geometryRevision: UInt64 = 0
    #endif

    /// Description of the most recent navigation failure, cleared on successful navigation.
    var lastNavigationError: String?

    /// URL of the most recent failed navigation, used by Retry actions and cleared on success.
    private(set) var lastFailedNavigationURL: URL?

    /// Live connection and loading lifecycle state for this tab session.
    public private(set) var connectionState: FyreConnectionState = .launch

    /// Structured metadata for the most recent navigation failure, cleared on successful navigation.
    public private(set) var lastNavigationFailure: FyreNavigationFailure?

    /// Canonical origin key (e.g. `https://example.com`) associated with this tab session,
    /// used to scope persisted VML §3.3 `<head>` lifecycle templates.
    private(set) var activeOrigin: String?

    /// Whether the current document root contains a committed renderable `<body>` (or bare VML view tree).
    public private(set) var hasRenderedBody: Bool = false

    /// Whether at least one `NavigationStack` destination view is currently mounted for this session.
    private(set) var hasMountedDestination: Bool = false

    /// Synchronously tracks the node ID most recently targeted by ``setFocus(_:)``
    /// (and synced with server `.setFocus` commits) so blur handlers firing during
    /// focus transfer can tell whether another field already claimed focus.
    private(set) var pendingFocusNodeID: FyreNodeID?

    #if os(macOS)
    /// The window that shows the page.
    @ObservationIgnored
    weak var window: NSWindow?

    /// Lays out the page and what it has opened above itself, without waiting for the system. Returns whether it is in a window.
    func layOut() -> Bool {
        var windows = [window].compactMap(\.self)
        while let next = windows.popLast() {
            next.layoutIfNeeded()
            windows += next.sheets + (next.childWindows ?? [])
        }
        return window != nil
    }
    #elseif os(iOS) || os(visionOS)
    /// The window that shows the page.
    @ObservationIgnored
    weak var window: UIWindow?
    #endif

    /// The files that servers have sent, until the user is done with them.
    var serverFiles: [FyreServerFile] = []

    /// Where the app shows the tab.
    var placeInApp = PlaceInApp.outside

    /// The element that the user has used last. The next page appears in the stack around it.
    @ObservationIgnored
    weak var lastUsedNode: FyreNode?

    /// The last text control that has said that it got the focus, unless it has said that it lost it.
    @ObservationIgnored
    private var lastTextControlID: FyreNodeID?

    /// The text control that the user is typing into. ``pendingFocusNodeID`` can also be an element that takes no text.
    var focusedTextControlID: FyreNodeID? {
        // A control that goes away does not say that it loses the focus. In a table, it can leave the screen and keep it.
        guard let node = lastTextControlID.flatMap(store.node(for:)), node.renderStates.contains(where: \.isShown) else {
            return nil
        }
        return node.id
    }

    /// The text control with an edit that has not ended yet. Maybe it does not have the focus: SwiftUI says that late, and something
    /// else than the keyboard can fill a control, too.
    @ObservationIgnored
    private var editedTextControlID: FyreNodeID?

    #if os(iOS) || os(macOS) || os(visionOS)
    /// What the page hears of the keyboard.
    @ObservationIgnored
    private(set) lazy var keyboard = PageKeyboard(session: self)
    #endif

    #if os(macOS)
    /// How often the user has typed or chosen something, or has scrolled. A moment after that, the window is saved.
    var edits = 0

    /// Whether the user can go to buttons with the keyboard, too. ``PageKeyboard`` finds that out.
    var buttonsTakeFocus = PageKeyboard.isNavigationOn
    #endif

    /// What the Return key has reached, until it is sent.
    @ObservationIgnored
    private var pendingSubmits: [(nodeID: FyreNodeID, name: String?)] = []

    /// Whether the same tap or key has already pressed a button.
    @ObservationIgnored
    private(set) var hasJustActivated = false

    /// Monotonically incremented on each local ``editControl(_:state:)`` call.
    private(set) var outboundEditRevision: UInt64 = 0

    /// Most recent programmatic scroll command (`scrollTo` / `scrollIntoView`).
    private(set) var latestScrollCommand: FyreScrollCommand?

    /// An address that a page wants to open outside of the app. The same one can come twice.
    struct OutsideAddress: Equatable {
        let id = UUID()
        let url: URL
    }

    /// ``FyreView`` opens it and takes it away.
    private(set) var outsideAddress: OutsideAddress?

    /// The dialog of the client itself. The engine counts its own from 1.
    private static let messageID = UInt64.max

    /// The address that the app or a link has opened last.
    @ObservationIgnored
    private var requestedURL: URL?

    /// Bounded FIFO queue of the scroll commands that no view has carried out yet. The view may still have to appear.
    private(set) var scrollCommands: [FyreScrollCommand] = []

    /// When the user comes back to a page, there can be one for each of 100 scroll views.
    private static let maxRetainedScrollCommands = 128

    /// Changes when the scroll containers have to look for their commands.
    private(set) var scrollCommandRevision: UInt64 = 0

    @ObservationIgnored
    private(set) var lastScrollCommandID: UInt64 = 0

    /// Refcounted mounted destination map tracked by `@Observable` so
    /// ``isDestinationMounted(_:)`` triggers SwiftUI updates when a destination mounts/unmounts.
    private var mountedDestinationCounts: [String: Int] = [:]

    @ObservationIgnored
    private let hostRef: any FyreEngineHost

    @ObservationIgnored
    private let lifecycleLock: Mutex<LifecycleState>

    @ObservationIgnored
    private let outboundContinuation: AsyncStream<@Sendable () async -> Void>.Continuation

    @ObservationIgnored
    private let outboundPumpTask: Task<Void, Never>

    @ObservationIgnored
    private var pendingDialogs: [FyreDialogRequest] = []

    /// The open dialog, and those that wait for it.
    var dialogs: [FyreDialogRequest] { [activeDialog].compactMap(\.self) + pendingDialogs }

    @ObservationIgnored
    private var dialogPromotionTask: Task<Void, Never>?

    /// The answers that the engine has not taken yet, by the identifier of their request.
    @ObservationIgnored
    private var dialogAnswers: [UInt64: Task<Void, Never>] = [:]

    @ObservationIgnored
    private var layoutUpdatePending: Bool = false

    @ObservationIgnored
    private var pendingGeometryUpdates: [FyreNodeID: PendingGeometryUpdate] = [:]

    /// The address of the page. The navigation event, which has it too, only comes after the page.
    private(set) var pageURL: URL?

    @ObservationIgnored
    private var geometryFlushPending: Bool = false

    /// Whether an observer of the page needs every change of the layout.
    @ObservationIgnored
    private var engineFollowsChanges = false {
        didSet { updateWhoAsks() }
    }

    /// The newest scroll command that may move the largest scroll view, because the views have been measured since.
    @ObservationIgnored
    private var lastMeasuredScrollCommandID: UInt64 = 0

    @ObservationIgnored
    private var viewportUpdatePending: Bool = false

    @ObservationIgnored
    private var latestPendingViewport: FyreViewportMetrics?

    @ObservationIgnored
    private var lastSentViewport: FyreViewportMetrics?

    @ObservationIgnored
    private var cssEnvUpdatePending: Bool = false

    @ObservationIgnored
    private var latestPendingCSSEnv: FyreCSSEnv?

    @ObservationIgnored
    private var lastSentCSSEnv: FyreCSSEnv?

    @ObservationIgnored
    private var hoveredElements = HoveredElements()

    /// Whether the page needs to know where the pointer is. Only then the elements report it.
    private(set) var isPointerWanted = false

    /// Whether a new page has come, and its navigation event is still missing. Until then, the page before stays on the
    /// screen: only the event says whether it stays below the new one, or whether the user comes back to it.
    @ObservationIgnored
    private var isNewPageWaiting = false

    /// What was on the screen when that new page has come.
    @ObservationIgnored
    private var lastPage: FyreLastPage?

    /// Grows each time a page comes in place of another one. Then nothing is animated.
    var changesInPlace = 0

    /// Ends the wait for the engine after a second. It is there as long as a covered page stays on the screen because of
    /// that wait.
    @ObservationIgnored
    private var endOfWait: Task<Void, Never>?

    /// Asks for a full copy of the page again. It is there as long as the tab waits for that copy.
    @ObservationIgnored
    private var copyRetry: Task<Void, Never>?

    /// Whether a page is on its way. The one on the screen stays until then, and the user can still use it.
    ///
    /// After a push, or with a sheet, the next screen is there already. In every other case, the client shows nothing, so your app can.
    public internal(set) var isLoading = false

    /// Whether the user has gone back from a screen whose page was still on its way, and the engine has not said yet that it has stopped.
    @ObservationIgnored
    var hasLeftNextScreen = false

    /// The entry with which a restored tab begins. Until the engine loads its page, everything is about the one that the tab has opened before.
    @ObservationIgnored
    var restoredKey: String?

    /// Lets time pass. A test has a clock of its own.
    @ObservationIgnored
    var sleep: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    /// The files and fonts of the page that the engine shows now.
    @ObservationIgnored
    private(set) var pageFiles = FyrePageFiles()

    /// The roots of all pages of the tab, until nobody needs their elements any more. SwiftUI lets go of a root before it takes away what is
    /// on the page.
    @ObservationIgnored
    private var knownRoots: [FyreNode] = []

    /// Whether a page that is gone is still on the screen, because it moves away.
    @ObservationIgnored
    private var isPageLeaving = false

    /// Watchdog delay before flagging a SwiftUI sheet or pop transition that never materialized. A page that zooms
    /// back takes almost a second.
    @ObservationIgnored
    var presentationWatchdogDelay: Duration = .seconds(5)

    /// Brief delay after dismissing an alert before promoting the next queued dialog
    /// so SwiftUI alert dismissal callbacks settle cleanly.
    @ObservationIgnored
    var dialogPromotionDelay: Duration = .milliseconds(50)

    @ObservationIgnored
    private var fyreViewMountCount: Int = 0

    /// Whether a `FyreView` has ever shown this tab.
    @ObservationIgnored
    private var hasBeenMounted = false

    @ObservationIgnored
    private var mountedModalCounts: [String: Int] = [:]

    /// Where the page starts in its window. Elements report where they are in the window, because a named coordinate
    /// space of SwiftUI does not reach into every container, for example not into a `List` on macOS.
    @ObservationIgnored
    var originInWindow = CGPoint.zero

    /// Whether this session belongs to an offline, loading or error screen instead of a tab.
    @ObservationIgnored
    private(set) var isLifecycleScreen: Bool = false

    /// Which addresses an image can have. An offline, loading or error screen loads nothing from the network.
    var imageContext: FyreNode.FyreURLContext { isLifecycleScreen ? .embeddedImage : .image }

    /// The tab that shows this offline, loading or error screen, if there is one yet.
    @ObservationIgnored
    private(set) weak var tabShowingScreen: FyreTabSession?

    var isMountedInFyreView: Bool {
        fyreViewMountCount > 0
    }

    init(
        id: FyreTabID,
        engine: FyreEngine,
        geometry: GeometrySnapshot = GeometrySnapshot(),
        clientProfile: FyreClientProfile? = nil
    ) {
        self.id = id
        self.engine = engine
        self.clientProfile = clientProfile ?? engine.defaultClientProfile ?? .currentSystemDefault()
        self.hostRef = engine.host
        self.geometry = geometry
        self.store = FyreNodeStore(geometry: geometry, secrets: engine.registry.secrets)
        self.navigation = NavigationCoordinator()
        self.lifecycleLock = Mutex(LifecycleState())

        let (stream, continuation) = AsyncStream<@Sendable () async -> Void>.makeStream()
        self.outboundContinuation = continuation
        self.outboundPumpTask = Task {
            for await operation in stream {
                if Task.isCancelled { break }
                await operation()
            }
        }

        self.store.isComposing = { [weak self] nodeID in
            guard let self, pendingFocusNodeID == nodeID else { return false }
            #if os(iOS) || os(macOS) || os(visionOS)
            if keyboard.hasUnsentWord(in: nodeID) { return true }
            #endif
            return KeyboardFocus.isComposing(in: self)
        }
        self.store.coveredRoot = { [navigation] in navigation.coveredRoot($0) }
        self.navigation.filesInFront = { [weak self] in self?.pageFiles }
        self.store.hasView = { [registry = engine.registry] in registry.hasView(for: $0) }
        self.measurement.onLeave = { [weak self] in self?.hide($0) }
        self.navigation.onMove = { [weak self] in self?.leaving.follow($0) }
        self.navigation.onForget = { [weak self] in self?.forgetEntry($0) }
    }

    /// Creates the session of an offline, loading or error screen.
    ///
    /// Its elements are numbered on their own, so the same numbers mean other elements in the tab. That is why this
    /// session has elements of its own and is closed from the start: nothing on the screen can reach the engine.
    convenience init(lifecycleScreenOf engine: FyreEngine, shownIn tab: FyreTabSession?) {
        self.init(id: 0, engine: engine)
        isLifecycleScreen = true
        tabShowingScreen = tab
        invalidate()
    }

    deinit {
        outboundContinuation.finish()
        let (wasInvalidated, tasks, calls) = lifecycleLock.withLock { state in
            let previous = (state.isInvalidated, Array(state.watchdogTasks.values), Array(state.calls.values))
            state.isInvalidated = true
            state.watchdogTasks.removeAll()
            state.calls.removeAll()
            return previous
        }
        for task in tasks {
            task.cancel()
        }
        for call in calls { call.work.cancel() }
        if !wasInvalidated {
            let pumpTask = outboundPumpTask
            let host = hostRef
            let tabID = id
            Task {
                await pumpTask.value
                await host.closeTab(tabID)
            }
        }
    }

    // MARK: - Lifecycle & Memory Pressure

    /// Cancels watchdogs, dismisses active/queued dialogs, and finishes the outbound FIFO pump.
    func invalidate() {
        let alreadyInvalidated = lifecycleLock.withLock { state -> Bool in
            if state.isInvalidated { return true }
            state.isInvalidated = true
            return false
        }
        guard !alreadyInvalidated else { return }

        cancelAllWatchdogs()
        for call in lifecycleLock.withLock({ $0.calls.values }) { call.work.cancel() }
        dialogPromotionTask?.cancel()
        dialogPromotionTask = nil
        endOfWait?.cancel()
        endOfWait = nil
        stopWaitingForCopy()
        wrongValues.end()
        leaving.tabIsGone()
        refreshes.endAll()
        for id in letGoOfLink.keys { receiveClickEnd(of: id) }
        layoutUpdatePending = false
        geometryFlushPending = false
        pendingGeometryUpdates.removeAll(keepingCapacity: false)
        measurement.finish()
        if lastNavigationFailure != nil {
            lastNavigationFailure = nil
        }
        isLoading = false
        viewportUpdatePending = false
        latestPendingViewport = nil
        lastSentViewport = nil
        cssEnvUpdatePending = false
        latestPendingCSSEnv = nil
        lastSentCSSEnv = nil
        hoveredElements = HoveredElements()
        engine.files.close(id)
        pageFiles.close()
        navigation.closeFiles()
        closeFiles()
        if pendingFocusNodeID != nil {
            pendingFocusNodeID = nil
        }
        if latestScrollCommand != nil {
            latestScrollCommand = nil
        }
        if !scrollCommands.isEmpty {
            scrollCommands.removeAll(keepingCapacity: false)
        }
        #if DEBUG
        if highlightedNodeID != nil {
            highlightedNodeID = nil
        }
        if highlightLabel != nil {
            highlightLabel = nil
        }
        #endif
        mountedModalCounts.removeAll()
        mountedDestinationCounts.removeAll()
        if hasMountedDestination {
            hasMountedDestination = false
        }

        let dialogs = dialogs
        if activeDialog != nil { activeDialog = nil }
        pendingDialogs.removeAll()
        syncPendingDialogCount()

        for request in dialogs {
            sendDialogAnswer(.dismissed, to: request.id)
        }

        outboundContinuation.finish()
        emptyClosedTab()
    }

    /// Lets go of all elements once the tab is closed and no `FyreView` shows it any more, whichever comes last.
    ///
    /// SwiftUI keeps the environment of a rich text editor for good, and this session is in there (#268). So what stays has to be
    /// small. No view hears of it: a window that closes still has its toolbar, and nothing in there may change any more.
    ///
    /// On a Mac, SwiftUI lays out this toolbar once more. If a page has just opened in there, SwiftUI crashes without its elements (#426).
    private func emptyClosedTab() {
        guard isInvalidated, !isMountedInFyreView else { return }
        guard hasBeenMounted else { return dropAllElements() }
        MainRunLoop.afterLayout { [self] in
            // A view can show the closed tab again.
            if !isMountedInFyreView { dropAllElements() }
        }
    }

    private func dropAllElements() {
        navigation.onOpenExternalURL = nil
        navigation.onWindowOpen = nil
        FyreObservationRegistrar.silently {
            navigation.dropElements()
            store.reset()
        }
        knownRoots.forEach { $0.unlinkSubtreeIteratively() }
        knownRoots = []
    }

    /// Lets go of the elements of all pages that nobody can come back to, once they have left the screen.
    ///
    /// SwiftUI keeps the environment of some controls. Each element is in the environment of what it contains, so one control would keep
    /// its whole page (#296).
    private func emptyGonePages() {
        let pages = [store.root].compactMap(\.self) + navigation.coveredRoots
        let gone = knownRoots.filter { root in !pages.contains { $0 === root } }
        let leaving = gone.filter { $0.nodesOfPage.values.contains(where: \.isOnScreen) }
        isPageLeaving = !leaving.isEmpty
        navigation.forgetLeavingPages { root in leaving.contains { $0 === root } }
        for root in gone where !leaving.contains(where: { $0 === root }) { root.unlinkSubtreeIteratively() }
        knownRoots = pages + leaving
    }

    /// An element has left the screen, perhaps as the last one of its page.
    func elementHasGone() {
        guard isPageLeaving else { return }
        isPageLeaving = false
        Task { emptyGonePages() }
    }

    /// Awaits all dialog answers and all enqueued outbound operations after ``invalidate()`` finishes the pump.
    func awaitOutboundPumpDrained() async {
        for answer in dialogAnswers.values {
            await answer.value
        }
        await outboundPumpTask.value
    }

    func handleMemoryPressure() {
        navigation.dropCoveredPages()
        emptyGonePages()
        store.shrinkIfNeeded()
    }

    var isInvalidated: Bool {
        lifecycleLock.withLock { $0.isInvalidated }
    }

    // MARK: - Engine-Inbound Handlers

    /// Associates this tab session with its initial navigation origin and preloads any
    /// persisted VML §3.3 `<head>` lifecycle templates for that origin.
    func setInitialOrigin(for url: URL?) {
        guard !isInvalidated else { return }
        requestedURL = url
        if let origin = FyreLifecycleTemplateStore.originKey(for: url) {
            if activeOrigin != origin {
                activeOrigin = origin
            }
            engine.lifecycleTemplates.preloadOrigin(origin)
        }
        if url != nil && !hasRenderedBody && connectionState != .connecting {
            connectionState = .connecting
        }
    }

    /// Applies an explicit host-reported connection/loading lifecycle state transition.
    func receiveConnectionState(_ state: FyreConnectionState) {
        guard !isInvalidated else { return }
        if connectionState != state {
            connectionState = state
        }
        if case let .error(failure) = state {
            lastNavigationFailure = failure
            lastNavigationError = failure.message
            lastFailedNavigationURL = failure.url
            if activeOrigin == nil, let origin = FyreLifecycleTemplateStore.originKey(for: failure.url) {
                activeOrigin = origin
                engine.lifecycleTemplates.preloadOrigin(origin)
            }
        }
    }

    func receiveCommit(_ commit: RenderCommit) {
        guard !isInvalidated else { return }

        let isNewCopy = commit.isFullCopy && FyreNodeStore.isNewer(commit.sequence, than: store.lastSequence)
        let isWaitingForCopy = copyRetry != nil
        // Until the copy arrives, nothing else fits the page.
        guard isNewCopy || !isWaitingForCopy else { return }
        // A copy of the same page has the same root, whether the tab has asked for it or not.
        let isNewPage = isNewCopy && commit.rootID != store.root?.id

        if isNewPage, !isNewPageWaiting {
            returnToPage()
            lastPage = notePage()
        }
        let previousRoot = store.root

        let shrunkElements: [FyreNode] = commit.ops.compactMap { op in
            guard case let .removeNode(nodeID) = op else { return nil }
            return store.node(for: nodeID)?.enclosingElementWithoutView
        }
        let refreshed = refreshes.elements(changedBy: commit, in: store)
        let result = FyreDiagnostics.whileReading(self) {
            store.apply(commit) { changes in
                animated(as: commit) {
                    changes()
                    // The page that the user has come back to shows what has changed in the same animation.
                    if !isNewPage, !isNewPageWaiting { returnToPage() }
                }
            }
        }
        switch result {
        case .applied:
            if !isNewPage, !isNewPageWaiting { tellEngineOfTabs() }
            wrongValues.pageChanged()
            closeGuestDialogs { [store] question in question.node.map { store.node(for: $0.id) !== $0 } ?? false }
            refreshes.noteChange(in: refreshed)
            for node in shrunkElements where store.node(for: node.id) === node {
                measureElementWithoutView(node, zOrderBase: node.lastReportedZOrderBase)
            }
            if isNewCopy {
                receiveHoverRequest(false)
                stopWaitingForCopy()
                if latestScrollCommand != nil {
                    latestScrollCommand = nil
                }
                if !scrollCommands.isEmpty {
                    scrollCommands.removeAll(keepingCapacity: true)
                }
                #if DEBUG
                if highlightedNodeID != nil {
                    highlightedNodeID = nil
                    highlightLabel = nil
                }
                #endif
            }
            if isNewPage {
                closeDialogsOfCalls()
                closeGuestDialogs { _ in true }
                hasShownScriptDialog = false
                blocksScriptDialogs = false
                let previousFiles = pageFiles
                // The events with its fonts come before the one that says whether the user has come back.
                pageFiles = store.root.flatMap { navigation.coveredPage(withDocument: $0.id) }?.files
                    ?? FyrePageFiles(fonts: FyrePageFonts(engine.fontRegistry, in: self))
                // After a restart, there can be pages in its stacks before it has come.
                if previousRoot == nil { takeStacks() }
                if let previousRoot, navigation.rootEntry != nil, !isNewPageWaiting {
                    navigation.cover(previousRoot, url: pageURL, files: previousFiles)
                    isNewPageWaiting = true
                    waitForEngine { $0.showNewPage() }
                }
                emptyGonePages()
            }
            pageFiles.fonts?.dropFontsOfMissingElements()

            // The page has moved the focus, or has removed the element that had it.
            if pendingFocusNodeID != store.focusedNodeID {
                pendingFocusNodeID = store.focusedNodeID
            }

            // Dispatch any programmatic scroll commands after structural mutations complete.
            for op in commit.ops {
                switch op {
                case let .scrollTo(nodeID, x, y, animated):
                    scrollTo(containerNodeID: nodeID, x: x, y: y, animated: animated)
                case let .scrollIntoView(nodeID, anchor, animated):
                    scrollIntoView(nodeID: nodeID, anchor: anchor, animated: animated)
                default:
                    break
                }
            }
            if isNewCopy {
                // They have all come with the copy.
                for index in scrollCommands.indices { scrollCommands[index].isForNewViews = true }
            }
            for case .resetDocument(let document) in commit.ops {
                if pageURL != document.url { pageURL = document.url }
                if engine.isOwnSite(document.url.absoluteString) { engine.lifecycleTemplates.keepTemplates(of: document) }
            }

            let previouslyHadRenderedBody = hasRenderedBody
            let bodyRendered = Self.containsRenderableBody(in: store.root)
            if hasRenderedBody != bodyRendered {
                hasRenderedBody = bodyRendered
            }

            if bodyRendered {
                // Clear stale launch/connecting state (or recover on a fresh/first body commit)
                // even when NWPathMonitor reports offline — e.g. a PWA Service Worker cache hit.
                if isNewCopy
                    || !previouslyHadRenderedBody
                    || connectionState == .launch
                    || connectionState == .connecting
                {
                    if connectionState != .connected {
                        connectionState = .connected
                    }
                }
            }

        case .ignoredDuplicate:
            // Idempotent no-op: do not mutate state, emit diagnostics, or request resync.
            break

        case .sequenceGap(let expected, let received):
            repairLostCommit(
                "RenderCommit sequence gap: expected \(expected), received \(received). Asking for a full copy of the page.",
                hint: "Check that host commits are delivered strictly in order without dropping frames."
            )

        case .invalidBatch(let reason):
            repairLostCommit(
                "RenderCommit sequence \(commit.sequence) rejected as a whole: \(reason). Asking for a full copy of the page.",
                hint: "The engine and the client have different pages. The full copy brings them together again."
            )
        }
    }

    func receiveUnreadableCommit() {
        guard !isInvalidated else { return }
        repairLostCommit(
            "A RenderCommit cannot be read. Asking for a full copy of the page.",
            hint: "Check that the engine and the client speak the same version of the wire format."
        )
    }

    /// Reports that a commit is missing or cannot be applied, and asks for a full copy of the page.
    private func repairLostCommit(_ message: String, hint: String) {
        FyreDiagnostics.emit(
            code: .bridge001,
            message: message,
            hint: hint,
            session: self
        )
        // If the copy itself is broken, an engine that is asked at once would send the same one again and again.
        if copyRetry == nil {
            requestCopy()
        }
    }

    /// Asks the engine for a full copy of the page, every five seconds until one arrives.
    private func requestCopy() {
        let host = engine.host
        let tabID = id
        enqueueOutbound {
            await host.requestResync(tabID: tabID)
        }
        copyRetry = Task { [weak self, sleep] in
            await sleep(.seconds(5))
            guard !Task.isCancelled else { return }
            self?.requestCopy()
        }
    }

    private func stopWaitingForCopy() {
        copyRetry?.cancel()
        copyRetry = nil
    }

    /// Iteratively determines whether `root` contains a committed renderable `<body>`
    /// (including an explicit empty `<body></body>`) or a bare VML view/text tree.
    static func containsRenderableBody(in root: FyreNode?) -> Bool {
        guard let root else { return false }
        var stack: [FyreNode] = [root]
        while let node = stack.popLast() {
            switch node.kind {
            case .document, .documentFragment:
                for child in node.children.reversed() {
                    stack.append(child)
                }
            case .element:
                switch node.tagName {
                case "vml":
                    for child in node.children.reversed() {
                        stack.append(child)
                    }
                case "body":
                    return true
                default:
                    if node.isRenderableInContainer { return true }
                }
            case .text:
                if !node.textValue.allSatisfy(\.isVMLWhitespace) {
                    return true
                }
            case .comment, .documentType, .template:
                continue
            }
        }
        return false
    }

    func receiveNavigation(_ event: FyreNavigationEvent) {
        guard !isInvalidated else { return }
        defer { emptyGonePages() }
        var event = event
        if event.kind == .sameDocumentReplace, event.presentationHint != nil {
            // Only now, a script says how the entry in front opens. Until here, it has been in place.
            let before = navigation.takeBackEntry(event.entryKey)
            if let before { pageURL = before.url }
            event = before == nil ? event.inPlace : event.asNewEntry
        }
        // A new page takes over the screen that the user already sees for it.
        var nextScreen: FyreNextScreen?
        if event.kind == .committed {
            if let next = navigation.nextScreen, next.hint == event.presentationHint, hasViews(of: next.entry.id) { nextScreen = next }
            navigation.nextScreen = nil
            isLoading = false
        }
        defer {
            if event.kind == .committed, hasLeftNextScreen {
                hasLeftNextScreen = false
                if [.push, .sheet, .fullScreenCover].contains(event.presentationHint) { navigation.goBackFromNewPage() }
            }
        }

        if let origin = FyreLifecycleTemplateStore.originKey(for: event.url) {
            if activeOrigin != origin {
                activeOrigin = origin
            }
            engine.lifecycleTemplates.preloadOrigin(origin)
        }

        if lastNavigationFailure != nil {
            lastNavigationFailure = nil
        }
        if lastNavigationError != nil {
            lastNavigationError = nil
        }
        if lastFailedNavigationURL != nil {
            lastFailedNavigationURL = nil
        }
        if hasRenderedBody && connectionState != .connected {
            connectionState = .connected
        }

        // A script that hears of the way back often changes the address first, and the page later.
        if !isNewPageWaiting, event.kind != .sameDocumentReplace { returnToPage() }
        let previousPathEntries = navigation.path
        let previousPages = navigation.places.map { ($0, shownPage(at: $0)) }
        let previousPage = previousPages.first?.1 ?? page(for: nil)
        let previousKey = navigation.activeCommittedEntryKey
        if let source = event.sourceNodeID.flatMap({ previousPage.root?.nodesOfPage[$0] }) {
            // The router of a page can take its time, and the user can have used something else since.
            lastUsedNode = source
            // As in SwiftUI, a link in a sidebar shows its page in the next column. A screen with room for only one goes there.
            if [nil, .push].contains(event.presentationHint), let splitView = source.splitViewOfLink, engine.registry.elementDescriptor(for: source.tagName)?.linkOpens == .push,
               store.root?.element(at: splitView.node) != nil
            {
                splitView.node.shownColumn = splitView.nextColumn
                event = event.inPlace
            }
        }
        var sharedStack: (previous: FyreNode, new: FyreNode)?
        let arrival = navigation.handleNavigationEvent(event, nextScreen: nextScreen, sharedStack: {
            sharedStack = stackInUse(on: previousPage, openedIn: nextScreen?.stackID)
            return sharedStack.map { previousPage.description(of: $0.previous, in: previousPage.innerStacks(isOnSheet: isOnSheet)) }
        }, losesStack: { stackOfNewPage(sameAs: $0.stack) == nil }, leavePage: {
            // It is still the same document, so both pages have the same files.
            isNewPageWaiting ? nil : store.leaveNodes().map { ($0, pageURL, pageFiles) }
        })
        if event.kind != .sameDocumentReplace {
            leaving.engineHasMoved()
            // If it is in place, a script can still say that it opens in the stack that the user is in.
            if event.kind != .sameDocumentPush || arrival != .inPlace { lastUsedNode = nil }
        }
        if arrival != .inSharedStack { sharedStack = nil }
        if nextScreen != nil { changesInPlace += 1 }
        // What the same place on the screen has shown until now.
        let pageThere = previousPages.first { $0.0 == navigation.topPlace }?.1
        let pageBefore = switch arrival {
        case .whereItWas: pageThere
        case .inPlace, .inSharedStack: pageThere ?? previousPage
        case .inFront: nil as FyreShownPage?
        }
        if isNewPageWaiting, arrival == .inPlace || nextScreen != nil { tellVoiceOverOfPage(event.title) }
        let isReloaded = isNewPageWaiting && !event.isRestored && previousKey == navigation.activeCommittedEntryKey
        let hasViews = navigation.activeCommittedEntryKey.flatMap(navigation.coveredPage)?.root != nil
        if isNewPageWaiting, let pageBefore, arrival == .inPlace || arrival == .whereItWas && !hasViews {
            isNewPageWaiting = false
            showInPlace(of: pageBefore, last: arrival == .inPlace ? lastPage : nil)
        } else if isNewPageWaiting {
            isNewPageWaiting = false
            returnToPage(isWhereItWas: arrival == .whereItWas, pageBefore: pageBefore, sharedStack: sharedStack?.previous)
            if let sharedStack, sharedStack.new.viewID != sharedStack.previous.viewID {
                // It has the same `id`, but other elements around it.
                sharedStack.new.takeView(of: sharedStack.previous)
            }
        } else if hasViews {
            if let pageBefore { shownPage(at: navigation.topPlace).takeSelectedTabs(from: pageBefore) }
            waitForEngine {
                $0.returnToPage()
                $0.tellEngineOfTabs()
            }
        } else if arrival == .inFront, event.kind != .committed {
            // The page is a copy of the one before, and that one still has its stacks and what it has opened.
            store.root?.takeNewViews()
        } else if let sharedStack, let previous = previousPage.root {
            // The page is a copy of the one before, with the same views.
            keepOpenedViews(of: previous, exceptIn: sharedStack.new)
            navigation.dropEmptyInnerStacks()
        }
        if !navigation.leavingStacks.stacks.isEmpty {
            navigation.emptyLeavingStacks(Set(shownPage(at: navigation.rootEntry).innerStacks().map(\.viewID)))
        }
        // A new page can come late, when the user is already in another tab.
        if arrival != .inSharedStack { showTabOfPage() }
        if isReloaded, let main = lastPage?.mainScrollView { scrollReloadedPageToStart(main) }
        tellEngineOfTabs()
        lastPage = nil
        if pageURL != event.url { pageURL = event.url }
        scheduleNavigationWatchdogs(previousPathEntries: previousPathEntries)
        if event.kind == .committed { navigation.openRestoredModal() }
    }

    /// The tab gets another history, so nobody sees its page any more. The next one has this address.
    func forgetPage(for url: URL) {
        store.reset()
        pageFiles.close()
        hasRenderedBody = false
        (isNewPageWaiting, lastPage, lastUsedNode) = (false, nil, nil)
        pageURL = url
        setInitialOrigin(for: url)
    }

    // MARK: - Going Back to a Page

    private var isOnSheet: Bool { !navigation.modals.isEmpty }

    /// The stack in which the page of a push opens, if that has the same one: the one with the link, or else the one that the user is in.
    func stackForPush(from link: FyreNode?) -> FyreNode? {
        guard isOnSheet || placeInApp == .outside else { return nil }
        let page = shownPage(at: navigation.topPlace)
        return page.stackInUse(lastUsed: link ?? lastUsedNode, in: page.innerStacks(isOnSheet: isOnSheet))
    }

    /// The stack that the user is in on `page`, and the one at the same place on the page that the engine has now. Then the
    /// new page appears in that stack. `nil` if there is none. If the next screen is there already, it is `openedIn` this one.
    private func stackInUse(on page: FyreShownPage, openedIn stackID: FyreNodeID?) -> (previous: FyreNode, new: FyreNode)? {
        guard isOnSheet || placeInApp == .outside else { return nil }
        let stacks = page.innerStacks(isOnSheet: isOnSheet)
        guard let previous = stacks.first(where: { $0.viewID == stackID }) ?? page.stackInUse(lastUsed: lastUsedNode, in: stacks),
              let new = stackOfNewPage(sameAs: page.description(of: previous, in: stacks)) else { return nil }
        return (previous, new)
    }

    private func stackOfNewPage(sameAs stack: FyreStackOnPage) -> FyreNode? {
        let page = page(for: nil)
        return page.stack(sameAs: stack, in: page.innerStacks(isOnSheet: isOnSheet))
    }

    /// After a page without them, the user comes back to one with stacks in which there still are other pages. For SwiftUI, they have to be
    /// the same stacks.
    private func takeStacks() {
        let page = page(for: nil)
        for stack in navigation.innerStacks where stack.placeID == navigation.topPlace?.id && !stack.path.isEmpty {
            if page.innerStack(stack.id) == nil { stackOfNewPage(sameAs: stack.stack)?.viewID = stack.id }
        }
    }

    /// Another page comes in place of the one before, on the same native page. `last` says what the user did there, if it was on the screen.
    private func showInPlace(of pageBefore: FyreShownPage, last: FyreLastPage?) {
        endOfWait?.cancel()
        endOfWait = nil
        let covered = uncover()
        changesInPlace += 1
        guard let previous = pageBefore.root else {
            takeChoices(of: covered, after: pageBefore)
            return takeStacks()
        }
        #if !os(tvOS) && !os(watchOS)
        if last?.isTyping == true {
            KeyboardFocus.endWord(in: self)
            Task { [weak self] in self.map(KeyboardFocus.forgetEdits) }
        }
        #endif
        let main = takeViewsInPlace(from: previous, last: last)
        takeChoices(of: covered, after: pageBefore)
        takeStacks()
        takeOpenedViewsInPlace(from: previous)
        navigation.dropEmptyInnerStacks()
        guard let main else { return }
        // If the user has come back, the engine says where the page was.
        for index in scrollCommands.indices where scrollContainers(for: scrollCommands[index]).contains(where: { $0 === main }) {
            scrollCommands[index].isForNewViews = false
        }
    }

    /// The engine says where a page was that it has loaded again. If it says nothing, because a script wants to do that itself, the page
    /// begins at its start. `main` is the scroll view of the copy before.
    private func scrollReloadedPageToStart(_ main: FyreNode) {
        guard let main = store.root?.nodesOfPage.values.first(where: { $0.viewID == main.viewID }),
              !scrollCommands.contains(where: { scrollContainers(for: $0).contains { $0 === main } }) else { return }
        scrollTo(containerNodeID: main.id, x: 0, y: 0)
    }

    /// SwiftUI tells VoiceOver of a page that slides in, but not of one that comes in place.
    private func tellVoiceOverOfPage(_ title: String?) {
        Task { [weak self, sleep] in
            // First, the page has to be on the screen.
            await sleep(.milliseconds(100))
            guard let self, !isInvalidated else { return }
            let hasFocus = pendingFocusNodeID != nil || store.focusRequest?.voiceOverNodeID != nil
            FyreAccessibilityAnnouncementDispatcher.pageChanged(to: title, hasFocus: hasFocus)
        }
    }

    /// Lets the page that the user has come back to show what the engine has now. It keeps its views.
    ///
    /// `pageBefore` is what the same place on the screen has shown until now. What is around the stacks goes on with those
    /// views. In `sharedStack`, another page has appeared.
    private func returnToPage(isWhereItWas: Bool = true, pageBefore: FyreShownPage? = nil, sharedStack: FyreNode? = nil) {
        endOfWait?.cancel()
        endOfWait = nil
        let covered = uncover()
        defer { if covered != nil { emptyGonePages() } }
        // Its views can be the ones of the tabs in which it was. They are still there, with another page.
        if !isWhereItWas { store.root?.forgetViews() }
        let page = isWhereItWas ? covered : nil
        guard let root = store.root, let previous = pageBefore?.root ?? page?.root else {
            takeChoices(of: covered, after: pageBefore)
            return takeStacks()
        }
        root.takeViews(from: previous) { stack in
            guard let inner = navigation.innerStack(stack.viewID) else { return stack === sharedStack ? nil : stack }
            let shown = inner.path.last ?? inner.first
            guard shown.entryKey == navigation.activeCommittedEntryKey else {
                // Behind another page, nobody sees what this one has in the stack.
                return inner.path.isEmpty ? self.page(for: shown).innerStack(stack.viewID) : nil
            }
            return page?.containers.first { $0.viewID == stack.viewID }
        }
        takeChoices(of: covered, after: pageBefore)
        takeStacks()
        keepOpenedViews(of: previous)
        if let root = page?.root, root !== previous { keepOpenedViews(of: root) }
        navigation.dropEmptyInnerStacks()
    }

    /// The user finds the tabs and columns of a page as they have left them. If the page before has the same ones, the user stays there,
    /// unless the stacks inside are back.
    private func takeChoices(of covered: FyreCoveredPage?, after pageBefore: FyreShownPage?) {
        let places = navigation.hasBroughtBackStacks ? [] : pageBefore?.containers.map(\.place) ?? []
        for (place, last) in covered?.choices ?? [] where !places.contains(place) {
            store.navigationContainers.first { $0.place == place }?.takeChoice(of: last)
        }
    }

    /// Takes the page away that the engine shows again, which gets its files back.
    private func uncover() -> FyreCoveredPage? {
        guard let covered = navigation.uncover(store.root) else { return nil }
        // A page that the engine has built again begins once more, and the engine has named all its fonts again.
        covered.files.start = pageFiles.start
        covered.files.fonts = pageFiles.fonts
        pageFiles = covered.files
        return covered
    }

    // MARK: - Stacks Inside of a Page

    /// The user has chosen another tab. If another page has left the one in the stack of that tab, the user comes back to
    /// it.
    func userHasChosen(tab: String, of tabView: FyreNode) {
        tabView.shownTab = tab
        let page = page(for: navigation.topEntry)
        // SwiftUI can still show the element of the page before.
        guard !page.isFrozen, let tabView = page.containers.first(where: { $0.viewID == tabView.viewID }) else { return }
        tabView.shownTab = tab
        lastUsedNode = nil
        if let stack = page.stackInUse(lastUsed: nil, in: page.innerStacks(isOnSheet: isOnSheet)) { navigation.use(innerStack: stack.viewID) }
    }

    /// A script or the app can go to a page in the stack of a tab that the user has left. If the chosen tab shows another page in its
    /// stack, nobody would see this one, so its tab comes.
    private func showTabOfPage() {
        let page = page(for: navigation.topEntry)
        let stacks = page.innerStacks(isOnSheet: isOnSheet)
        func lastPage(in stack: FyreNode) -> NavigationCoordinator.StackEntry? { navigation.innerStack(stack.viewID)?.path.last }
        guard let shown = stacks.first(where: \.isInSelectedTab), lastPage(in: shown) != nil,
              let stack = stacks.first(where: { lastPage(in: $0) == navigation.topEntry }) else { return }
        stack.selectTabs()
    }

    /// When another page comes, only the client knows in which tab the user stays, or that it has gone to another one. So the engine hears of
    /// that, and a script finds the right tab. The page hears no event, because the user has done nothing on it (client-spec 9.1).
    private func tellEngineOfTabs() {
        for tabView in store.navigationContainers {
            guard let stateOfPage = tabView.stateOfEngine else { continue }
            if TabView.lacksShownTab(tabView) {
                // Then the one that the page has selected counts.
                (tabView.shownTab, tabView.controlState, tabView.stateOfEngine) = (nil, stateOfPage, nil)
            } else {
                send(tabView.controlState, of: tabView, isFinal: true, isFromUser: false)
            }
        }
    }

    /// Shows a new page without its navigation event.
    private func showNewPage() {
        endOfWait?.cancel()
        endOfWait = nil
        guard isNewPageWaiting else { return }
        isNewPageWaiting = false
        _ = navigation.uncover(store.root)
        emptyGonePages()
    }

    /// Runs `action` if the engine sends nothing for a second that ends the wait earlier.
    private func waitForEngine(_ action: @escaping @MainActor (FyreTabSession) -> Void) {
        endOfWait?.cancel()
        endOfWait = Task { [weak self, sleep] in
            await sleep(.seconds(1))
            guard !Task.isCancelled, let self else { return }
            action(self)
        }
    }

    func receiveDialog(_ request: FyreDialogRequest) {
        guard !isInvalidated else {
            let host = engine.host
            Task {
                await host.respondToDialog(requestID: request.id, response: request.answerWithoutUser)
            }
            return
        }
        if blocksScriptDialogs, isFromScript(request) { return sendDialogAnswer(.dismissed, to: request.id) }
        leaving.questionHasCome(request)

        if activeDialog == nil && pendingDialogs.isEmpty {
            activeDialog = request
        } else {
            // What a guest on the page asks comes last.
            let place = isFromGuest(request) ? nil : pendingDialogs.firstIndex { guestQuestions[$0.id] != nil }
            pendingDialogs.insert(request, at: place ?? pendingDialogs.endIndex)
            syncPendingDialogCount()
            if activeDialog == nil {
                promoteNextPendingDialogIfNeeded()
            }
        }
    }

    /// Whether `request` is an `alert`, `confirm` or `prompt` of the page, and not of the client.
    private func isFromScript(_ request: FyreDialogRequest) -> Bool {
        switch request.kind {
        case .alert, .confirm, .prompt:
            request.id != Self.messageID && request.id != FyreWrongValues.dialogID && guestQuestions[request.id] == nil
        case .leavePage, .sendAgain: false
        }
    }

    /// Whether `request` offers to block all further dialogs of the page, as browsers do from the second one on.
    func offersToBlockDialogs(with request: FyreDialogRequest) -> Bool {
        guestQuestions[request.id]?.dialogs.hasShownOne ?? (hasShownScriptDialog && isFromScript(request))
    }

    /// The user wants no more dialogs from whoever has sent this one.
    func blockDialogs(like request: FyreDialogRequest) {
        if let question = guestQuestions[request.id] { question.dialogs.isBlocked = true } else { blocksScriptDialogs = true }
    }

    /// Whether a guest on the page has sent `request`. The user always has to know which one.
    func isFromGuest(_ request: FyreDialogRequest) -> Bool { guestQuestions[request.id] != nil }

    /// A guest on the page asks something, and `question` gets the answer.
    func receiveGuestDialog(_ kind: FyreDialogKind, from origin: String, _ question: FyreGuestQuestion) {
        guard !isInvalidated else { return question.answer(.dismissed) }
        lastGuestQuestion -= 1
        let request = FyreDialogRequest(id: lastGuestQuestion, tabID: id, origin: origin, kind: kind)
        guestQuestions[request.id] = question
        receiveDialog(request)
    }

    /// Nobody can answer these any more, so they go away as if the user had cancelled them.
    func closeGuestDialogs(where isMeant: (FyreGuestQuestion) -> Bool) {
        for id in guestQuestions.filter({ isMeant($0.value) }).keys {
            receiveCancellation(of: FyreCancelledRequest(tabID: self.id, kind: .dialog, id: id))
        }
    }

    /// The one that is open keeps waiting for the user.
    private func cancelWaitingScriptDialogs() {
        for request in pendingDialogs where isFromScript(request) { sendDialogAnswer(.dismissed, to: request.id) }
        pendingDialogs.removeAll(where: isFromScript)
        syncPendingDialogCount()
    }

    /// Runs the native code that a page has called, and gives the page its answer. Nothing waits for it.
    func receiveCall(_ call: FyreCall) {
        guard !isInvalidated else { return }
        let engine = self.engine
        // Cancelling it closes a file picker or a share sheet that is still open.
        let work = Task { await engine.response(to: call) }
        lifecycleLock.withLock { $0.calls[call.id] = RunningCall(work: work, opensDialog: call.opensDialog) }
        Task { [weak self] in
            let response = await work.value
            // A page that is gone gets no answer.
            guard let self, lifecycleLock.withLock({ $0.calls.removeValue(forKey: call.id) }) != nil else { return }
            enqueueOutbound {
                await engine.host.respondToCall(id: call.id, response: response)
            }
        }
    }

    /// Another page is there, so nobody knows any more what a dialog of the system is about. For the page before, the user has
    /// cancelled it. Its other calls go on, because it can come back.
    private func closeDialogsOfCalls() {
        for call in lifecycleLock.withLock({ $0.calls.values }) where call.opensDialog { call.work.cancel() }
    }

    /// Nobody waits for the answer to a dialog or a call any more, so it goes away without one.
    func receiveCancellation(of request: FyreCancelledRequest) {
        switch request.kind {
        case .dialog:
            pendingDialogs.removeAll { $0.id == request.id }
            syncPendingDialogCount()
            if activeDialog?.id == request.id {
                activeDialog = nil
                promoteNextPendingDialogIfNeeded()
            }
            guestQuestions.removeValue(forKey: request.id)?.answer(.dismissed)
        case .call:
            lifecycleLock.withLock { $0.calls.removeValue(forKey: request.id) }?.work.cancel()
        }
    }

    /// A form with `method="dialog"` closes the innermost sheet or dialog around it (client-spec 4.5).
    func receiveDismissal(_ dismissal: FyreDismissal) {
        guard var node = store.node(for: dismissal.nodeID) else { return }
        while let parent = node.parent {
            if let content = contentsOfStyles.allObjects.first(where: { $0.shows(node) }) {
                return content.close(returning: dismissal.returnValue)
            }
            node = parent
        }
        // If a navigation has opened the page as a cover or a sheet, this goes back in the history.
        _ = navigation.modals.popLast()
    }

    /// The engine has found controls of a form with wrong values, or says that there are none any more.
    func receiveInvalidControls(_ invalid: FyreInvalidControls) {
        guard !isInvalidated else { return }
        wrongValues.show(invalid.controls)
    }

    /// A script or a redirect wants to leave the tab, for another website or a new window.
    func receiveOpenURL(_ request: FyreOpenURLRequest) {
        guard !isInvalidated else { return }
        let address = request.url.absoluteString
        guard request.hasUserActivation else {
            reportOtherSite(request.url)
            FyreDiagnostics.emit(
                code: .nav004,
                message: "Did not open '\(address)', because the user has not tapped.",
                hint: "If this site belongs to the app, add it to FyreEngine.additionalSites.",
                address: request.url,
                session: self
            )
            return
        }
        guard request.target == .newWindow, engine.isOwnSite(address) else {
            openOutside(request.url)
            return
        }
        // An app with a single window shows the page in it.
        guard let openWindow = navigation.onWindowOpen else { return navigate(to: request.url) }
        let features = request.windowFeatures.isEmpty ? nil : request.windowFeatures
        openWindow(FyreWindowOpenRequest(url: request.url, targetName: request.windowName, features: features, openedBy: pageURL))
    }

    /// Opens an address of another website in the browser, or one like `mailto:` in the app that it belongs to.
    private func openOutside(_ url: URL) {
        guard !isInvalidated else { return }
        reportOtherSite(url)
        guard let allowed = FyreNode.sanitizedURL(from: url.absoluteString, context: .link) else {
            FyreDiagnostics.emit(
                code: .attr001,
                message: "Did not open '\(url.absoluteString)'.",
                hint: FyreNode.FyreURLContext.link.rule,
                address: url,
                session: self
            )
            return
        }
        outsideAddress = OutsideAddress(url: allowed)
    }

    private func reportOtherSite(_ url: URL) {
        let message = String(.ofClient("This page leads to another website: \(url.host() ?? url.absoluteString)"), in: appLocale)
        reportMissingPage(message, at: url)
    }

    /// Without a page, the tab shows an error screen instead of nothing.
    func reportMissingPage(_ message: String, at url: URL) {
        guard !hasRenderedBody else { return }
        receiveConnectionState(.error(FyreNavigationFailure(url: requestedURL ?? url, message: message)))
    }

    /// Returns the address that has to open outside of the app, but only once.
    func takeOutsideAddress() -> URL? {
        defer { outsideAddress = nil }
        return outsideAddress?.url
    }

    /// Shows the user an address that the system cannot open.
    func showAddress(_ url: URL) {
        showMessage(String(.ofClient("You can open this address on another device:\n\(url.absoluteString)"), in: appLocale))
    }

    /// Tells the user something in the name of the client, one message at a time.
    func showMessage(_ message: String) {
        guard activeDialog?.id != Self.messageID, !pendingDialogs.contains(where: { $0.id == Self.messageID }) else { return }
        receiveDialog(FyreDialogRequest(id: Self.messageID, tabID: id, kind: .alert(message: message)))
    }

    /// The engine wants to know where the elements are, or no longer does.
    func receiveMeasurementRequest(_ mode: FyreMeasurementMode) {
        switch mode {
        case .stop: engineFollowsChanges = false
        case .untilStopped: engineFollowsChanges = true
        case .once: break
        }
        guard mode != .stop else { return }
        Task {
            await measure()
            notifyLayoutUpdated()
        }
    }

    /// The page needs to know where the pointer is, or no longer does. A new page starts without this.
    func receiveHoverRequest(_ isWanted: Bool) {
        if isPointerWanted != isWanted { isPointerWanted = isWanted }
        // The engine has forgotten where the pointer was, too.
        if !isWanted { hoveredElements = HoveredElements() }
    }

    func pointer(_ place: PagePointer, isOver elements: Set<FyreNodeID>, hasMoved: Bool) {
        hoveredElements.set(elements, in: place, hasMoved: hasMoved).forEach(dispatchInput)
    }

    /// Returns once ``geometry`` and the nodes know where every element on the screen is now.
    func measure() async {
        guard !isInvalidated else { return }
        await measurement.measure()
        flushPendingGeometryUpdates()
    }

    private func updateWhoAsks() {
        #if DEBUG
        measurement.isContinuous = engineFollowsChanges || highlightedNodeID != nil
        #else
        measurement.isContinuous = engineFollowsChanges
        #endif
    }

    func receiveNavigationFailure(_ failure: FyreNavigationFailure) {
        guard !isInvalidated else { return }

        showNewPage()
        navigation.undoSteps()
        leaving.engineHasMoved()

        lastNavigationFailure = failure
        lastFailedNavigationURL = failure.url
        lastNavigationError = failure.message

        if activeOrigin == nil, let origin = FyreLifecycleTemplateStore.originKey(for: failure.url) {
            activeOrigin = origin
            engine.lifecycleTemplates.preloadOrigin(origin)
        }

        if isLoading { navigation.nextScreen?.failure = failure }

        let nextState: FyreConnectionState = failure.isOffline
            ? .disconnected(reason: failure.message)
            : .error(failure)
        if connectionState != nextState {
            connectionState = nextState
        }

        FyreDiagnostics.emit(
            code: .nav003,
            severity: .error,
            message: "Navigation failed for '\(failure.url.absoluteString)': \(failure.message)",
            hint: "Verify the route is registered/reachable and returns well-formed VML markup.",
            address: failure.url,
            session: self
        )
    }

    func receiveNavigationFailure(url: URL, errorDescription: String) {
        receiveNavigationFailure(
            FyreNavigationFailure(
                url: url,
                message: errorDescription,
                statusCode: nil,
                isOffline: false
            )
        )
    }

    // MARK: - Fonts

    /// The engine has found a font, in a stylesheet or in a `<FontFace>` anywhere on the page.
    func receiveFontFace(_ font: FyreFontFacePayload) {
        guard !isInvalidated else { return }
        pageFiles.fonts?.receive(font, for: pageURL)
    }

    // MARK: - Presentation & Navigation Watchdog Hooks

    func noteFyreViewMounted(_ mounted: Bool) {
        if mounted {
            hasBeenMounted = true
            fyreViewMountCount += 1
        } else {
            fyreViewMountCount = max(0, fyreViewMountCount - 1)
            if fyreViewMountCount == 0 {
                cancelAllWatchdogs()
                mountedModalCounts.removeAll()
                mountedDestinationCounts.removeAll()
                if hasMountedDestination {
                    hasMountedDestination = false
                }
                // The guests have gone with the views.
                closeGuestDialogs { _ in true }
                emptyClosedTab()
            }
        }
    }

    func noteModalMounted(entryID: String) {
        mountedModalCounts[entryID, default: 0] += 1
        cancelWatchdog(forKey: "modal:\(entryID)")
        leaving.viewsHaveChanged(of: entryID, areGone: false)
    }

    func noteModalUnmounted(entryID: String) {
        guard let count = mountedModalCounts[entryID] else { return }
        if count <= 1 {
            mountedModalCounts.removeValue(forKey: entryID)
        } else {
            mountedModalCounts[entryID] = count - 1
        }
        leaving.viewsHaveChanged(of: entryID, areGone: true)
    }

    /// Whether a page is in a native stack, a sheet or a cover now.
    func hasViews(of entryID: String) -> Bool { mountedModalCounts[entryID] != nil || isDestinationMounted(entryID) }

    /// Registers a mounted `NavigationStack` destination entry using reference counting
    /// so overlapping push/pop transitions never misreport modal ownership.
    func registerMountedDestination(_ id: String) {
        mountedDestinationCounts[id, default: 0] += 1
        if !hasMountedDestination {
            hasMountedDestination = true
        }
    }

    /// Unregisters a mounted `NavigationStack` destination entry using reference counting.
    func unregisterMountedDestination(_ id: String) {
        guard let count = mountedDestinationCounts[id] else {
            cancelWatchdog(forKey: "pop:\(id)")
            return
        }
        if count <= 1 {
            mountedDestinationCounts.removeValue(forKey: id)
            cancelWatchdog(forKey: "pop:\(id)")
        } else {
            mountedDestinationCounts[id] = count - 1
        }
        let stillHasMounted = !mountedDestinationCounts.isEmpty
        if hasMountedDestination != stillHasMounted {
            hasMountedDestination = stillHasMounted
        }
    }

    /// Returns whether the `NavigationStack` destination with identifier `id` is currently mounted.
    func isDestinationMounted(_ id: String) -> Bool {
        (mountedDestinationCounts[id] ?? 0) > 0
    }

    func noteDestinationMounted(entryID: String) {
        registerMountedDestination(entryID)
        leaving.viewsHaveChanged(of: entryID, areGone: false)
    }

    func noteDestinationUnmounted(entryID: String) {
        unregisterMountedDestination(entryID)
        leaving.viewsHaveChanged(of: entryID, areGone: true)
    }

    private func setWatchdog(_ task: Task<Void, Never>, forKey key: String) {
        let previous = lifecycleLock.withLock { state -> Task<Void, Never>? in
            let prev = state.watchdogTasks[key]
            state.watchdogTasks[key] = task
            return prev
        }
        previous?.cancel()
    }

    private func cancelWatchdog(forKey key: String) {
        let task = lifecycleLock.withLock { state in
            state.watchdogTasks.removeValue(forKey: key)
        }
        task?.cancel()
    }

    private func removeWatchdogEntry(forKey key: String) {
        lifecycleLock.withLock { state in
            _ = state.watchdogTasks.removeValue(forKey: key)
        }
    }

    private func cancelAllWatchdogs() {
        let tasks = lifecycleLock.withLock { state -> [Task<Void, Never>] in
            let all = Array(state.watchdogTasks.values)
            state.watchdogTasks.removeAll()
            return all
        }
        for task in tasks {
            task.cancel()
        }
    }

    private func scheduleNavigationWatchdogs(previousPathEntries: [NavigationCoordinator.StackEntry]) {
        guard isMountedInFyreView, !isInvalidated else { return }

        // 1. Verify requested modal sheet / full-screen cover actually mounts in SwiftUI.
        if let modalEntry = navigation.modals.last {
            let modalKind = modalEntry.presentationHint == .fullScreenCover ? "fullScreenCover" : "sheet"
            let key = "modal:\(modalEntry.id)"
            let delay = presentationWatchdogDelay
            let task = Task { @MainActor [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self, self.isMountedInFyreView, !self.isInvalidated else { return }
                self.removeWatchdogEntry(forKey: key)
                guard self.navigation.modals.contains(modalEntry), (self.mountedModalCounts[modalEntry.id] ?? 0) == 0 else { return }
                FyreDiagnostics.emit(
                    code: .nav001,
                    message: "Requested \(modalKind) '\(modalEntry.url.path)' was never presented by SwiftUI.",
                    hint: "Ensure FyreView is hosted in a visible window and no ancestor modifier (such as .inspector(...) inside NavigationSplitView detail or a colliding .sheet) is blocking presentation.",
                    session: self,
                    dedupeKey: "watchdog-modal:\(modalEntry.id)"
                )
            }
            setWatchdog(task, forKey: key)
        }

        // 2. Verify that the stack of the app shows the new page.
        if placeInApp == .stack, let page = navigation.path.last, !isDestinationMounted(page.id) {
            let key = "push:\(page.id)"
            let delay = presentationWatchdogDelay
            let task = Task { @MainActor [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self, self.isMountedInFyreView, !self.isInvalidated else { return }
                self.removeWatchdogEntry(forKey: key)
                guard self.navigation.path.last?.id == page.id, !self.isDestinationMounted(page.id) else { return }
                FyreDiagnostics.emit(
                    code: .nav001,
                    message: "The page '\(page.url.path)' never appeared in the NavigationStack of the app.",
                    hint: "In a column of a split view, put a NavigationStack around the FyreView.",
                    session: self,
                    dedupeKey: "watchdog-push:\(page.id)"
                )
            }
            setWatchdog(task, forKey: key)
        }

        // 3. Verify popped NavigationStack destinations actually unmount in SwiftUI.
        let currentPathIDs = Set(navigation.path.map(\.id))
        for entry in previousPathEntries where !currentPathIDs.contains(entry.id) {
            guard isDestinationMounted(entry.id) else { continue }
            let key = "pop:\(entry.id)"
            let delay = presentationWatchdogDelay
            let task = Task { @MainActor [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self, self.isMountedInFyreView, !self.isInvalidated else { return }
                self.removeWatchdogEntry(forKey: key)
                let stillPopped = !self.navigation.path.contains { $0.id == entry.id }
                guard stillPopped, self.isDestinationMounted(entry.id) else { return }
                FyreDiagnostics.emit(
                    code: .nav002,
                    message: "NavigationStack destination '\(entry.url.path)' remained mounted after pop/popToRoot (coordinator path count = \(self.navigation.path.count)).",
                    hint: "On macOS, ensure .inspector(...) is attached outside NavigationSplitView (not inside its detail column) and avoid nesting conflicting NavigationStacks.",
                    session: self,
                    dedupeKey: "watchdog-pop:\(entry.id)"
                )
            }
            setWatchdog(task, forKey: key)
        }
    }

    // MARK: - Non-Blocking Input & Control Dispatch

    /// Activates (clicks/taps) a node.
    public func activate(_ nodeID: FyreNodeID) {
        // The Return key can reach a text field, and also press a button with `keyboardShortcut(.defaultAction)`. Then only
        // the button counts, or a form would be sent twice.
        if let index = pendingSubmits.firstIndex(where: { $0.name == nil }) {
            finishTextEdit(pendingSubmits.remove(at: index).nodeID)
        }
        finishTyping(before: nodeID)
        hasJustActivated = true
        Task { @MainActor [weak self] in self?.hasJustActivated = false }
        wrongValues.userPressed(nodeID)
        dispatchInput(.activate(nodeID: nodeID))
    }

    func receiveClickEnd(of nodeID: FyreNodeID) { letGoOfLink.removeValue(forKey: nodeID)?() }

    /// Dispatches a live form control edit with a monotonic per-node `editRevision` and
    /// mirrors the in-flight control state locally without ever mutating DOM attributes.
    ///
    /// `isFinal` says that the user is done with this change, for example by leaving the text field.
    public func editControl(_ nodeID: FyreNodeID, state: FyreControlState, isFinal: Bool = false) {
        finishTyping(before: nodeID)
        #if os(iOS) || os(macOS) || os(visionOS)
        if case .text = state { keyboard.reportComposition() }
        #endif
        outboundEditRevision &+= 1
        if outboundEditRevision == 0 { outboundEditRevision = 1 }
        guard let node = store.node(for: nodeID) else {
            return dispatchInput(.editControl(nodeID: nodeID, state: state, editRevision: outboundEditRevision, isFinal: isFinal))
        }
        node.hasUnfinishedEdit = !isFinal
        if case .text = state {
            node.textHashBeforeEdit = isFinal ? nil : node.textHashBeforeEdit ?? node.typedText.hashValue
            editedTextControlID = isFinal ? nil : nodeID
        }
        if node.controlState != state {
            node.controlState = state
            wrongValues.end()
        }
        send(state, of: node, isFinal: isFinal, isFromUser: true)
    }

    private func send(_ state: FyreControlState, of node: FyreNode, isFinal: Bool, isFromUser: Bool) {
        node.outboundEditRevision &+= 1
        if node.outboundEditRevision == 0 { node.outboundEditRevision = 1 }
        node.stateOfEngine = nil
        dispatchInput(.editControl(
            nodeID: node.id, state: state, editRevision: node.outboundEditRevision, isFinal: isFinal, isFromUser: isFromUser
        ))
    }

    /// The view of a control says that what the user has entered is wrong, or with `nil` that nothing is.
    func setValidity(_ message: String?, of node: FyreNode) {
        // A copy of the page that only shows what it had says nothing.
        guard store.node(for: node.id) === node else { return }
        dispatchInput(.setValidity(nodeID: node.id, message: message))
    }

    /// The view of a control cannot read its value, so it counts as none. That is no edit of the user.
    func discardValue(of node: FyreNode) {
        guard store.node(for: node.id) === node else { return }
        node.controlState = .json("")
        send(node.controlState, of: node, isFinal: true, isFromUser: false)
    }

    /// Ends the edit of a text control, if the user has changed its text since the last end.
    func finishTextEdit(_ nodeID: FyreNodeID) {
        #if os(macOS)
        if let node = store.node(for: nodeID) { keyboard.finishWord(in: node) }
        #endif
        sendLastEdit(of: nodeID)
    }

    /// Ends the last edit of a text control, because the user presses the element `nodeID`.
    ///
    /// In a browser, the press takes the focus from the control, so the page hears `change` before anything else (client-spec 4.2).
    /// SwiftUI leaves the focus there, and also a word that an input method composes.
    func finishTyping(before nodeID: FyreNodeID? = nil) {
        if let edited = editedTextControlID, edited != nodeID { sendLastEdit(of: edited) }
    }

    private func sendLastEdit(of nodeID: FyreNodeID) {
        guard let node = store.node(for: nodeID), let before = node.textHashBeforeEdit else { return }
        node.textHashBeforeEdit = nil
        if node.typedText.hashValue != before {
            editControl(nodeID, state: node.controlState, isFinal: true)
        }
    }

    /// A password manager also fills fields that the user is not in. Nobody leaves those, so their edit ends right away.
    func finishFilledText(_ nodeID: FyreNodeID) {
        guard let typing = focusedTextControlID, typing != nodeID, let node = store.node(for: nodeID),
              // SwiftUI can say a moment late that the user is in the field, so ask the system, too.
              KeyboardFocus.selection(in: node.typedText, of: self) == nil else { return }
        finishTextEdit(nodeID)
    }

    /// Tells the page what the user has selected in a text control. That is no edit, so it gets no number.
    func reportSelection(_ positions: Range<Int>, in node: FyreNode) {
        node.controlState = .text(
            value: node.typedText, selectionStart: positions.lowerBound, selectionEnd: positions.upperBound
        )
        dispatchCustomEvent(
            node.id,
            name: "selectionchange",
            detailJSON: #"{"selectionStart":\#(positions.lowerBound),"selectionEnd":\#(positions.upperBound)}"#,
            isFromUser: true
        )
    }

    /// Sends `submit` for a text field, or the event with the `name` that an `onSubmit` modifier has.
    ///
    /// The Return key reaches the field and every `onSubmit` around it at once, in an order that SwiftUI
    /// does not tell. So they are gathered first, and the page hears `submit` before the others.
    func submit(_ nodeID: FyreNodeID, name: String? = nil, isInAlert: Bool = false) {
        #if os(iOS) || os(visionOS)
        // Here the key goes to the next field of the alert, or it presses a button once the alert has closed.
        if isInAlert { return finishTextEdit(nodeID) }
        #endif
        guard name != nil || !hasJustActivated else { return finishTextEdit(nodeID) }
        if pendingSubmits.isEmpty {
            Task { @MainActor [weak self] in self?.sendSubmits() }
        }
        pendingSubmits.append((nodeID, name))
    }

    private func sendSubmits() {
        let submits = pendingSubmits
        pendingSubmits = []
        if let field = submits.first(where: { $0.name == nil }) {
            finishTextEdit(field.nodeID)
            if submits.count > 1 || !pressDefaultButton() {
                dispatchCustomEvent(field.nodeID, name: "submit", detailJSON: "{}", isFromUser: true)
            }
        }
        for case let (nodeID, name?) in submits {
            dispatchCustomEvent(nodeID, name: name, detailJSON: "{}", isFromUser: true)
        }
    }

    /// In an app on a Mac, Return in a field without `onSubmit` presses the default button of the window.
    private func pressDefaultButton() -> Bool {
        #if os(macOS)
        KeyboardFocus.pressDefaultButton(in: self)
        #else
        false
        #endif
    }

    /// Dispatches a keyboard event targeted at `nodeID` (or the focused element if `nil`).
    func dispatchKey(
        _ nodeID: FyreNodeID?,
        key: String,
        code: String = "",
        isDown: Bool = true,
        modifiers: FyreKeyModifiers = []
    ) {
        dispatchInput(
            .key(
                nodeID: nodeID,
                key: key,
                code: code,
                isDown: isDown,
                modifiers: modifiers
            )
        )
    }

    /// Dispatches an IME text composition event.
    func dispatchIME(_ nodeID: FyreNodeID, phase: FyreIMEPhase, text: String) {
        dispatchInput(.ime(nodeID: nodeID, phase: phase, text: text))
    }

    /// Updates focus to `nodeID` (or clears focus when `nil`), synchronously updating
    /// ``pendingFocusNodeID`` before enqueuing the asynchronous host input event.
    public func setFocus(_ nodeID: FyreNodeID?) {
        // The alert about a wrong value takes the focus from the control and gives it back. The page hears of neither.
        if nodeID == nil, wrongValues.isInAlert { return }
        #if os(tvOS)
        if nodeID == nil, isFocusBehindDialog { return }
        if let nodeID, isChoiceOfSystem(nodeID) { return }
        #endif
        if pendingFocusNodeID != nodeID {
            wrongValues.focusMoved(from: pendingFocusNodeID, to: nodeID)
            // The edit of the control that loses the focus ends before the focus moves.
            if let previous = pendingFocusNodeID { finishTextEdit(previous) }
            leaving.focusHasMoved(from: pendingFocusNodeID, to: nodeID)
            pendingFocusNodeID = nodeID
        }
        store.noteFocus(nodeID)
        dispatchInput(.focus(nodeID: nodeID))
    }

    #if os(tvOS)
    /// Whether another dialog, or what a style has opened, is in front of the element that had the focus. It gives it back, too.
    private var isFocusBehindDialog: Bool {
        guard let node = pendingFocusNodeID.flatMap(store.node(for:)) else { return false }
        return activeDialog != nil || contentsOfStyles.allObjects.contains { $0.isOpen && !$0.contains(node) }
    }

    /// Whether the system itself has chosen this element, for example on a new page. As in a browser, the page takes it that nothing has the
    /// focus, until somebody moves it or uses the element (client-spec 10.4).
    private func isChoiceOfSystem(_ nodeID: FyreNodeID) -> Bool {
        if store.awaitsFocus, let wanted = store.focusedNodeID.flatMap(store.node(for:)), wanted.id != nodeID,
           FyreControlFocus.canHaveFocus(wanted, in: engine.registry)
        {
            // It has only chosen because it could not yet do what the page wants.
            store.repeatFocusRequest()
        } else {
            let first = store.firstFocusNodeID.flatMap(store.node(for:))?.id ?? nodeID
            guard !store.hasMovedFocus, first == nodeID else { return false }
        }
        store.firstFocusNodeID = nodeID
        return true
    }
    #endif

    /// The user uses this element, or its value is wrong and the client moves the focus there. If it has the focus already and the page
    /// does not know that, it hears it now.
    func tellFirstFocus(at nodeID: FyreNodeID) {
        store.hasMovedFocus = true
        if store.firstFocusNodeID == nodeID { setFocus(nodeID) }
    }

    /// An element has lost the focus. The page hears that nothing has it, or only the list around it, unless something else gets
    /// it, or a script wants it back in this element. Both only show a moment later.
    func loseFocus(_ nodeID: FyreNodeID, isFocused: @escaping @MainActor () -> Bool) {
        let request = store.focusRequest
        Task {
            #if os(tvOS)
            await waitForMenu()
            #endif
            guard !isFocused(), pendingFocusNodeID == nodeID, store.focusRequest == request else { return }
            setFocus(store.node(for: nodeID)?.ancestors.first { store.focusedLists.contains($0.id) }?.id)
        }
    }

    #if os(tvOS)
    /// Waits while the focus is in an open menu. That is a part of its control, as the list of a `<select>` in a browser, so the page hears of
    /// nothing in there. When it has closed, the system gives the focus back, and SwiftUI tells the control a moment later.
    private func waitForMenu() async {
        while isFocusInMenu {
            while isFocusInMenu { await sleep(.milliseconds(50)) }
            await sleep(.milliseconds(300))
        }
    }

    /// The system shows a menu in front of all controllers, and everything else that can have the focus in one of them.
    private var isFocusInMenu: Bool {
        let scenes = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }
        guard let item = scenes.compactMap({ $0.focusSystem?.focusedItem }).first else { return false }
        return !sequence(first: item as any UIFocusEnvironment, next: \.parentFocusEnvironment).contains { $0 is UIViewController }
    }
    #endif

    /// Whether this element has the focus, or something in it, as far as the page or the client knows.
    func hasFocus(in node: FyreNode) -> Bool {
        [pendingFocusNodeID, store.firstFocusNodeID].contains { id in
            id.flatMap(store.node(for:))?.ancestors.contains { $0 === node } == true
        }
    }

    func noteTextControl(_ nodeID: FyreNodeID, hasFocus: Bool) {
        if hasFocus {
            store.focusArrived(at: nodeID)
            lastTextControlID = nodeID
        } else if lastTextControlID == nodeID {
            lastTextControlID = nil
        }
    }

    /// Says for an element that the pointer is over it, or no longer. The engine hears each change once.
    func setHover(_ nodeID: FyreNodeID, isHovering: Bool) {
        hoveredElements.set(nodeID, isHovering: isHovering).forEach(dispatchInput)
    }

    /// Dispatches a named custom DOM event with an optional JSON-encoded detail payload.
    ///
    /// `isFromUser` says that a tap, a gesture or a key has just caused it.
    public func dispatchCustomEvent(
        _ nodeID: FyreNodeID,
        name: String,
        detailJSON: String? = nil,
        isFromUser: Bool = false
    ) {
        dispatchCustomEvent(nodeID, name: name, detailJSON: detailJSON, isFromUser: isFromUser, isPress: isFromUser)
    }

    /// `isPress` says that the user has pressed something on the page. A key or a drop does not take the focus from a text control
    /// in a browser either.
    func dispatchCustomEvent(_ nodeID: FyreNodeID, name: String, detailJSON: String?, isFromUser: Bool, isPress: Bool) {
        if isPress { finishTyping(before: nodeID) }
        dispatchInput(.customEvent(nodeID: nodeID, name: name, detailJSON: detailJSON, isFromUser: isFromUser))
    }

    /// Encodes `detail` safely as JSON and dispatches a custom DOM event.
    public func dispatchCustomEvent(
        _ nodeID: FyreNodeID,
        name: String,
        detail: [String: Any],
        isFromUser: Bool = false
    ) {
        dispatchCustomEvent(nodeID, name: name, detail: detail, isFromUser: isFromUser, isPress: isFromUser)
    }

    func dispatchCustomEvent(_ nodeID: FyreNodeID, name: String, detail: [String: Any], isFromUser: Bool, isPress: Bool) {
        guard JSONSerialization.isValidJSONObject(detail) else {
            FyreDiagnostics.emit(
                code: .evt001,
                message: "Invalid JSON detail payload for custom event '\(name)' — event dropped.",
                hint: "Ensure all values in custom event detail dictionaries are JSON-serializable (String, Number, Bool, Array, Dictionary, NSNull).",
                session: self
            )
            return
        }

        do {
            let data = try JSONSerialization.data(withJSONObject: detail, options: [])
            let json = String(decoding: data, as: UTF8.self)
            dispatchCustomEvent(nodeID, name: name, detailJSON: json, isFromUser: isFromUser, isPress: isPress)
        } catch {
            FyreDiagnostics.emit(
                code: .evt001,
                message: "Failed to serialize custom event '\(name)': \(error.localizedDescription)",
                hint: "Verify that custom event detail values are finite numbers and valid JSON types.",
                session: self
            )
        }
    }

    /// The user has pulled an element down. What comes back ends when the spinner has to go. It is `nil` if the page does not hear of it.
    func refresh(_ node: FyreNode?, event: String, isFrozen: Bool) -> AsyncStream<Never>? {
        guard let node, !drops(event, of: node, if: isFrozen) else { return nil }
        dispatchCustomEvent(node.id, name: event, detailJSON: "{}", isFromUser: true, isPress: false)
        // The page of a closed tab, or an offline screen, never answers.
        guard !isInvalidated else { return nil }
        // Only this event has `waitUntil`. The engine says nothing about any other one.
        return refreshes.begin(on: node.id, isUpToClient: event != "refresh", sleep: sleep)
    }

    // MARK: - Navigation & Dialog Actions

    /// The address of the page that the user sees, also on a sheet. `nil` until there is one.
    public var url: URL? { navigation.activeURL }

    /// The title of the page that the user sees.
    public var title: String? { navigation.topEntry?.title }

    /// Whether the history of the tab has a page before this one. Then ``goBack()`` leads there.
    public var canGoBack: Bool { navigation.nextScreen != nil || navigation.currentEntryIndex > 0 }

    /// Navigates this tab to `url`. An address of another website opens in the browser.
    ///
    /// The page comes in place of the one in front, without a transition. With a `presentationHint`, it slides in on top of that, or
    /// comes on a sheet. If the page has a hint of its own, that one counts.
    public func navigate(to url: URL, presentationHint: FyrePresentationHint? = nil) {
        engine.addFirstSite(of: url)
        requestedURL = url
        guard engine.canShow(url, relativeTo: pageURL) else { return openOutside(url) }
        if !isInvalidated, !hasRenderedBody {
            if let origin = FyreLifecycleTemplateStore.originKey(for: url) {
                if activeOrigin != origin {
                    activeOrigin = origin
                }
                engine.lifecycleTemplates.preloadOrigin(origin)
            }
            if connectionState != .connecting {
                connectionState = .connecting
            }
        }
        let host = engine.host
        let tabID = id
        let sitesAreKnown = engine.maintenanceTask
        enqueueOutbound {
            await sitesAreKnown?.value
            await host.navigate(tabID: tabID, url: url, presentationHint: presentationHint)
        }
    }

    /// Navigates one step back in this tab's session history. If the page in front is still on its way, that stops it.
    public func goBack() {
        if navigation.nextScreen == nil { goHistory(delta: -1) } else { leaveNextScreen() }
    }

    /// Navigates one step forward in this tab's session history.
    public func goForward() { goHistory(delta: 1) }

    /// Stops the page that is on its way, as with the button of a browser. The one before it stays.
    public func stopLoading() {
        let host = engine.host
        let tabID = id
        enqueueOutbound { await host.stop(tabID: tabID) }
    }

    /// Traverses this tab's session history atomically by `delta` steps
    /// (negative for back, positive for forward), clamped to a safe step ceiling.
    func goHistory(delta: Int) {
        guard delta != 0 else { return }
        let clampedDelta = min(max(delta, -Self.maxHistoryTraversalSteps), Self.maxHistoryTraversalSteps)
        let host = engine.host
        let tabID = id
        enqueueOutbound {
            await host.goHistory(tabID: tabID, delta: clampedDelta)
        }
    }

    /// Lets the engine follow the user to a page that a stack shows, wherever it keeps that (client-spec 9.1).
    func returnToEntry(_ move: NavigationCoordinator.Move) {
        let host = engine.host
        let tabID = id
        enqueueOutbound {
            await host.returnToEntry(tabID: tabID, entryKey: move.entry.entryKey, url: move.entry.url, left: move.left)
        }
    }

    private func forgetEntry(_ key: String) {
        let host = engine.host
        let tabID = id
        enqueueOutbound {
            await host.forgetEntry(tabID: tabID, entryKey: key)
        }
    }

    /// Lets the engine close the tab as soon as its pages agree. What the user has just typed arrives before that.
    func requestClosing() {
        let host = engine.host
        let tabID = id
        enqueueOutbound {
            await host.closeTab(tabID, promptUnload: true)
        }
    }

    /// The engine has closed the tab, because the user or a script wanted that.
    func receiveEnd() {
        if leaving.isClosing { leaving.tabIsGone() } else { end() }
    }

    /// Closes the tab, and what is around it.
    func end() {
        guard !isInvalidated, !isOver else { return }
        isOver = true
        Task { await engine.closeTab(self) }
    }

    /// Reloads the current page in this tab.
    public func reload() {
        showConnecting()
        let host = engine.host
        let tabID = id
        enqueueOutbound {
            await host.reload(tabID: tabID)
        }
    }

    /// Repeats the last navigation that has failed, or reloads the page if none has.
    ///
    /// - Parameter isFromUser: Whether the user asks for it. If it could send a form a second time, the user is asked first.
    ///   Without the user, no form is sent.
    public func retry(isFromUser: Bool = true) {
        // The engine has never heard of an address of another website.
        if isFromUser, !hasRenderedBody, let requestedURL, !engine.canShow(requestedURL, relativeTo: pageURL) {
            return navigate(to: requestedURL)
        }
        let address = lastFailedNavigationURL?.schemeAndHost ?? "the page"
        FyreLoggers.network.info("Trying \(address, privacy: .public) again in session \(self.id)")
        showConnecting()
        let host = engine.host
        let tabID = id
        enqueueOutbound {
            await host.retry(tabID: tabID, isFromUser: isFromUser)
        }
    }

    private func showConnecting() {
        if !isInvalidated, !hasRenderedBody, connectionState != .connecting {
            connectionState = .connecting
        }
    }

    /// Delivers the user's response to ``activeDialog`` only if its identifier matches
    /// `requestID`, preventing stale dismissal callbacks from dismissing a newly promoted dialog.
    func respondToDialog(requestID: UInt64, response: FyreDialogResponse) {
        guard let request = activeDialog, request.id == requestID else { return }
        activeDialog = nil
        sendDialogAnswer(response, to: requestID)
        leaving.questionIsAnswered(request, with: response)
        promoteNextPendingDialogIfNeeded()
    }

    /// Forgets what the page has closed. On macOS, a sheet does not disappear for SwiftUI if another one was open above
    /// it before, so everything that opens content calls this once the content has gone.
    func removeClosedDialogHosts() {
        let open = dialogHosts.filter { $0.isOpen() }
        if open.count != dialogHosts.count { dialogHosts = open }
    }

    /// ``activeDialog`` is not on the screen. So it comes once more, on `place`. What the page has opened in front of that is not there, and no
    /// alert of a style either.
    func openDialogAgain(on place: FyreDialogHost) async {
        while let last = dialogHosts.last, last !== place { dialogHosts.removeLast() }
        place.openAlerts = []
        isDialogAway = true
        try? await Task.sleep(for: .milliseconds(100))
        isDialogAway = false
    }

    /// The `onDismiss` of a sheet or a cover of `node`: the page hears `event`, if the element is still on it.
    func sheetDidClose(of node: FyreNode, as event: String?, isFrozen: Bool) {
        removeClosedDialogHosts()
        guard let event, !drops(event, of: node, if: isFrozen), store.node(for: node.id) === node else { return }
        dispatchCustomEvent(node.id, name: event, detailJSON: "{}")
    }

    /// Does not use the queue. The call at its front may be the tap whose script waits for this answer.
    private func sendDialogAnswer(_ response: FyreDialogResponse, to requestID: UInt64) {
        // These two come from the client itself.
        guard requestID != Self.messageID, requestID != FyreWrongValues.dialogID else { return }
        if let question = guestQuestions.removeValue(forKey: requestID) { return question.answer(response) }
        let host = engine.host
        dialogAnswers[requestID] = Task { [weak self] in
            await host.respondToDialog(requestID: requestID, response: response)
            self?.dialogAnswers[requestID] = nil
        }
    }

    /// Delivers the user's response to ``activeDialog``, clears the active prompt,
    /// and promotes the next queued dialog (if any) after a brief settle delay.
    func respondToDialog(_ response: FyreDialogResponse) {
        guard let request = activeDialog else { return }
        respondToDialog(requestID: request.id, response: response)
    }

    private func promoteNextPendingDialogIfNeeded() {
        guard !isInvalidated, activeDialog == nil, !pendingDialogs.isEmpty else { return }
        dialogPromotionTask?.cancel()
        let delay = dialogPromotionDelay
        dialogPromotionTask = Task { @MainActor [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            } else {
                await Task.yield()
            }
            guard !Task.isCancelled,
                  let self,
                  !self.isInvalidated,
                  self.activeDialog == nil,
                  !self.pendingDialogs.isEmpty
            else {
                return
            }
            self.dialogPromotionTask = nil
            self.activeDialog = self.pendingDialogs.removeFirst()
            self.syncPendingDialogCount()
        }
    }

    private func syncPendingDialogCount() {
        let count = pendingDialogs.count
        if pendingDialogCount != count {
            pendingDialogCount = count
        }
    }

    // MARK: - Viewport, Visibility, CSS Env & Batched Layout Coalescing

    /// Reports tab visibility changes to the engine host.
    func setVisibility(_ visible: Bool) {
        let host = engine.host
        let tabID = id
        enqueueOutbound {
            await host.setVisibility(tabID: tabID, visible: visible)
        }
    }

    /// The language of the app, which the words of the client are in. A page can have another one.
    var appLocale: Locale { Locale(identifier: clientProfile.locale) }

    /// Sets the ``clientProfile`` of this tab only.
    ///
    /// The ``FyreView`` of the tab replaces it when it appears, and whenever its window changes.
    public func setClientProfile(_ profile: FyreClientProfile) {
        guard !isInvalidated, clientProfile != profile else { return }
        clientProfile = profile
        let host = engine.host
        let tabID = id
        enqueueOutbound {
            await host.setClientProfile(profile, tabID: tabID)
        }
    }

    /// Updates ``geometry`` immediately and coalesces rapid viewport updates to the engine host.
    func setViewport(_ metrics: FyreViewportMetrics) {
        geometry.updateViewport(metrics)
        guard !isInvalidated else { return }
        latestPendingViewport = metrics
        guard !viewportUpdatePending else { return }
        viewportUpdatePending = true

        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !self.isInvalidated else { return }
            self.viewportUpdatePending = false
            guard let latest = self.latestPendingViewport else { return }
            self.latestPendingViewport = nil
            if self.lastSentViewport == latest {
                return
            }
            self.lastSentViewport = latest
            let host = self.engine.host
            let tabID = self.id
            self.enqueueOutbound {
                await host.setViewport(tabID: tabID, metrics: latest)
            }
        }
    }

    /// Reports CSS environment variables (safe areas, keyboard inset, dynamic type scale),
    /// coalescing and deduplicating rapid changes on the next main-actor turn.
    func setCSSEnv(_ env: FyreCSSEnv) {
        guard !isInvalidated else { return }
        latestPendingCSSEnv = env
        guard !cssEnvUpdatePending else { return }
        cssEnvUpdatePending = true

        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !self.isInvalidated else { return }
            self.cssEnvUpdatePending = false
            guard let latest = self.latestPendingCSSEnv else { return }
            self.latestPendingCSSEnv = nil
            if self.lastSentCSSEnv == latest {
                return
            }
            self.lastSentCSSEnv = latest
            let host = self.engine.host
            let tabID = self.id
            self.enqueueOutbound {
                await host.setCSSEnv(tabID: tabID, env: latest)
            }
        }
    }

    /// Combines an inherited/explicit `zIndex` base with tree pre-order paint order safely
    /// within 32-bit and 64-bit `Int` bounds.
    static func combineZOrder(base: Int, treePaintOrder: Int) -> Int {
        if base == 0 {
            return treePaintOrder
        }
        let clampedOrder = min(max(0, treePaintOrder), 16_383)
        let (sum, overflow) = base.addingReportingOverflow(clampedOrder)
        if overflow {
            return base >= 0 ? Int.max : Int.min
        }
        return sum
    }

    /// Enqueues a node geometry update to be flushed in a single batched `GeometrySnapshot.updateNodes` call: on the
    /// next main-actor turn if somebody follows every change, or else with the next answer.
    func enqueueGeometryUpdate(
        node: FyreNode,
        frame: FyreRect,
        isRendered: Bool,
        zOrderBase: Int,
        renderedText: String?
    ) {
        guard !isInvalidated else { return }
        node.lastReportedFrame = frame
        node.lastReportedIsRendered = isRendered
        node.lastReportedZOrderBase = zOrderBase
        if let renderedText {
            node.lastReportedRenderedText = renderedText
        }
        pendingGeometryUpdates[node.id] = PendingGeometryUpdate(
            nodeID: node.id,
            instanceID: node.instanceID,
            frame: frame,
            isRendered: isRendered,
            zOrderBase: zOrderBase,
            renderedText: isRendered ? node.lastReportedRenderedText : nil
        )
        scheduleGeometryFlushIfNeeded()
    }

    /// Records the resolved rendered text for `node` (e.g. from `<Text>` views) and
    /// schedules a batched geometry snapshot update if the node is currently rendered.
    func updateRenderedText(_ text: String?, for node: FyreNode) {
        guard !isInvalidated, store.node(for: node.id) === node else { return }
        guard node.lastReportedRenderedText != text else { return }
        node.lastReportedRenderedText = text
        guard node.lastReportedIsRendered, let frame = node.lastReportedFrame else { return }
        pendingGeometryUpdates[node.id] = PendingGeometryUpdate(
            nodeID: node.id,
            instanceID: node.instanceID,
            frame: frame,
            isRendered: true,
            zOrderBase: node.lastReportedZOrderBase,
            renderedText: text
        )
        scheduleGeometryFlushIfNeeded()
    }

    private func scheduleGeometryFlushIfNeeded() {
        guard !isInvalidated, !geometryFlushPending, measurement.isFollowing else { return }
        geometryFlushPending = true
        Task { @MainActor [weak self] in
            await Task.yield()
            self?.flushPendingGeometryUpdates()
        }
    }

    /// What is in a row that has left the screen counts as gone. SwiftUI says nothing about that. The elements cannot see it
    /// when they report, because a new row is not in the table yet.
    private func hide(_ row: MeasuredRow) {
        var nodes = row.node?.rawChildren ?? []
        while let node = nodes.popLast() {
            nodes += node.rawChildren
            guard node.lastReportedIsRendered else { continue }
            node.lastReportedIsRendered = false
            // An element that has never been measured is not in the snapshot.
            guard let frame = node.lastReportedFrame else { continue }
            enqueueGeometryUpdate(
                node: node, frame: frame, isRendered: false, zOrderBase: node.lastReportedZOrderBase, renderedText: nil
            )
        }
    }

    /// Measures the elements without a view of their own around those that have moved.
    private func measureElementsWithoutView() {
        var elements: [FyreNodeID: (node: FyreNode, zOrderBase: Int)] = [:]
        for update in pendingGeometryUpdates.values {
            guard let element = store.node(for: update.nodeID)?.enclosingElementWithoutView else { continue }
            elements[element.id] = (element, update.zOrderBase)
        }
        for (node, zOrderBase) in elements.values {
            measureElementWithoutView(node, zOrderBase: zOrderBase)
        }
    }

    private func measureElementWithoutView(_ node: FyreNode, zOrderBase: Int) {
        let frame = node.frameAroundChildren
        guard let latest = frame ?? node.lastReportedFrame else { return }
        enqueueGeometryUpdate(
            node: node,
            frame: latest,
            isRendered: frame != nil,
            zOrderBase: zOrderBase,
            renderedText: nil
        )
    }

    private func flushPendingGeometryUpdates() {
        if !isInvalidated {
            measurement.updateRows()
            measureElementsWithoutView()
        }
        geometryFlushPending = false
        guard !isInvalidated else {
            pendingGeometryUpdates.removeAll(keepingCapacity: false)
            return
        }
        guard !pendingGeometryUpdates.isEmpty else { return }

        let queued = pendingGeometryUpdates
        pendingGeometryUpdates.removeAll(keepingCapacity: true)

        var shown: [FyreNode] = []
        var hidden: Set<FyreNodeID> = []
        for update in queued.values {
            guard let node = store.node(for: update.nodeID), node.instanceID == update.instanceID else { continue }
            if update.isRendered {
                shown.append(node)
            } else {
                hidden.insert(node.id)
            }
        }
        let renumbered = store.placeInPaintOrder(shown, hidden: hidden)

        var batch: [(nodeID: FyreNodeID, frame: FyreRect, isRendered: Bool, zOrder: Int, renderedText: String?)] = []
        batch.reserveCapacity(queued.count + renumbered.count)

        for (_, update) in queued {
            guard let liveNode = store.node(for: update.nodeID),
                  liveNode.instanceID == update.instanceID
            else {
                continue
            }
            let zOrder = Self.combineZOrder(
                base: update.zOrderBase,
                treePaintOrder: liveNode.treePaintOrder
            )
            batch.append((
                nodeID: update.nodeID,
                frame: frameInPage(update.frame),
                isRendered: update.isRendered,
                zOrder: zOrder,
                renderedText: update.renderedText
            ))
        }

        for shifted in renumbered where queued[shifted.id] == nil {
            guard store.node(for: shifted.id) === shifted,
                  shifted.lastReportedIsRendered,
                  let frame = shifted.lastReportedFrame
            else {
                continue
            }
            let zOrder = Self.combineZOrder(
                base: shifted.lastReportedZOrderBase,
                treePaintOrder: shifted.treePaintOrder
            )
            batch.append((
                nodeID: shifted.id,
                frame: frameInPage(frame),
                isRendered: true,
                zOrder: zOrder,
                renderedText: shifted.lastReportedRenderedText
            ))
        }

        guard !batch.isEmpty else { return }
        geometry.updateNodes(batch)
        #if DEBUG
        if highlightedNodeID != nil {
            geometryRevision &+= 1
        }
        #endif
        notifyLayoutUpdated()
    }

    private func frameInPage(_ frame: FyreRect) -> FyreRect {
        FyreRect(
            x: frame.x - originInWindow.x,
            y: frame.y - originInWindow.y,
            width: frame.width,
            height: frame.height
        )
    }

    /// Coalesces bursts of layout geometry updates into a single `notifyLayoutUpdated`
    /// notification per main-actor turn.
    func notifyLayoutUpdated() {
        guard !isInvalidated, !layoutUpdatePending else { return }
        layoutUpdatePending = true

        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !self.isInvalidated else { return }
            self.layoutUpdatePending = false
            let host = self.engine.host
            let tabID = self.id
            self.enqueueOutbound {
                await host.notifyLayoutUpdated(tabID: tabID)
            }
        }
    }

    /// Dispatches a programmatic scroll offset command to a scroll container, or to the one of the whole page.
    ///
    /// Non-finite coordinates are ignored; negative offsets are clamped to `0`.
    func scrollTo(
        containerNodeID: FyreNodeID,
        x: Double,
        y: Double,
        animated: Bool = false
    ) {
        guard !isInvalidated, x.isFinite, y.isFinite else { return }
        waitForContainer(
            makeScrollCommand(.offset(containerNodeID: containerNodeID, x: max(0, x), y: max(0, y)), animated: animated)
        )
    }

    /// Dispatches a programmatic `scrollIntoView` command to every scroll container around `nodeID`.
    func scrollIntoView(
        nodeID: FyreNodeID,
        anchor: FyreScrollAnchor = .center,
        animated: Bool = false
    ) {
        guard !isInvalidated else { return }
        waitForContainer(makeScrollCommand(.node(nodeID: nodeID, anchor: anchor), animated: animated))
    }

    /// Scrolls until `row` is the first one on screen. What is around `container` stays where it is.
    func scroll(_ container: FyreNode, toRow row: FyreNode) {
        guard !isInvalidated else { return }
        pass(makeScrollCommand(.node(nodeID: row.id, anchor: .top), animated: false), to: container)
    }

    private func makeScrollCommand(_ target: FyreScrollCommand.Target, animated: Bool) -> FyreScrollCommand {
        lastScrollCommandID &+= 1
        if lastScrollCommandID == 0 { lastScrollCommandID = 1 }
        let command = FyreScrollCommand(
            id: lastScrollCommandID,
            target: target,
            animated: animated && !clientProfile.reducedMotion
        )
        latestScrollCommand = command
        return command
    }

    private func waitForContainer(_ command: FyreScrollCommand) {
        guard !scrollContainers(for: command).isEmpty else { return }
        scrollCommands.append(command)
        if scrollCommands.count > Self.maxRetainedScrollCommands {
            scrollCommands.removeFirst(scrollCommands.count - Self.maxRetainedScrollCommands)
        }
        scrollCommandRevision &+= 1
    }

    /// Gives `container` its turn, after the one around it.
    func pass(_ command: FyreScrollCommand, to container: FyreNode) {
        var command = command
        command.innerContainerID = container.id
        waitForContainer(command)
    }

    /// The waiting commands for the view of `container`, which has to carry them out. They are handed out only once.
    func takeScrollCommands(for container: FyreNode) -> [FyreScrollCommand] {
        var needsSizes = false
        let commands = scrollCommands.filter { command in
            let containers = scrollContainers(for: command)
            guard containers.count > 1 else { return containers.first === container }
            // Several scroll views are side by side. The largest on screen is the page, once their sizes are known.
            guard command.id <= lastMeasuredScrollCommandID else {
                needsSizes = true
                return false
            }
            let largest = containers.filter { geometry.isRendered($0.id) }.max { areaOnScreen(of: $0) < areaOnScreen(of: $1) }
            return largest === container
        }
        if !commands.isEmpty {
            scrollCommands.removeAll { commands.contains($0) }
        }
        if needsSizes { measureScrollContainers() }
        return commands
    }

    private func measureScrollContainers() {
        let commandID = lastScrollCommandID
        Task {
            await measure()
            lastMeasuredScrollCommandID = commandID
            scrollCommandRevision &+= 1
        }
    }

    /// The elements that can carry out `command`. There can be more than one for the whole page.
    private func scrollContainers(for command: FyreScrollCommand) -> [FyreNode] {
        switch command.target {
        case let .offset(nodeID, _, _):
            guard let node = store.node(for: nodeID) else { return [] }
            return node === store.root ? node.outermostScrollContainers : [node].filter(\.isScrollContainer)
        case let .node(nodeID, _):
            let container = command.innerContainerID.map { store.node(for: $0) }
                ?? store.node(for: nodeID)?.outermostScrollContainer
            return [container].compactMap(\.self)
        }
    }

    private func areaOnScreen(of node: FyreNode) -> Double {
        geometry.layoutBox(for: node.id).map { $0.width * $0.height } ?? 0
    }

    // MARK: - DevTools Node Highlighting (DEBUG only)

    #if DEBUG
    /// Highlights (or clears when `nil`) a node in the live `FyreView` overlay using
    /// its current `GeometrySnapshot` bounding box (mirrors CDP `Overlay.highlightNode`).
    func setHighlightedNode(_ nodeID: FyreNodeID?, label: String? = nil) {
        highlightedNodeID = nodeID
        highlightLabel = nodeID == nil ? nil : label
        if nodeID != nil {
            geometryRevision &+= 1
            Task { await measure() }
        }
    }
    #endif

    // MARK: - Diagnostics

    /// Records a diagnostic entry (capped at 20 entries) and optionally logs it via `os.Logger`.
    func recordDiagnostic(
        _ message: String,
        category: String = "general",
        severity: FyreDiagnosticSeverity = .warning,
        code: String? = nil,
        hint: String? = nil,
        logToOSLog: Bool = true
    ) {
        if logToOSLog {
            switch severity {
            case .info:
                FyreLoggers.dom.info("[\(category, privacy: .public)] \(message, privacy: .private)")
            case .warning:
                FyreLoggers.dom.warning("[\(category, privacy: .public)] \(message, privacy: .private)")
            case .error:
                FyreLoggers.dom.error("[\(category, privacy: .public)] \(message, privacy: .private)")
            }
        }
        diagnosticsRevision &+= 1
        debugDiagnostics.append(
            FyreDebugDiagnostic(
                severity: severity,
                code: code,
                category: category,
                message: message,
                hint: hint
            )
        )
        if debugDiagnostics.count > Self.maxDiagnostics {
            debugDiagnostics.removeFirst(debugDiagnostics.count - Self.maxDiagnostics)
        }
    }

    /// Clears all recorded debug diagnostics.
    public func clearDiagnostics() {
        debugDiagnostics.removeAll()
    }

    /// Clears ``lastNavigationError``, ``lastNavigationFailure``, and ``lastFailedNavigationURL``
    /// (for example, when the user dismisses an inline error banner).
    public func clearNavigationError() {
        lastNavigationError = nil
        lastFailedNavigationURL = nil
        lastNavigationFailure = nil
        if hasRenderedBody {
            if connectionState != .connected {
                connectionState = .connected
            }
        } else if case .error = connectionState {
            connectionState = .launch
        }
    }

    /// Schedules ``recordDiagnostic(_:category:severity:code:hint:logToOSLog:)`` asynchronously
    /// on the main actor so callers inside a SwiftUI `View.body` never mutate `@Observable` state
    /// during a view update.
    func scheduleDiagnostic(
        _ message: String,
        category: String = "resiliency",
        severity: FyreDiagnosticSeverity = .warning,
        code: String? = nil,
        hint: String? = nil,
        logToOSLog: Bool = true
    ) {
        Task { @MainActor [weak self] in
            guard let self, !self.isInvalidated else { return }
            self.recordDiagnostic(
                message,
                category: category,
                severity: severity,
                code: code,
                hint: hint,
                logToOSLog: logToOSLog
            )
        }
    }

    // MARK: - Private Serialized Outbound FIFO Pump

    func enqueueOutbound(
        from nodeID: FyreNodeID? = nil,
        _ operation: @escaping @Sendable () async -> Void
    ) {
        guard !isInvalidated else {
            if isLifecycleScreen { reportDropped(from: nodeID) }
            return
        }
        // The engine has to know first what the user has answered before. Until then, it ignores a step out of the page, for example.
        outboundContinuation.yield { [answers = Array(dialogAnswers.values)] in
            for answer in answers { await answer.value }
            await operation()
        }
    }

    #if os(macOS)
    /// Waits until the engine has everything that this tab has for it now.
    func finishOutbound() async {
        guard !isInvalidated else { return }
        await withCheckedContinuation { done in enqueueOutbound { done.resume() } }
    }
    #endif

    /// Whether `event` of `node` goes nowhere: its page is frozen, because another one covers it or the user has left it.
    /// The developer hears of it once for each element and event.
    func drops(_ event: String, of node: FyreNode?, if isFrozen: Bool) -> Bool {
        if isFrozen {
            FyreDiagnostics.emit(
                code: .evt002,
                severity: .info,
                message: "The event '\(event)' was dropped, because nobody can use its page now.",
                hint: "Another page or a sheet covers the page, or the user has left it.",
                node: node,
                session: self,
                dedupeKey: node.map { "covered:\($0.instanceID):\(event)" }
            )
        }
        return isFrozen
    }

    func reportDropped(from nodeID: FyreNodeID? = nil) {
        let node = nodeID.flatMap(store.node(for:))
        FyreDiagnostics.emit(
            code: .evt002,
            message: "This does nothing, because an offline, loading or error screen is not connected to the page.",
            hint: "On such a screen, only a <Button> with the action \"retry\", \"reload\" or \"back\" works.",
            node: node,
            session: self,
            dedupeKey: node.map { "lifecycle-screen:\($0.instanceID)" }
        )
    }

    private func dispatchInput(_ event: FyreInputEvent) {
        #if os(macOS)
        if case .editControl = event { edits += 1 }
        #endif
        switch event {
        case .activate(let nodeID), .editControl(let nodeID, _, _, _, true), .customEvent(let nodeID, _, _, true):
            lastUsedNode = store.node(for: nodeID)
            // As in a browser, the page hears `focus` before `input` or `click`.
            if store.firstFocusNodeID == nodeID { tellFirstFocus(at: nodeID) }
        default: break
        }
        let host = engine.host
        let tabID = id
        enqueueOutbound(from: event.nodeID) {
            await host.dispatchInput(tabID: tabID, event: event)
        }
    }
}

private extension FyreCall {
    /// Whether the user has to do something in a dialog of the system.
    var opensDialog: Bool {
        switch target {
        case FyreCapabilityID.filePicker, FyreCapabilityID.share: true
        case FyreCapabilityID.files: method == "save"
        default: false
        }
    }
}

private extension FyreInputEvent {
    var nodeID: FyreNodeID? {
        switch self {
        case let .activate(nodeID),
             let .editControl(nodeID, _, _, _, _),
             let .ime(nodeID, _, _),
             let .hover(nodeID, _),
             let .customEvent(nodeID, _, _, _),
             let .setValidity(nodeID, _):
            nodeID
        case let .key(nodeID, _, _, _, _), let .focus(nodeID):
            nodeID
        }
    }
}
