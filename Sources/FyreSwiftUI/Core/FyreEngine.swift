import Foundation
import Observation
import os
import Synchronization
import FyreBridge

/// The engine behind all pages of an app.
///
/// An app makes one, and shows its pages with ``FyreView``. `host` is the engine that loads the pages. `registry` holds the views, modifiers
/// and functions that a page can use, also those of the app.
@Observable
@MainActor
public final class FyreEngine {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    #if DEBUG
    private static let maxConsoleDiagnostics = 20
    #endif

    private struct WeakSessionBox {
        weak var value: FyreTabSession?
    }

    /// The underlying engine host (real Crane engine or mock host).
    public let host: any FyreEngineHost

    /// Registry of exact case-sensitive SwiftUI views, modifiers, native functions, and capabilities.
    public let registry: FyreElementRegistry

    /// Shared parser for `style="..."` SwiftUI modifier chains backed by ``registry``.
    let modifierParser: ModifierParser

    /// Asks the host for the files of pages.
    let files: FyreResourceLoader

    /// Bounded, off-main-actor image loader shared across all tabs of this engine.
    let imageLoader: FyreImageLoader

    /// Process-scoped custom font registry for bundled and downloaded `@font-face` fonts.
    let fontRegistry: FyreFontRegistry

    /// Shows the dialogs for files in the `FyreView` of the page that asks for them.
    let filePickerCoordinator = FyreFilePickerCoordinator()

    /// Per-origin live, disk-cached, and bundled VML §3.3 `<head>` lifecycle template store.
    let lifecycleTemplates: FyreLifecycleTemplateStore

    /// Whether ``start()`` has successfully started the engine host.
    public private(set) var isStarted: Bool = false

    /// What the app set for all tabs. Without it, a new tab starts with what its window looks like.
    @ObservationIgnored
    private(set) var defaultClientProfile: FyreClientProfile?

    @ObservationIgnored
    private var lastSentReachability: FyreReachabilityState?

    /// The capabilities that came or went since the host last heard of them.
    @ObservationIgnored
    private var changedCapabilityIDs: Set<String> = []

    /// How often a capability has come or gone. A view that asks ``offers(_:to:)`` is updated with it.
    private var capabilityChanges = 0

    #if DEBUG
    /// Optional DevTools / MCP server configuration started automatically on ``start()``
    /// and stopped strictly before `host.shutdown()` on ``shutdown()``.
    public var devToolsOptions: FyreDevToolsOptions?

    /// Active DevTools / MCP connection endpoints when the server is running.
    public private(set) var activeDevToolsInfo: FyreDevToolsInfo?

    /// Recent warnings and errors of the engine that belong to no tab, surfaced in the debug HUD of every tab.
    private(set) var consoleDiagnostics: [FyreDebugDiagnostic] = []

    /// Monotonically incremented whenever ``consoleDiagnostics`` receives a new entry.
    private(set) var consoleDiagnosticsRevision: UInt64 = 0

    @ObservationIgnored
    private var devToolsActiveOnHost: Bool = false
    #endif

    @ObservationIgnored
    private var sessions: [FyreTabID: WeakSessionBox] = [:]

    /// What pages have opened last in the windows with a name. A window that is there already goes to it.
    private var windowAddresses: [FyreWindowOpenRequest.ID: FyreWindowAddress] = [:]

    @ObservationIgnored
    private var inFlightOpenTabs: Int = 0

    @ObservationIgnored
    private var pendingEventsByTab: [FyreTabID: [FyreHostQueuedEvent]] = [:]

    @ObservationIgnored
    private var isDrainingEvents: Bool = false

    @ObservationIgnored
    private var startTask: Task<Void, Error>?

    @ObservationIgnored
    private var startTaskID: UInt64 = 0

    @ObservationIgnored
    private var shutdownTask: Task<Void, Never>?

    @ObservationIgnored
    private var shutdownTaskID: UInt64 = 0

    /// The last call to the host that belongs to no tab. The calls run one after the other.
    @ObservationIgnored
    private(set) var maintenanceTask: Task<Void, Never>?

    @ObservationIgnored
    private var shutdownEpoch: UInt64 = 0

    @ObservationIgnored
    nonisolated(unsafe) private var delegateBridge: FyreHostDelegateBridge?

    @ObservationIgnored
    private let memoryPressureMonitor = FyreMemoryPressureMonitor()

    #if os(macOS)
    @ObservationIgnored
    private let appObserver = FyreAppObserver()
    #endif

    #if os(visionOS)
    let modelLoader = FyreModelLoader()
    #endif

    /// `bundledTemplates` holds the screens of the app in VML, for when a page cannot be shown and its site has sent none, such as
    /// `<Text template="disconnected">No connection</Text>`.
    public convenience init(
        host: any FyreEngineHost, registry: FyreElementRegistry = .standard(), bundledTemplates: String? = nil
    ) {
        self.init(host: host, registry: registry, imageLoader: nil)
        guard let bundledTemplates else { return }
        do {
            let screens = try FyreLifecycleTemplateSet(vml: bundledTemplates, host: host, registry: registry)
            lifecycleTemplates.setBundledTemplates(screens)
        } catch {
            FyreDiagnostics.emit(
                code: .lifecycle001,
                message: "The launch, offline and error screens of the app are not used, because the engine cannot read them: \(error)"
            )
        }
    }

    /// The tests bring loaders and a store of their own.
    @_disfavoredOverload
    init(
        host: any FyreEngineHost,
        registry: FyreElementRegistry = .standard(),
        imageLoader: FyreImageLoader? = nil,
        fontRegistry: FyreFontRegistry? = nil,
        lifecycleTemplateStore: FyreLifecycleTemplateStore? = nil
    ) {
        self.host = host
        FyreAddress.read(with: host)
        self.registry = registry
        self.modifierParser = ModifierParser(registry: registry)
        self.files = FyreResourceLoader(host)
        self.imageLoader = imageLoader ?? FyreImageLoader()
        self.fontRegistry = fontRegistry ?? FyreFontRegistry()
        self.lifecycleTemplates = lifecycleTemplateStore ?? FyreLifecycleTemplateStore()
        self.lifecycleTemplates.secrets = { registry.secrets }
        FyreClientProfile.warmTargetPlatformCache()
        // This also removes the files that the app has not needed any more when it ended.
        Task.detached(priority: .utility) { _ = FyreFileFolder.shared }

        let bridge = FyreHostDelegateBridge(engine: self, files: files)
        self.delegateBridge = bridge
        self.host.delegate = bridge
    }

    /// Forgets the launch, offline and error screens that servers have sent, also those on disk. Those of the app stay.
    public func clearSavedScreens() {
        lifecycleTemplates.clearAllCachedTemplates()
    }

    deinit {
        files.close()
        if let bridge = delegateBridge {
            let discarded = bridge.takeAndDiscardPendingEvents()
            let dialogIDs = discarded.compactMap { event -> UInt64? in
                if case .dialog(let request) = event { return request.id }
                return nil
            }
            if !dialogIDs.isEmpty {
                let host = self.host
                Task {
                    for requestID in dialogIDs {
                        await host.respondToDialog(requestID: requestID, response: .dismissed)
                    }
                }
            }
        }
    }

    // MARK: - Lifecycle

    /// Starts the engine host and tells it what ``registry`` holds.
    ///
    /// From then on, no views, modifiers or functions can be registered, unless the start fails.
    ///
    /// Safe to call multiple times or concurrently; waits for any active ``shutdown()``
    /// to complete first, coalesces concurrent callers onto a single startup task, and
    /// subsequent calls after startup are no-ops.
    public func start() async throws {
        while let activeShutdown = shutdownTask {
            await activeShutdown.value
            if shutdownTask == activeShutdown {
                shutdownTask = nil
            }
            try Task.checkCancellation()
        }

        if isStarted {
            return
        }

        if let existingTask = startTask {
            try await existingTask.value
            return
        }

        let epoch = shutdownEpoch
        startTaskID &+= 1
        let thisStartID = startTaskID
        let task = Task { @MainActor [weak self] in
            defer {
                if let self, self.startTaskID == thisStartID {
                    self.startTask = nil
                }
            }
            guard let self else {
                throw CancellationError()
            }

            self.registry.freeze(for: self)
            defer {
                if !self.isStarted { self.registry.unfreeze() }
            }

            if self.host.delegate == nil, let delegateBridge = self.delegateBridge {
                self.host.delegate = delegateBridge
            }
            self.filePickerCoordinator.resetForRestart()

            try await self.host.start()

            try Task.checkCancellation()
            guard self.shutdownEpoch == epoch else {
                throw CancellationError()
            }

            for capability in self.registry.allCapabilities {
                try Task.checkCancellation()
                guard self.shutdownEpoch == epoch else {
                    throw CancellationError()
                }
                await self.host.registerCapability(capability)
            }

            try Task.checkCancellation()
            guard self.shutdownEpoch == epoch else {
                throw CancellationError()
            }

            await self.host.setDialectCapabilities(self.registry.makeDialectCapabilities())

            try Task.checkCancellation()
            guard self.shutdownEpoch == epoch else {
                throw CancellationError()
            }

            try await self.host.registerDialectManifest(self.registry.makeDialectManifest())

            try Task.checkCancellation()
            guard self.shutdownEpoch == epoch else {
                throw CancellationError()
            }

            #if DEBUG
            if let options = self.devToolsOptions, options.enabled {
                do {
                    let info = try await self.host.startDevTools(options)
                    if Task.isCancelled || self.shutdownEpoch != epoch {
                        if info != nil {
                            await self.host.stopDevTools()
                        }
                        throw CancellationError()
                    }
                    if let info {
                        self.devToolsActiveOnHost = true
                        self.activeDevToolsInfo = info
                        Self.logDevToolsEndpoints(info)
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    Self.reportDevToolsFailure(error, options: options)
                }
            }
            #endif

            self.memoryPressureMonitor.start { [weak self] level in
                self?.handleMemoryPressure(level)
            }
            #if os(macOS)
            self.appObserver.start { [weak self] in
                self?.flushStorage()
            } onEnd: { [weak self] in
                self?.finishBeforeEnd()
            }
            #endif
            self.isStarted = true
            self.sendSites()
            self.sendDefaultClientProfile()
            self.sendChangedCapabilities()
        }

        startTask = task
        defer {
            if startTask == task {
                startTask = nil
            }
        }
        try await task.value
    }

    /// Opens a new tab on the host and creates a corresponding ``FyreTabSession``.
    ///
    /// Waits for any active ``shutdown()`` to finish, automatically calls ``start()``
    /// if the engine has not yet been started, tells the host the own sites and the client profile
    /// before the address of the page, buffers and drains events emitted during
    /// `host.createTab`, and cleans up (including dismissing buffered dialogs and closing
    /// the host tab in an uncancelled task) if cancelled or racing with ``shutdown()``.
    ///
    /// `isScriptClosable` lets the page close the tab with `window.close()`, as in a window that a script has opened.
    public func openTab(url: URL? = nil, isScriptClosable: Bool = false) async throws -> FyreTabSession {
        try await openTab(url: url, isScriptClosable: isScriptClosable) { nil }
    }

    /// `windowProfile` says what the window of the tab looks like, if a ``FyreView`` opens the tab.
    ///
    /// Otherwise the tab gets what the app set for all tabs, or what the front window looks like.
    func openTab(
        url: URL?, isScriptClosable: Bool = false, windowProfile: () -> FyreClientProfile?
    ) async throws -> FyreTabSession {
        func latestProfile() -> FyreClientProfile {
            windowProfile() ?? defaultClientProfile ?? profileOfFrontWindow
        }

        pruneDeadSessions()
        if let url { addFirstSite(of: url) }

        while let activeShutdown = shutdownTask {
            await activeShutdown.value
            if shutdownTask == activeShutdown {
                shutdownTask = nil
            }
            try Task.checkCancellation()
        }

        let epoch = shutdownEpoch

        if !isStarted {
            try await start()
        }

        // A view that has just appeared reports its environment in this turn. Its `preferredColorScheme`
        // reaches the window in this turn too.
        await Task.yield()
        await maintenanceTask?.value

        if Task.isCancelled || shutdownEpoch != epoch || shutdownTask != nil {
            throw CancellationError()
        }

        inFlightOpenTabs += 1
        defer {
            inFlightOpenTabs -= 1
            if inFlightOpenTabs == 0 && !pendingEventsByTab.isEmpty {
                let leftovers = pendingEventsByTab
                pendingEventsByTab.removeAll()
                dismissDialogsInDroppedEvents(leftovers.values.flatMap { $0 })
            }
        }

        let geometry = GeometrySnapshot()
        let profile = latestProfile()
        let isShownInTab = url.map { canShow($0) } ?? true
        let initialURL = isShownInTab ? url : nil
        let tabID: FyreTabID
        do {
            tabID = try await host.createTab(
                initialURL: initialURL, profile: profile, isScriptClosable: isScriptClosable, geometry: geometry
            )
        } catch {
            if Task.isCancelled || shutdownEpoch != epoch {
                throw CancellationError()
            }
            throw error
        }

        if Task.isCancelled || shutdownEpoch != epoch || shutdownTask != nil {
            let dropped = pendingEventsByTab.removeValue(forKey: tabID) ?? []
            let droppedDialogIDs = dropped.compactMap { event -> UInt64? in
                if case .dialog(let request) = event { return request.id }
                return nil
            }
            let host = self.host
            // Run cleanup in an uncancelled Task so host.closeTab and dialog dismissals
            // complete reliably even when the calling openTab() task is cancelled.
            let cleanupTask = Task {
                for requestID in droppedDialogIDs {
                    await host.respondToDialog(requestID: requestID, response: .dismissed)
                }
                await host.closeTab(tabID)
            }
            await cleanupTask.value
            throw CancellationError()
        }

        let session = FyreTabSession(id: tabID, engine: self, geometry: geometry, clientProfile: profile)
        session.setInitialOrigin(for: initialURL)
        session.isScriptClosable = isScriptClosable
        sessions[tabID] = WeakSessionBox(value: session)
        // The window can have changed while the tab opened.
        session.setClientProfile(latestProfile())

        if let bufferedEvents = pendingEventsByTab.removeValue(forKey: tabID) {
            for event in bufferedEvents {
                deliver(event, to: session)
            }
        }

        drainHostEvents()
        if let url, !isShownInTab { session.navigate(to: url) }
        return session
    }

    /// Closes a tab as the user does. Its pages can ask first, for example about something that is not saved yet. Returns
    /// `false` if the user wants to stay.
    ///
    /// The client does this by itself for the window, the sheet or the stack around a ``FyreView``. An app needs it for what it
    /// closes itself, for example with a "Done" button.
    @discardableResult
    public func closeTab(_ session: FyreTabSession, promptUnload: Bool) async -> Bool {
        if promptUnload, session.leaving.canAsk {
            guard await session.leaving.canClose() else { return false }
            await closeTab(session)
        } else {
            await endTab(session, promptUnload: promptUnload)
        }
        return true
    }

    /// Closes a single tab session, invalidates its pump/dialogs/watchdogs, awaits its
    /// outbound pump drain, dismisses any buffered dialogs, and closes the host tab. Nobody is asked.
    public func closeTab(_ session: FyreTabSession) async {
        await endTab(session, promptUnload: false)
    }

    /// Closes a tab without asking the user, for example because its window is already gone. With `promptUnload`, its pages still
    /// hear that they go.
    func endTab(_ session: FyreTabSession, promptUnload: Bool) async {
        pruneDeadSessions()
        guard let box = sessions[session.id], box.value === session else {
            session.invalidate()
            await session.awaitOutboundPumpDrained()
            return
        }
        sessions.removeValue(forKey: session.id)
        let dropped = pendingEventsByTab.removeValue(forKey: session.id) ?? []
        session.invalidate()
        await session.awaitOutboundPumpDrained()
        for event in dropped {
            if case .dialog(let request) = event {
                await host.respondToDialog(requestID: request.id, response: .dismissed)
            }
        }
        await host.closeTab(session.id, promptUnload: promptUnload)
    }

    /// Deterministically tears down the engine: marks `isStarted = false` synchronously,
    /// cancels and awaits any in-flight startup, dismisses dropped dialogs, invalidates
    /// and drains all live tabs, clears parser caches, and shuts down the underlying host.
    public func shutdown() async {
        if let existingShutdown = shutdownTask {
            await existingShutdown.value
            return
        }

        isStarted = false
        shutdownEpoch &+= 1
        lastSentReachability = nil
        memoryPressureMonitor.stop()
        #if os(macOS)
        appObserver.stop()
        #endif

        let inFlightStart = startTask
        inFlightStart?.cancel()
        startTask = nil

        let pendingMaintenance = maintenanceTask
        maintenanceTask = nil

        let openSessions = sessions.values.compactMap(\.value)
        sessions.removeAll()

        let droppedPending = pendingEventsByTab
        pendingEventsByTab.removeAll()

        let discardedFromBridge = delegateBridge?.takeAndDiscardPendingEvents() ?? []

        var droppedDialogIDs: [UInt64] = []
        for events in droppedPending.values {
            for event in events {
                if case .dialog(let request) = event {
                    droppedDialogIDs.append(request.id)
                }
            }
        }
        for event in discardedFromBridge {
            if case .dialog(let request) = event {
                droppedDialogIDs.append(request.id)
            }
        }

        for session in openSessions {
            session.invalidate()
        }

        shutdownTaskID &+= 1
        let thisShutdownID = shutdownTaskID
        let task = Task { @MainActor [weak self] in
            defer {
                if let self, self.shutdownTaskID == thisShutdownID {
                    self.shutdownTask = nil
                }
            }
            guard let self else { return }

            if let inFlightStart {
                _ = try? await inFlightStart.value
            }

            if let pendingMaintenance {
                await pendingMaintenance.value
            }

            for requestID in droppedDialogIDs {
                await self.host.respondToDialog(requestID: requestID, response: .dismissed)
            }

            for session in openSessions {
                await session.awaitOutboundPumpDrained()
                await self.host.closeTab(session.id)
            }

            self.modifierParser.clearCache()
            self.imageLoader.cancelAllAndClear()
            self.filePickerCoordinator.cancelAll()

            #if DEBUG
            // Stop DevTools/MCP links strictly before shutting down the engine host (GH #202).
            if self.devToolsActiveOnHost || self.activeDevToolsInfo != nil {
                await self.host.stopDevTools()
                self.activeDevToolsInfo = nil
                self.devToolsActiveOnHost = false
            }
            #endif

            await self.host.shutdown()
            self.isStarted = false
        }

        shutdownTask = task
        defer {
            if shutdownTask == task {
                shutdownTask = nil
            }
        }
        await task.value
    }

    // MARK: - Development Tooling (DEBUG only)

    #if DEBUG
    /// Starts the host's DevTools / MCP server on demand and logs its connection endpoints
    /// through Apple's unified logger (`dev.fyre.crane` / `devtools`). Only Xcode shows the addresses and the token there.
    @discardableResult
    public func startDevTools(_ options: FyreDevToolsOptions = .standard) async throws -> FyreDevToolsInfo? {
        guard options.enabled else {
            await stopDevTools()
            return nil
        }
        if !isStarted {
            try await start()
        }
        let info: FyreDevToolsInfo?
        do {
            info = try await host.startDevTools(options)
        } catch {
            Self.reportDevToolsFailure(error, options: options)
            throw error
        }
        if let info {
            devToolsActiveOnHost = true
            activeDevToolsInfo = info
            Self.logDevToolsEndpoints(info)
        }
        return info
    }

    /// Stops any active DevTools / MCP server cleanly.
    public func stopDevTools() async {
        guard devToolsActiveOnHost || activeDevToolsInfo != nil else { return }
        await host.stopDevTools()
        activeDevToolsInfo = nil
        devToolsActiveOnHost = false
        FyreLoggers.devtools.info("Stopped Fyre DevTools server")
    }

    /// Clears engine-level console error diagnostics surfaced in the debug HUD.
    func clearConsoleDiagnostics() {
        consoleDiagnostics.removeAll()
    }

    private static func reportDevToolsFailure(_ error: any Error, options: FyreDevToolsOptions) {
        FyreDiagnostics.emit(
            code: .devtools001,
            message: "Failed to start DevTools server on \(options.host):\(options.port): \(error.localizedDescription)",
            hint: """
            Use 127.0.0.1, ::1 or localhost as the host, because no other computer may reach the server. If the port is in use, choose \
            another one, or 0 for any port that is free.
            """
        )
    }

    private static func logDevToolsEndpoints(_ info: FyreDevToolsInfo) {
        if let inspectorURL = info.inspectorURL {
            FyreLoggers.devtools.info("Fyre DevTools inspector listening on port \(info.port, privacy: .public): \(inspectorURL.absoluteString, privacy: .private)")
        } else if info.port > 0 {
            FyreLoggers.devtools.info("Fyre DevTools server listening on port \(info.port, privacy: .public)")
        }
        if let frontendURL = info.frontendURL {
            FyreLoggers.devtools.info("Fyre DevTools targets endpoint: \(frontendURL.absoluteString, privacy: .private)")
        }
        if let mcpURL = info.mcpURL {
            FyreLoggers.devtools.info("""
            Fyre MCP server listening at \(mcpURL.absoluteString, privacy: .private), \
            Authorization: Bearer \(info.bearerToken, privacy: .private)
            """)
        }
    }
    #endif

    // MARK: - Environment & Memory Pressure

    /// Sets the client profile of all tabs, also of those that open later.
    ///
    /// A ``FyreView`` replaces it when it appears, and whenever its window changes. To show pages in dark mode, for
    /// example, use `preferredColorScheme(_:)` on the view instead.
    public func setClientProfile(_ profile: FyreClientProfile) {
        if defaultClientProfile != profile {
            defaultClientProfile = profile
            sendDefaultClientProfile()
        }
        for box in sessions.values {
            box.value?.setClientProfile(profile)
        }
    }

    /// Does nothing until the host runs. ``start()`` sends what was set before.
    private func sendDefaultClientProfile() {
        guard isStarted, let profile = defaultClientProfile else { return }
        let host = self.host
        enqueueHostMaintenance {
            await host.setClientProfile(profile, tabID: 0)
        }
    }

    /// Tells the host that a capability came, went or has another provider.
    func capabilityChanged(id: String) {
        changedCapabilityIDs.insert(id)
        capabilityChanges += 1
        sendChangedCapabilities()
    }

    /// Whether a page may use a capability: the app has it, and the page is on one of the app's own sites.
    func offers(_ capability: String, to page: URL?) -> Bool {
        _ = capabilityChanges
        return registry.capability(for: capability) != nil && page.map { isOwnSite($0.absoluteString) } == true
    }

    /// Does nothing until the host runs. ``start()`` sends what changed before.
    private func sendChangedCapabilities() {
        guard isStarted else { return }
        let host = self.host
        for id in changedCapabilityIDs {
            let provider = registry.capability(for: id)
            enqueueHostMaintenance {
                if let provider {
                    await host.registerCapability(provider)
                } else {
                    await host.unregisterCapability(id: id)
                }
            }
        }
        changedCapabilityIDs.removeAll()
    }

    /// Reports a live ``FyreReachabilitySnapshot`` to the host so Crane can update
    /// `navigator.onLine` and dispatch `window` `online`/`offline` events for PWAs.
    func setNetworkReachability(_ snapshot: FyreReachabilitySnapshot) {
        let state = FyreReachabilityState(
            isConnected: snapshot.isConnected,
            isExpensive: snapshot.isExpensive,
            isConstrained: snapshot.isConstrained,
            interfaceKind: snapshot.interfaceKind.rawValue
        )
        setNetworkReachability(state)
    }

    /// Reports a ``FyreReachabilityState`` to the host in strict FIFO order,
    /// coalescing consecutive duplicate values.
    func setNetworkReachability(_ state: FyreReachabilityState) {
        if lastSentReachability == state {
            return
        }
        lastSentReachability = state
        files.isOffline = !state.isConnected
        let host = self.host
        enqueueHostMaintenance {
            await host.setNetworkReachability(state)
        }
    }

    /// Flushes persistent storage and cookies to disk in strict FIFO order (e.g. on backgrounding).
    func flushStorage() {
        let host = self.host
        enqueueHostMaintenance {
            await host.flushStorage()
        }
    }

    #if os(macOS)
    /// All pages hear that they are hidden. After that, the engine writes what they have stored.
    func hidePagesAndFlushStorage() async {
        let sessions = sessions.values.compactMap(\.value)
        for session in sessions { session.setVisibility(false) }
        for session in sessions { await session.finishOutbound() }
        flushStorage()
        await maintenanceTask?.value
    }
    #endif

    /// Responds to system memory pressure by clearing modifier, image and font caches, evicting
    /// all covered pages, shrinking node stores, and notifying the host in strict order.
    public func handleMemoryPressure(_ level: FyreMemoryPressureLevel) {
        modifierParser.clearCache()
        imageLoader.clearCache()
        pruneDeadSessions()
        for box in sessions.values {
            box.value?.handleMemoryPressure()
        }

        let host = self.host
        enqueueHostMaintenance {
            await host.notifyMemoryPressure(level)
        }
    }

    private func enqueueHostMaintenance(_ work: @escaping @Sendable () async -> Void) {
        let previous = maintenanceTask
        let next = Task {
            await previous?.value
            await work()
        }
        maintenanceTask = next
    }

    private func dismissDialogsInDroppedEvents(_ events: [FyreHostQueuedEvent]) {
        let requests = events.compactMap { event -> FyreDialogRequest? in
            if case .dialog(let request) = event { return request }
            return nil
        }
        guard !requests.isEmpty else { return }
        let host = self.host
        Task {
            for request in requests {
                await host.respondToDialog(requestID: request.id, response: request.answerWithoutUser)
            }
        }
    }

    /// What a tab without a view knows about the device. The front window can show what a page asks for with `preferredColorScheme`. Then the
    /// tab of that page knows what the user has chosen, in the system or in the app.
    private var profileOfFrontWindow: FyreClientProfile {
        var profile = FyreClientProfile.current()
        let shown = sessions.values.compactMap(\.value).filter(\.isMountedInFyreView).max { $0.id < $1.id }
        if let shown { profile.colorScheme = shown.clientProfile.colorScheme }
        return profile
    }

    /// Returns the active ``FyreTabSession`` for `tabID`, if still alive and open.
    public func session(for tabID: FyreTabID) -> FyreTabSession? {
        guard let box = sessions[tabID] else { return nil }
        guard let live = box.value else {
            sessions.removeValue(forKey: tabID)
            return nil
        }
        return live
    }

    private func pruneDeadSessions() {
        let deadIDs = sessions.compactMap { id, box in
            box.value == nil ? id : nil
        }
        for id in deadIDs {
            sessions.removeValue(forKey: id)
        }
    }

    // MARK: - Host Event Delivery (Strict FIFO on MainActor)

    /// UIKit ends the app if a page goes while its search opens (#417). So the events wait until it is open, but not for more than a second.
    fileprivate func drainHostEvents(triesLeft: Int = 60) {
        guard !isDrainingEvents, let bridge = delegateBridge else { return }
        if triesLeft > 0, sessions.values.contains(where: { $0.value?.isSearchOpening == true }) {
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(16))
                self?.drainHostEvents(triesLeft: triesLeft - 1)
            }
            return
        }
        isDrainingEvents = true
        defer { isDrainingEvents = false }

        while true {
            let batch = bridge.takePendingBatch()
            if batch.isEmpty {
                break
            }
            for event in batch {
                handleHostEvent(event)
            }
        }
    }

    private func handleHostEvent(_ event: FyreHostQueuedEvent) {
        switch event {
        case .commit(let commit):
            routeTabEvent(event, tabID: commit.tabID)

        case .unreadableCommit(let tabID):
            routeTabEvent(event, tabID: tabID)

        case .navigation(let navEvent):
            routeTabEvent(event, tabID: navEvent.tabID)

        case .navigationStart(let start):
            routeTabEvent(event, tabID: start.tabID)

        case .dialog(let request):
            routeTabEvent(event, tabID: request.tabID)

        case .navigationFailureRich(let tabID, _):
            routeTabEvent(event, tabID: tabID)

        case .connectionState(let tabID, _):
            routeTabEvent(event, tabID: tabID)

        case .console(let tabID, let level, let message):
            if tabID == 0 {
                logConsoleMessage(level: level, message: message)
            } else {
                routeTabEvent(event, tabID: tabID)
            }

        case .fontFace(let payload):
            routeTabEvent(event, tabID: payload.tabID)

        case .openURL(let request):
            routeTabEvent(event, tabID: request.tabID)

        case .call(let call):
            routeTabEvent(event, tabID: call.tabID)

        case .cancelledRequest(let request):
            routeTabEvent(event, tabID: request.tabID)

        case .measurement(let tabID, _), .hover(let tabID, _), .navigationAbort(let tabID, _):
            routeTabEvent(event, tabID: tabID)

        case .dismissal(let dismissal):
            routeTabEvent(event, tabID: dismissal.tabID)

        case .file(let offer):
            routeTabEvent(event, tabID: offer.tabID)

        case .fileProgress(let progress):
            routeTabEvent(event, tabID: progress.tabID)

        case .pageCanAsk(let tabID, _), .clickEnd(let tabID, _), .refreshEnd(let tabID, _, _), .tabDestroyed(let tabID):
            routeTabEvent(event, tabID: tabID)

        case .invalidControls(let invalid):
            routeTabEvent(event, tabID: invalid.tabID)
        }
    }

    private func routeTabEvent(_ event: FyreHostQueuedEvent, tabID: FyreTabID) {
        if let box = sessions[tabID] {
            if let session = box.value {
                deliver(event, to: session)
                return
            } else {
                sessions.removeValue(forKey: tabID)
            }
        }

        if inFlightOpenTabs > 0 {
            pendingEventsByTab[tabID, default: []].append(event)
        } else {
            FyreLoggers.engine.debug("Ignoring host event for unknown or closed tab \(tabID)")
            if case .dialog(let request) = event {
                let host = self.host
                Task {
                    await host.respondToDialog(requestID: request.id, response: request.answerWithoutUser)
                }
            }
        }
    }

    private func deliver(_ event: FyreHostQueuedEvent, to session: FyreTabSession) {
        if let key = session.restoredKey {
            guard case .navigationStart(let start) = event, start.entryKey == key else { return }
            session.restoredKey = nil
        }
        switch event {
        case .commit(let commit):
            session.receiveCommit(commit)
        case .unreadableCommit:
            session.receiveUnreadableCommit()
        case .navigation(let navEvent):
            session.receiveNavigation(navEvent)
        case .navigationStart(let start):
            session.receiveNavigationStart(start)
        case .navigationAbort(_, let reason):
            session.receiveNavigationAbort(reason)
        case .dialog(let request):
            session.receiveDialog(request)
        case .navigationFailureRich(_, let failure):
            session.receiveNavigationFailure(failure)
        case .connectionState(_, let state):
            session.receiveConnectionState(state)
        case .openURL(let request):
            session.receiveOpenURL(request)
        case .call(let call):
            session.receiveCall(call)
        case .cancelledRequest(let request):
            session.receiveCancellation(of: request)
        case .measurement(_, let mode):
            session.receiveMeasurementRequest(mode)
        case .hover(_, let isWanted):
            session.receiveHoverRequest(isWanted)
        case .dismissal(let dismissal):
            session.receiveDismissal(dismissal)
        case .file(let offer):
            session.receiveFile(offer)
        case .fileProgress(let progress):
            session.receiveProgress(progress)
        case .pageCanAsk(_, let entryIndex):
            session.navigation.entryThatCanAsk = entryIndex
        case .clickEnd(_, let nodeID):
            session.receiveClickEnd(of: nodeID)
        case .refreshEnd(_, let nodeID, let hasWaited):
            session.refreshes.pageIsDone(with: nodeID, hasWaited: hasWaited)
        case .tabDestroyed:
            session.receiveEnd()
        case .invalidControls(let invalid):
            session.receiveInvalidControls(invalid)
        case .console(_, let level, let message):
            logConsoleMessage(level: level, message: message, session: session)
        case .fontFace(let payload):
            session.receiveFontFace(payload)
        }
    }

    /// Shows warnings and errors at the tab that has caused them, or else at every tab.
    private func logConsoleMessage(level: FyreConsoleLevel, message: String, session: FyreTabSession? = nil) {
        switch level {
        case .debug:
            FyreLoggers.console.debug("\(message, privacy: .private)")
        case .log, .info:
            FyreLoggers.console.info("\(message, privacy: .private)")
        case .warning, .error:
            let severity: FyreDiagnosticSeverity = level == .warning ? .warning : .error
            FyreDiagnostics.emit(
                code: .console001,
                severity: severity,
                message: message,
                hint: "Inspect the JS/VML console or attach Chrome DevTools for the full stack trace.",
                session: session
            )
            #if DEBUG
            guard session == nil else { return }
            consoleDiagnosticsRevision &+= 1
            consoleDiagnostics.append(
                FyreDebugDiagnostic(
                    severity: severity,
                    code: "FYRE-CONSOLE-001",
                    category: FyreDiagnosticCategory.console.rawValue,
                    message: message,
                    hint: "Inspect the JS/VML console or attach Chrome DevTools for the full stack trace."
                )
            )
            if consoleDiagnostics.count > Self.maxConsoleDiagnostics {
                consoleDiagnostics.removeFirst(consoleDiagnostics.count - Self.maxConsoleDiagnostics)
            }
            #endif
        }
    }

    // MARK: - Own Sites

    /// The sites that belong to the app besides the one of the first address that it opens, such as
    /// `["https://shop.example"]`.
    ///
    /// The app shows only its own sites, and only they can call it. Every other website opens in the browser of the
    /// system. A site needs `https`. `http` counts for a server on this computer, such as `http://localhost:4000`.
    ///
    /// If the app can start with any of its sites, for example in a restored window, name all of them.
    @ObservationIgnored
    public var additionalSites: Set<String> = [] {
        didSet {
            if additionalSites != oldValue { updateSites() }
        }
    }

    /// All own sites, in the form `https://app.example`.
    @ObservationIgnored
    private(set) var sites: Set<String> = []

    @ObservationIgnored
    private var firstSite: String?

    /// Makes the site of the first address that the app opens an own one. Later addresses change nothing.
    func addFirstSite(of url: URL) {
        // A path alone has no site.
        guard firstSite == nil, url.scheme != nil, url.absoluteString != "about:blank" else { return }
        firstSite = site(of: url.absoluteString)
        lifecycleTemplates.firstOrigin = FyreLifecycleTemplateStore.originKey(for: url)
        updateSites()
    }

    private func updateSites() {
        sites = Set(additionalSites.compactMap(site(of:)))
        if let firstSite { sites.insert(firstSite) }
        sendSites()
    }

    private func site(of address: String) -> String? {
        if let site = FyreNode.site(of: address) { return site }
        FyreDiagnostics.emit(
            code: .nav004,
            message: "'\(address)' cannot be one of the app's own sites.",
            hint: "Write it like https://app.example. Only localhost, 127.0.0.1 and [::1] can use http.",
            dedupeKey: "site:\(address)"
        )
        return nil
    }

    /// Does nothing until the host runs. ``start()`` sends what was set before.
    private func sendSites() {
        guard isStarted else { return }
        let host = self.host
        let sites = sites.sorted()
        enqueueHostMaintenance {
            await host.setSites(sites)
        }
    }

    /// Whether the page at this address belongs to the app.
    func isOwnSite(_ address: String) -> Bool {
        FyreNode.site(of: address).map(sites.contains) == true
    }

    /// Whether a tab with this page shows `url`, or the browser does. Without a page, a path alone belongs to the app.
    func canShow(_ url: URL, relativeTo page: URL? = nil) -> Bool {
        guard let address = FyreAddress(url.absoluteString, relativeTo: page) else { return true }
        return address.url.absoluteString == "about:blank" || isOwnSite(address.url.absoluteString)
    }

    // MARK: - Windows With a Name

    /// A page opens an address in a window. Without a name, that is always a new one.
    func show(_ request: FyreWindowOpenRequest) {
        guard request.targetName != nil else { return }
        let number = windowAddresses[request.id]?.number ?? 0
        windowAddresses[request.id] = FyreWindowAddress(url: request.url, number: number + 1)
    }

    func address(for window: FyreWindowOpenRequest) -> FyreWindowAddress {
        windowAddresses[window.id] ?? FyreWindowAddress(url: window.url)
    }

    // MARK: - Files From a Server

    /// Decides about each file with which a server answers instead of a page. Without it, the user sees the file or chooses a
    /// place for it.
    ///
    /// ```swift
    /// engine.onFile = { file in
    ///     guard file.mimeType == "application/pdf" else { return .show }
    ///     return .take { address in await library.add(address) }
    /// }
    /// ```
    @ObservationIgnored
    public var onFile: (@MainActor (FyreFileOffer) -> FyreFileHandling)?

    // MARK: - Calls From a Page to the App

    /// What a page can only do right after a tap or a key (client-spec 8.2).
    private static let methodsThatNeedTap: [String: Set<String>] = [
        FyreCapabilityID.clipboard: ["read", "write"],
        FyreCapabilityID.filePicker: ["pick"],
        FyreCapabilityID.files: ["save"],
        FyreCapabilityID.share: ["share"],
        FyreCapabilityID.notifications: ["requestPermission"],
    ]

    /// Says why a page may not make this call, or returns `nil` if it may.
    private func refusal(of call: FyreCall) -> FyreCallError? {
        guard isOwnSite(call.origin) else {
            return FyreCallError(.notAllowed, "This site does not belong to the app.")
        }
        let needsTap = Self.methodsThatNeedTap[call.target]?.contains(call.method) == true
        guard call.hasUserActivation || !needsTap else {
            return FyreCallError(.notAllowed, "This call needs a tap. Make it in the handler of a click.")
        }
        return nil
    }

    /// Runs the native function or the capability that a page has called.
    func response(to call: FyreCall) async -> FyreCallResponse {
        if let refusal = refusal(of: call) {
            let name = call.method.isEmpty ? call.target : "\(call.target).\(call.method)"
            let message = "Refused to call \(name) for a page of \(call.origin). \(refusal.message)"
            FyreDiagnostics.emit(
                code: .call001,
                message: message,
                address: call.url,
                session: session(for: call.tabID),
                dedupeKey: message
            )
            return .error(refusal)
        }
        do {
            return try await answer(call)
        } catch let error as FyreCallError {
            return .error(error)
        } catch {
            return .error(FyreCallError(.operation, error.localizedDescription))
        }
    }

    private func answer(_ call: FyreCall) async throws -> FyreCallResponse {
        guard let session = session(for: call.tabID) else {
            throw FyreCallError(.operation, "The tab is closed.")
        }
        let isFunction = call.method.isEmpty
        let element = session.store.node(for: call.nodeID)
        // The engine reads the files of a form on its way to a server, also if a script has taken the form off the page.
        guard element != nil || call.nodeID == 0 || !isFunction else {
            throw FyreCallError(.operation, "The element is not on the page any more.")
        }
        let pageCall = FyrePageCall(
            origin: call.origin,
            url: call.url,
            element: element,
            session: session,
            hasUserActivation: call.hasUserActivation,
            method: call.method,
            argumentJSON: call.argumentJSON == "null" && !isFunction ? "{}" : call.argumentJSON
        )
        if isFunction {
            return try await registry.invokeFunction(call.target, pageCall)
        }
        // A page can have files without `fyre.files`, from a view of the app or a `<PhotosPicker>`, also on an Apple TV, which
        // has no dialog for files. The engine reads them when it sends a form.
        let reading = call.target == FyreCapabilityID.files && call.method == "read" ? FyreFilesProvider() : nil
        guard let provider = registry.capability(for: call.target) ?? reading else {
            throw FyreCallError(.notFound, "The app has no capability '\(call.target)'.")
        }
        if let capability = provider as? any FyreCustomCapability {
            return try await FyrePageJSON.response(capability.respond(to: pageCall))
        }
        return try await Self.dispatchCapability(provider, method: call.method, argumentJSON: pageCall.argumentJSON, page: call.url)
    }

    static func dispatchCapability(
        _ provider: any FyreCapabilityProvider,
        method: String,
        argumentJSON: String,
        page: URL? = nil
    ) async throws -> FyreCallResponse {
        let noValue = FyreCallError(.notReadable, "There is no value right now.")

        switch (provider, method) {
        case (let clipboard as any FyreClipboardCapability, "read"):
            return try await FyrePageJSON.response(["text": clipboard.readString()])

        case (let clipboard as any FyreClipboardCapability, "write"):
            struct Argument: Decodable { let text: String }
            let argument = try FyrePageJSON.decode(Argument.self, from: argumentJSON)
            guard try await clipboard.writeString(argument.text) else {
                throw FyreCallError(.operation, "The clipboard did not take the text.")
            }
            return try FyrePageJSON.response(["ok": true])

        case (let haptics as any FyreHapticsCapability, "trigger"):
            struct Argument: Decodable { let style: String }
            let argument = try FyrePageJSON.decode(Argument.self, from: argumentJSON)
            guard FyreHapticKind(rawValue: argument.style) != nil else {
                throw FyreCallError(.data, "There is no haptic style '\(argument.style)'.")
            }
            try await haptics.trigger(kind: argument.style)
            return try FyrePageJSON.response(["ok": true])

        case (let share as any FyreShareCapability, "share"):
            struct Argument: Decodable { let title, text, url: String? }
            let argument = try FyrePageJSON.decode(Argument.self, from: argumentJSON)
            let url = argument.url.flatMap { FyreNode.sanitizedURL(from: $0, relativeTo: page, context: .share) }
            if let address = argument.url, !address.isEmpty, url == nil {
                FyreDiagnostics.emit(
                    code: .attr001,
                    message: "Refused to share the address '\(address)'.",
                    hint: FyreNode.FyreURLContext.share.rule
                )
                throw FyreCallError(.data, "Only an http or https address can be shared.")
            }
            guard !FyreShareProvider.buildShareItems(title: argument.title, text: argument.text, url: url).isEmpty else {
                throw FyreCallError(.data, "There is nothing to share.")
            }
            let shared = try await share.share(title: argument.title, text: argument.text, url: url)
            return try FyrePageJSON.response(["shared": shared, "cancelled": !shared])

        case (let geolocation as any FyreGeolocationCapability, "getCurrentPosition"):
            struct Argument: Decodable {
                let enableHighAccuracy: Bool?
                let timeoutMs: Double?
            }
            let argument = try FyrePageJSON.decode(Argument.self, from: argumentJSON)
            let position = try await geolocation.requestCurrentPosition(
                highAccuracy: argument.enableHighAccuracy ?? false,
                // A browser keeps this number between the same limits.
                timeout: argument.timeoutMs.map { .milliseconds(min(max($0, 0), Double(UInt32.max))) }
            )
            guard (-90...90).contains(position.latitude),
                  (-180...180).contains(position.longitude),
                  position.accuracy.isFinite, position.accuracy >= 0
            else {
                throw noValue
            }
            var answer = [
                "latitude": position.latitude,
                "longitude": position.longitude,
                "accuracy": position.accuracy,
                "timestamp": (Date().timeIntervalSince1970 * 1000).rounded(),
            ]
            answer["altitude"] = position.altitude
            answer["altitudeAccuracy"] = position.altitudeAccuracy.flatMap { $0 >= 0 ? $0 : nil }
            answer["heading"] = position.heading
            answer["speed"] = position.speed.flatMap { $0 >= 0 ? $0 : nil }
            return try FyrePageJSON.response(answer.filter(\.value.isFinite))

        case (let motion as any FyreMotionCapability, "requestCurrentMotion"):
            struct Answer: Encodable {
                let acceleration, rotationRate, attitude: [String: Double]
                let timestamp: Double
            }
            let sample = try await motion.requestCurrentMotion()
            let answer = Answer(
                acceleration: ["x": sample.accelerationX, "y": sample.accelerationY, "z": sample.accelerationZ],
                rotationRate: [
                    "alpha": sample.rotationRateAlpha,
                    "beta": sample.rotationRateBeta,
                    "gamma": sample.rotationRateGamma,
                ],
                attitude: ["roll": sample.attitudeRoll, "pitch": sample.attitudePitch, "yaw": sample.attitudeYaw],
                timestamp: sample.timestamp
            )
            let numbers = [answer.acceleration, answer.rotationRate, answer.attitude].flatMap(\.values) + [answer.timestamp]
            guard numbers.allSatisfy(\.isFinite) else { throw noValue }
            return try FyrePageJSON.response(answer)

        case (let notifications as any FyreNotificationCapability, "requestPermission"):
            return try await FyrePageJSON.response(["status": notifications.requestPermission().rawValue])

        case (let notifications as any FyreNotificationCapability, "post"):
            struct Argument: Decodable {
                let title: String
                let id, body: String?
            }
            struct Answer: Encodable {
                let delivered: Bool
                let id: String
            }
            let argument = try FyrePageJSON.decode(Argument.self, from: argumentJSON)
            let title = argument.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw FyreCallError(.data, "A notification needs a title.") }
            let id = argument.id.flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
            let delivered = try await notifications.post(id: id, title: title, body: argument.body ?? "")
            return try FyrePageJSON.response(Answer(delivered: delivered, id: id))

        default:
            throw FyreCallError(.notFound, "'\(provider.capabilityID)' has no method '\(method)'.")
        }
    }
}

// MARK: - Non-Retaining Sendable Delegate Bridge

private enum FyreHostQueuedEvent: Sendable {
    case commit(RenderCommit)
    case unreadableCommit(tabID: FyreTabID)
    case navigation(FyreNavigationEvent)
    case navigationStart(FyreNavigationStart)
    case navigationAbort(tabID: FyreTabID, reason: FyreNavigationAbortReason)
    case dialog(FyreDialogRequest)
    case console(tabID: FyreTabID, level: FyreConsoleLevel, message: String)
    case navigationFailureRich(tabID: FyreTabID, failure: FyreNavigationFailure)
    case connectionState(tabID: FyreTabID, state: FyreConnectionState)
    case fontFace(FyreFontFacePayload)
    case openURL(FyreOpenURLRequest)
    case call(FyreCall)
    case cancelledRequest(FyreCancelledRequest)
    case measurement(tabID: FyreTabID, mode: FyreMeasurementMode)
    case hover(tabID: FyreTabID, isWanted: Bool)
    case dismissal(FyreDismissal)
    case file(FyreFileOffer)
    case fileProgress(FyreFileProgress)
    case pageCanAsk(tabID: FyreTabID, entryIndex: Int?)
    case clickEnd(tabID: FyreTabID, nodeID: FyreNodeID)
    case refreshEnd(tabID: FyreTabID, nodeID: FyreNodeID, hasWaited: Bool)
    case tabDestroyed(FyreTabID)
    case invalidControls(FyreInvalidControls)
}

private struct WeakFyreEngineBox: @unchecked Sendable {
    weak var value: FyreEngine?
}

private final class FyreHostDelegateBridge: FyreHostDelegate, Sendable {
    private struct QueueState: Sendable {
        var events: [FyreHostQueuedEvent] = []
        var drainScheduled: Bool = false
    }

    private let queue: Mutex<QueueState>
    private let engineRef: WeakFyreEngineBox
    private let files: FyreResourceLoader

    init(engine: FyreEngine, files: FyreResourceLoader) {
        self.queue = Mutex(QueueState())
        self.engineRef = WeakFyreEngineBox(value: engine)
        self.files = files
    }

    func hostDidEmitCommit(_ commit: RenderCommit) {
        enqueue(.commit(commit))
    }

    func hostDidFailToReadCommit(tabID: FyreTabID) {
        enqueue(.unreadableCommit(tabID: tabID))
    }

    func hostDidEmitNavigation(_ event: FyreNavigationEvent) {
        enqueue(.navigation(event))
    }

    func hostDidRequestDialog(_ request: FyreDialogRequest) {
        enqueue(.dialog(request))
    }

    func hostDidEmitConsole(tabID: FyreTabID, level: FyreConsoleLevel, message: String) {
        enqueue(.console(tabID: tabID, level: level, message: message))
    }

    func hostDidStartNavigation(_ start: FyreNavigationStart) {
        enqueue(.navigationStart(start))
    }

    func hostDidAbortNavigation(tabID: FyreTabID, reason: FyreNavigationAbortReason) {
        enqueue(.navigationAbort(tabID: tabID, reason: reason))
    }

    func hostDidFailNavigation(tabID: FyreTabID, url: URL, errorDescription: String) {
        let failure = FyreNavigationFailure(url: url, message: errorDescription)
        enqueue(.navigationFailureRich(tabID: tabID, failure: failure))
    }

    func hostDidFailNavigation(tabID: FyreTabID, failure: FyreNavigationFailure) {
        enqueue(.navigationFailureRich(tabID: tabID, failure: failure))
    }

    func hostDidChangeConnectionState(tabID: FyreTabID, state: FyreConnectionState) {
        enqueue(.connectionState(tabID: tabID, state: state))
    }

    func hostDidDeclareFontFace(_ payload: FyreFontFacePayload) {
        enqueue(.fontFace(payload))
    }

    func hostDidRequestOpenURL(_ request: FyreOpenURLRequest) {
        enqueue(.openURL(request))
    }

    func hostDidRequestCall(_ call: FyreCall) {
        enqueue(.call(call))
    }

    func hostDidCancelRequest(_ request: FyreCancelledRequest) {
        enqueue(.cancelledRequest(request))
    }

    func hostDidRequestMeasurement(tabID: FyreTabID, mode: FyreMeasurementMode) {
        enqueue(.measurement(tabID: tabID, mode: mode))
    }

    func hostDidRequestHover(tabID: FyreTabID, isWanted: Bool) {
        enqueue(.hover(tabID: tabID, isWanted: isWanted))
    }

    func hostDidRequestDismissal(_ dismissal: FyreDismissal) {
        enqueue(.dismissal(dismissal))
    }

    func hostDidOfferFile(_ offer: FyreFileOffer) {
        enqueue(.file(offer))
    }

    func hostDidReportFile(_ progress: FyreFileProgress) {
        enqueue(.fileProgress(progress))
    }

    /// The main actor has nothing to do with it.
    func hostDidReceiveResource(_ event: FyreResourceEvent) { files.receive(event) }

    func hostDidChangeBeforeUnload(tabID: FyreTabID, entryIndex: Int?) {
        enqueue(.pageCanAsk(tabID: tabID, entryIndex: entryIndex))
    }

    func hostDidFinishClick(tabID: FyreTabID, nodeID: FyreNodeID) {
        enqueue(.clickEnd(tabID: tabID, nodeID: nodeID))
    }

    func hostDidFinishRefresh(tabID: FyreTabID, nodeID: FyreNodeID, hasWaited: Bool) {
        enqueue(.refreshEnd(tabID: tabID, nodeID: nodeID, hasWaited: hasWaited))
    }

    func hostDidDestroyTab(_ tabID: FyreTabID) {
        enqueue(.tabDestroyed(tabID))
    }

    func hostDidFindInvalidControls(_ invalid: FyreInvalidControls) {
        enqueue(.invalidControls(invalid))
    }

    func takePendingBatch() -> [FyreHostQueuedEvent] {
        queue.withLock { state in
            if state.events.isEmpty {
                state.drainScheduled = false
                return []
            }
            let batch = state.events
            state.events.removeAll(keepingCapacity: true)
            return batch
        }
    }

    func takeAndDiscardPendingEvents() -> [FyreHostQueuedEvent] {
        queue.withLock { state in
            let discarded = state.events
            state.events.removeAll(keepingCapacity: false)
            state.drainScheduled = false
            return discarded
        }
    }

    private func enqueue(_ event: FyreHostQueuedEvent) {
        let shouldSchedule = queue.withLock { state -> Bool in
            state.events.append(event)
            if state.drainScheduled {
                return false
            }
            state.drainScheduled = true
            return true
        }

        if shouldSchedule {
            let engineRef = self.engineRef
            Task { @MainActor in
                engineRef.value?.drainHostEvents()
            }
        }
    }
}
