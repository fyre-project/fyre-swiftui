import Foundation
import Observation
import os
import Synchronization
import FyreBridge
import FyreCraneMock
import FyreSwiftUI

/// Lock-protected shared state box accessed safely across `@Sendable` route closures and `@MainActor`.
private final class SlateStateBox: Sendable {
    private let lock: Mutex<SlateAppState>

    init(initialState: SlateAppState) {
        self.lock = Mutex(initialState)
    }

    func read() -> SlateAppState {
        lock.withLock { $0 }
    }

    @discardableResult
    func mutate<R: Sendable>(_ body: (inout SlateAppState) -> R) -> R {
        lock.withLock { body(&$0) }
    }
}

/// Snapshot of the most recently rendered VML route for the live Source Inspector.
private struct RenderedSourceRecord: Sendable, Equatable {
    let path: String
    let vml: String
    let acceptHeader: String
}

/// Lock-protected cache of rendered VML source by path, plus an `AsyncStream` notifying `@MainActor`.
private final class RenderedSourceBox: Sendable {
    private struct Storage: Sendable {
        var latest: RenderedSourceRecord?
        var byPath: [String: String] = [:]
        var continuation: AsyncStream<RenderedSourceRecord>.Continuation?
    }

    private let lock = Mutex(Storage())

    func replace(with continuation: AsyncStream<RenderedSourceRecord>.Continuation?) {
        let previous = lock.withLock { storage -> AsyncStream<RenderedSourceRecord>.Continuation? in
            let old = storage.continuation
            storage.continuation = continuation
            return old
        }
        previous?.finish()
    }

    func record(path: String, vml: String, acceptHeader: String) {
        let record = RenderedSourceRecord(path: path, vml: vml, acceptHeader: acceptHeader)
        let continuation = lock.withLock { storage -> AsyncStream<RenderedSourceRecord>.Continuation? in
            storage.latest = record
            storage.byPath[path] = vml
            return storage.continuation
        }
        _ = continuation?.yield(record)
    }

    func latest() -> RenderedSourceRecord? {
        lock.withLock { $0.latest }
    }

    func vml(forPath path: String) -> String? {
        lock.withLock { $0.byPath[path] }
    }

    func finish() {
        replace(with: nil)
    }
}

/// Thread-safe FIFO bridge forwarding `@Sendable` host input callbacks to `@MainActor`.
private final class InputStreamBox: Sendable {
    private let storage = Mutex<AsyncStream<(FyreTabID, FyreInputEvent)>.Continuation?>(nil)

    func replace(with continuation: AsyncStream<(FyreTabID, FyreInputEvent)>.Continuation?) {
        let previous = storage.withLock { current -> AsyncStream<(FyreTabID, FyreInputEvent)>.Continuation? in
            let old = current
            current = continuation
            return old
        }
        previous?.finish()
    }

    func yield(tabID: FyreTabID, event: FyreInputEvent) {
        storage.withLock { current in
            _ = current?.yield((tabID, event))
        }
    }

    func finish() {
        replace(with: nil)
    }
}

/// Thread-safe FIFO bridge forwarding `@Sendable` host dialog responses to `@MainActor`.
private final class DialogResponseStreamBox: Sendable {
    private let storage = Mutex<AsyncStream<(UInt64, FyreDialogResponse)>.Continuation?>(nil)

    func replace(with continuation: AsyncStream<(UInt64, FyreDialogResponse)>.Continuation?) {
        let previous = storage.withLock { current -> AsyncStream<(UInt64, FyreDialogResponse)>.Continuation? in
            let old = current
            current = continuation
            return old
        }
        previous?.finish()
    }

    func yield(requestID: UInt64, response: FyreDialogResponse) {
        storage.withLock { current in
            _ = current?.yield((requestID, response))
        }
    }

    func finish() {
        replace(with: nil)
    }
}

/// Thread-safe FIFO bridge forwarding `@Sendable` client-profile updates to `@MainActor`.
private final class ClientProfileStreamBox: Sendable {
    private let storage = Mutex<AsyncStream<FyreTabID>.Continuation?>(nil)

    func replace(with continuation: AsyncStream<FyreTabID>.Continuation?) {
        let previous = storage.withLock { current -> AsyncStream<FyreTabID>.Continuation? in
            let old = current
            current = continuation
            return old
        }
        previous?.finish()
    }

    func yield(_ tabID: FyreTabID) {
        storage.withLock { current in
            _ = current?.yield(tabID)
        }
    }

    func finish() {
        replace(with: nil)
    }
}

/// Lock-protected one-shot continuation signal used to await `@Observable` sequence updates.
private final class SignalContinuation: Sendable {
    private struct State: Sendable {
        var isResumed: Bool = false
        var continuation: CheckedContinuation<Void, Never>?
    }

    private let state = Mutex(State())

    func install(_ continuation: CheckedContinuation<Void, Never>) {
        let immediate = state.withLock { current -> CheckedContinuation<Void, Never>? in
            if current.isResumed {
                return continuation
            }
            current.continuation = continuation
            return nil
        }
        immediate?.resume()
    }

    func resume() {
        let pending = state.withLock { current -> CheckedContinuation<Void, Never>? in
            guard !current.isResumed else { return nil }
            current.isResumed = true
            let continuation = current.continuation
            current.continuation = nil
            return continuation
        }
        pending?.resume()
    }
}

/// Observable showcase controller powering the Slate film studio app across
/// iPhone, iPad, Mac, Apple Vision Pro, Apple TV, and Apple Watch.
@Observable
@MainActor
public final class ShowcaseController {
    private static let logger = Logger(subsystem: "dev.fyre.showcase", category: "slate")
    private static let commitWaitTimeout: Duration = .seconds(2)
    private static let commitWaitSliceTimeout: Duration = .milliseconds(50)
    private nonisolated static let onSetError503Path = "/on-set/error-503"
    private nonisolated static let onSetDailiesSyncPath = "/on-set/dailies-sync"

    /// Bundled fallback lifecycle templates used during cold offline starts before remote `<head>` caches exist.
    private static let bundledLifecycleVML = """
    <vml>
        <head>
            <VStack template="launch" presentation="replace" spacing="10" style="padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)">
                <Image systemName="film.stack" style="font(.largeTitle).foregroundStyle(.secondary)" />
                <Text style="font(.title3).fontWeight(.semibold)">Slate</Text>
                <Text style="font(.callout).foregroundStyle(.secondary)">Opening Northlight Pictures...</Text>
            </VStack>
            <HStack template="connecting" presentation="overlay" spacing="8" style="padding(.horizontal, 14).padding(.vertical, 8).background(.regularMaterial, in: .capsule)">
                <ProgressView />
                <Text style="font(.caption).fontWeight(.medium)">Reconnecting to Slate...</Text>
            </HStack>
            <VStack template="disconnected" presentation="automatic" spacing="10" style="padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)">
                <Image systemName="wifi.slash" style="font(.largeTitle).foregroundStyle(.orange)" />
                <Text style="font(.title3).fontWeight(.semibold)">On-Set Offline</Text>
                <Text style="font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)">No network connection. Cached call sheets stay available offline.</Text>
                <Button action="retry" style="buttonStyle(.borderedProminent)">Retry</Button>
            </VStack>
            <VStack template="error" presentation="replace" spacing="10" style="padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)">
                <Image systemName="exclamationmark.triangle" style="font(.largeTitle).foregroundStyle(.red)" />
                <Text style="font(.title3).fontWeight(.semibold)">Production Relay Unavailable</Text>
                <Text style="font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)">The Slate server could not complete this request.</Text>
                <HStack spacing="10">
                    <Button action="retry" style="buttonStyle(.borderedProminent)">Retry</Button>
                    <Button action="back" style="buttonStyle(.bordered)">Back</Button>
                </HStack>
            </VStack>
        </head>
    </vml>
    """

    private struct PendingDialog: Sendable {
        let tabID: FyreTabID
        let filmTitle: String
        let isBookingConfirmation: Bool
    }

    private struct TabElementIndex {
        let rootObjectID: ObjectIdentifier
        var elementsByID: [String: FyreNodeID]
    }

    public let host: LocalVMLMockHost
    public let engine: FyreEngine
    public let reachability = FyreReachabilityMonitor()

    public var selectedRoute: SlateSection
    public var selectedTheme: SlateTheme
    public var showVMLInspector: Bool = false
    public private(set) var activeSession: FyreTabSession?
    public var startupError: String?
    public private(set) var isOnSetOffline: Bool = false
    public private(set) var currentPath: String
    public private(set) var currentVMLSource: String = ""
    public private(set) var latestCommitLatencyMs: Double?

    public var currentVSSSource: String {
        SlateStylesheets.stylesheet(for: selectedTheme)
    }

    public var tokensVSSSource: String {
        SlateStylesheets.tokensStylesheet
    }

    /// Live active path reflecting history navigation (`Back` / `Forward`) as well as freshly rendered routes.
    public var displayedPath: String {
        activeSession?.url?.path ?? currentPath
    }

    /// Live VML source matching the currently visible route in `activeSession`.
    public var displayedVMLSource: String {
        if let livePath = activeSession?.url?.path,
           let cached = renderedSourceBox.vml(forPath: livePath),
           !cached.isEmpty {
            return cached
        }
        if !currentVMLSource.isEmpty {
            return currentVMLSource
        }
        return renderedSourceBox.latest()?.vml ?? ""
    }

    @ObservationIgnored public var onOpenVisionVolume: (@MainActor () -> Void)?
    @ObservationIgnored public var onToggleVisionImmersive: (@MainActor () -> Void)?

    @ObservationIgnored private let initialURL: URL
    @ObservationIgnored private let stateBox: SlateStateBox
    @ObservationIgnored private let renderedSourceBox = RenderedSourceBox()
    @ObservationIgnored private let inputStreamBox = InputStreamBox()
    @ObservationIgnored private let dialogResponseStreamBox = DialogResponseStreamBox()
    @ObservationIgnored private let clientProfileStreamBox = ClientProfileStreamBox()

    @ObservationIgnored private var hasRegisteredHostHandlers: Bool = false
    @ObservationIgnored private var startTask: Task<Void, Error>?
    @ObservationIgnored private var openTask: Task<FyreTabSession?, Never>?
    @ObservationIgnored private var shutdownTask: Task<Void, Never>?
    @ObservationIgnored private var inputConsumerTask: Task<Void, Never>?
    @ObservationIgnored private var dialogResponseConsumerTask: Task<Void, Never>?
    @ObservationIgnored private var clientProfileConsumerTask: Task<Void, Never>?
    @ObservationIgnored private var renderedSourceConsumerTask: Task<Void, Never>?
    @ObservationIgnored private var archiveSyncTask: Task<Void, Never>?

    @ObservationIgnored private var elementIndexByTab: [FyreTabID: TabElementIndex] = [:]
    @ObservationIgnored private var nextDialogID: UInt64 = 1
    @ObservationIgnored private var pendingDialogTabs: [UInt64: PendingDialog] = [:]
    @ObservationIgnored private var lastRenderedAcceptHeader: String?

    /// Weak registry of active showcase controllers so macOS apps shut all engines down before terminating.
    private static let living = NSHashTable<ShowcaseController>.weakObjects()

    public static func shutdownAll() async {
        for controller in living.allObjects {
            await controller.shutdown()
        }
    }

    public init(initialURL: URL? = nil, initialTheme: SlateTheme? = nil) {
        let launchArgs = ProcessInfo.processInfo.arguments
        let resolvedURL = initialURL ?? SlateSection.routeURL(fromArguments: launchArgs) ?? SlateCatalog.url(path: "/")
        let resolvedTheme = initialTheme ?? SlateSection.theme(fromArguments: launchArgs) ?? .editorial
        let resolvedSection = SlateSection.section(forPath: resolvedURL.path)

        var initialState = SlateAppState()
        initialState.theme = resolvedTheme
        initialState.activeSection = resolvedSection

        let stateBox = SlateStateBox(initialState: initialState)
        let renderedBox = self.renderedSourceBox
        let localHost = LocalVMLMockHost()

        self.initialURL = resolvedURL
        self.selectedRoute = resolvedSection
        self.selectedTheme = resolvedTheme
        self.currentPath = resolvedURL.path.isEmpty ? "/" : resolvedURL.path
        self.stateBox = stateBox

        Self.registerAllRoutes(on: localHost, stateBox: stateBox, renderedBox: renderedBox)
        SlateStylesheets.registerRoutes(on: localHost)
        SlateAssets.registerRoutes(on: localHost) { stateBox.read() }

        self.host = localHost
        self.engine = FyreEngine(
            host: localHost,
            registry: .standard(),
            bundledTemplates: Self.bundledLifecycleVML
        )

        Self.living.add(self)
    }

    /// Parses `--route /path` or `--route=/path` from launch arguments.
    public static func routeURL(fromArguments args: [String]) -> URL? {
        SlateSection.routeURL(fromArguments: args)
    }

    /// Parses `--theme system|editorial|cinema` or `--theme=...` from launch arguments.
    public static func theme(fromArguments args: [String]) -> SlateTheme? {
        SlateSection.theme(fromArguments: args)
    }

    // MARK: - Route Registration

    private static func registerAllRoutes(
        on host: LocalVMLMockHost,
        stateBox: SlateStateBox,
        renderedBox: RenderedSourceBox
    ) {
        host.registerDynamicRoute("/") { request in
            let state = stateBox.read()
            let vml = SlateDocumentShell.rootAppDocument(request: request, state: state)
            renderedBox.record(path: "/", vml: vml, acceptHeader: request.accept.rawHeader)
            return .vml(vml)
        }

        host.registerDynamicRoute("/screening") { request in
            let state = stateBox.read()
            let vml = ScreeningPages.screeningPage(request: request, state: state)
            renderedBox.record(path: "/screening", vml: vml, acceptHeader: request.accept.rawHeader)
            return .vml(vml)
        }

        for film in SlateCatalog.films {
            let slug = film.id
            let path = "/films/\(slug)"
            host.registerDynamicRoute(path) { request in
                let state = stateBox.mutate { state -> SlateAppState in
                    state.activeFilmSlug = slug
                    return state
                }
                let vml = ScreeningPages.filmDetailPage(slug: slug, request: request, state: state)
                renderedBox.record(path: path, vml: vml, acceptHeader: request.accept.rawHeader)
                return .vml(vml)
            }
        }

        host.registerDynamicRoute("/production") { request in
            let state = stateBox.read()
            let vml = ProductionPages.productionPage(request: request, state: state)
            renderedBox.record(path: "/production", vml: vml, acceptHeader: request.accept.rawHeader)
            return .vml(vml)
        }

        host.registerDynamicRoute("/archive") { request in
            let state = stateBox.read()
            let vml = ProductionPages.archivePage(request: request, state: state)
            renderedBox.record(path: "/archive", vml: vml, acceptHeader: request.accept.rawHeader)
            return .vml(vml)
        }

        host.registerDynamicRoute("/composer") { request in
            if request.method.uppercased() == "POST" {
                let (updatedState, status) = applyComposerPost(request: request, stateBox: stateBox)
                let vml = ComposerAndOnSetPages.composerPage(request: request, state: updatedState)
                renderedBox.record(path: "/composer", vml: vml, acceptHeader: request.accept.rawHeader)
                return .vml(vml, status: status)
            }
            let state = stateBox.read()
            let vml = ComposerAndOnSetPages.composerPage(request: request, state: state)
            renderedBox.record(path: "/composer", vml: vml, acceptHeader: request.accept.rawHeader)
            return .vml(vml)
        }

        host.registerDynamicRoute("/composer/notes") { request in
            let state = stateBox.read()
            let vml = ComposerAndOnSetPages.scriptNotesPage(request: request, state: state)
            renderedBox.record(path: "/composer/notes", vml: vml, acceptHeader: request.accept.rawHeader)
            return .vml(vml)
        }

        host.registerDynamicRoute("/on-set") { request in
            let state = stateBox.read()
            let vml = ComposerAndOnSetPages.onSetPage(request: request, state: state)
            renderedBox.record(path: "/on-set", vml: vml, acceptHeader: request.accept.rawHeader)
            return .vml(vml)
        }

        host.registerDynamicOfflineCachedRoute("/on-set/call-sheet") { request in
            let state = stateBox.read()
            let vml = ComposerAndOnSetPages.cachedCallSheetPage(request: request, state: state)
            renderedBox.record(path: "/on-set/call-sheet", vml: vml, acceptHeader: request.accept.rawHeader)
            return .vml(vml)
        }

        host.registerDynamicRoute(Self.onSetDailiesSyncPath) { request in
            let state = stateBox.read()
            let escapedTitle = SlateCatalog.vmlEscape(state.sceneDraft.title)
            let body = """
            <ScrollView class="slate-page">
                <VStack alignment="leading" spacing="16" class="slate-canvas">
                    <Text class="slate-title">Dailies Sync Confirmed</Text>
                    <Text class="slate-subhead">Connected to Northlight Pictures production relay.</Text>
                    <VStack alignment="leading" spacing="8" class="slate-surface">
                        <Text class="slate-heading">Active Slate</Text>
                        <Text class="slate-subhead">\(SlateCatalog.vmlEscape(state.sceneDraft.sceneCode)) — \(escapedTitle)</Text>
                        <Text class="slate-timecode">TAKE \(String(format: "%02d", state.cueTakeNumber)) · REELS VERIFIED</Text>
                    </VStack>
                    <NavigationLink destination="/on-set" class="slate-action">Back to On Set</NavigationLink>
                </VStack>
            </ScrollView>
            """
            let vml = SlateDocumentShell.document(
                title: "Dailies Sync",
                theme: state.theme,
                target: request.accept.profile.target,
                body: body
            )
            renderedBox.record(path: Self.onSetDailiesSyncPath, vml: vml, acceptHeader: request.accept.rawHeader)
            return .vml(vml)
        }

        host.registerFailingRoute(
            Self.onSetError503Path,
            statusCode: 503,
            message: "Northlight Pictures dailies relay is temporarily unavailable (HTTP 503)."
        )

        host.registerDynamicRoute("/stage") { request in
            let state = stateBox.read()
            let vml = ComposerAndOnSetPages.stageBlockingPage(request: request, state: state)
            renderedBox.record(path: "/stage", vml: vml, acceptHeader: request.accept.rawHeader)
            return .vml(vml)
        }
    }

    private nonisolated static func applyComposerPost(
        request: FyreRouteRequest,
        stateBox: SlateStateBox
    ) -> (SlateAppState, Int) {
        let items = request.formData

        func firstValue(_ names: [String]) -> String? {
            for name in names {
                if let value = items.first(where: { $0.name == name })?.value {
                    return value
                }
            }
            return nil
        }

        return stateBox.mutate { state -> (SlateAppState, Int) in
            if let rawTitle = firstValue(["title", "scene-title", "sceneTitle"]) {
                state.sceneDraft.title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let rawPIN = firstValue(["pin", "screener-pin", "screenerPIN"]) {
                state.sceneDraft.screenerPIN = rawPIN.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let rawNotes = firstValue(["notes", "directorNotes", "director-notes"]) {
                state.sceneDraft.directorNotes = rawNotes
            }
            if let rawCircle = firstValue(["circle", "circleTake", "scene-circle"]) {
                let lowered = rawCircle.lowercased()
                state.sceneDraft.circleTake = lowered == "true" || lowered == "on" || lowered == "1"
            }
            if let rawND = firstValue(["nd", "ndStop", "scene-nd"]),
               let ndValue = Double(rawND),
               ndValue.isFinite {
                state.sceneDraft.ndStop = ndValue
            }
            if let rawTakes = firstValue(["takes", "takeCount", "scene-takes"]),
               let takeValue = Int(rawTakes) {
                state.sceneDraft.takeCount = max(1, takeValue)
            }
            if let rawCamera = firstValue(["camera", "cameraRig", "scene-camera"]), !rawCamera.isEmpty {
                state.sceneDraft.cameraRig = rawCamera
            }
            if let rawLighting = firstValue(["lighting", "lightingSetup", "scene-lighting"]), !rawLighting.isEmpty {
                state.sceneDraft.lightingSetup = rawLighting
            }
            if let rawCallTime = firstValue(["calltime", "callTime", "callTimeISO", "scene-calltime"]), !rawCallTime.isEmpty {
                state.sceneDraft.callTimeISO = rawCallTime
            }
            let pickupValues = items
                .filter { ["pickups", "pickupDates", "scene-pickups"].contains($0.name) }
                .compactMap(\.value)
                .flatMap { $0.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } }
                .filter { !$0.isEmpty }
            if !pickupValues.isEmpty {
                state.sceneDraft.pickupDates = pickupValues
            }
            if let rawTint = firstValue(["gradeTint", "tint", "gradeTintHex", "scene-tint"]), !rawTint.isEmpty {
                state.sceneDraft.gradeTintHex = SlateCatalog.sanitizedHex(rawTint)
            }

            let title = state.sceneDraft.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let pin = state.sceneDraft.screenerPIN.trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty {
                state.sceneDraft.validationMessage = "Scene title is required before saving to the production log."
                state.sceneDraft.confirmationMessage = nil
                return (state, 422)
            }
            if pin.count < 4 {
                state.sceneDraft.validationMessage = "Screener PIN must be at least 4 characters."
                state.sceneDraft.confirmationMessage = nil
                return (state, 422)
            }
            state.sceneDraft.validationMessage = nil
            state.sceneDraft.confirmationMessage = "Saved \(state.sceneDraft.sceneCode) — \(title) (\(state.sceneDraft.takeCount) takes, \(state.sceneDraft.cameraRig))."
            return (state, 200)
        }
    }

    // MARK: - Engine & Session Lifecycle

    private func registerHostHandlers() {
        guard !hasRegisteredHostHandlers else { return }
        hasRegisteredHostHandlers = true

        let inputBox = self.inputStreamBox
        host.onInput { _, tabID, event in
            inputBox.yield(tabID: tabID, event: event)
        }

        let dialogBox = self.dialogResponseStreamBox
        host.onDialogResponse { _, requestID, response in
            dialogBox.yield(requestID: requestID, response: response)
        }

        let profileBox = self.clientProfileStreamBox
        host.onClientProfileChanged { _, tabID, _ in
            profileBox.yield(tabID)
        }
    }

    private func startEventConsumers() {
        if inputConsumerTask == nil {
            let (stream, continuation) = AsyncStream<(FyreTabID, FyreInputEvent)>.makeStream()
            inputStreamBox.replace(with: continuation)
            inputConsumerTask = Task { @MainActor [weak self] in
                for await (tabID, event) in stream {
                    guard let self, !Task.isCancelled else { break }
                    await self.handleInput(tabID: tabID, event: event)
                }
            }
        }

        if dialogResponseConsumerTask == nil {
            let (stream, continuation) = AsyncStream<(UInt64, FyreDialogResponse)>.makeStream()
            dialogResponseStreamBox.replace(with: continuation)
            dialogResponseConsumerTask = Task { @MainActor [weak self] in
                for await (requestID, response) in stream {
                    guard let self, !Task.isCancelled else { break }
                    await self.handleDialogResponse(requestID: requestID, response: response)
                }
            }
        }

        if clientProfileConsumerTask == nil {
            let (stream, continuation) = AsyncStream<FyreTabID>.makeStream()
            clientProfileStreamBox.replace(with: continuation)
            clientProfileConsumerTask = Task { @MainActor [weak self] in
                for await tabID in stream {
                    guard let self, !Task.isCancelled else { break }
                    await self.handleClientProfileUpdated(tabID: tabID)
                }
            }
        }

        if renderedSourceConsumerTask == nil {
            let (stream, continuation) = AsyncStream<RenderedSourceRecord>.makeStream()
            renderedSourceBox.replace(with: continuation)
            renderedSourceConsumerTask = Task { @MainActor [weak self] in
                for await record in stream {
                    guard let self, !Task.isCancelled else { break }
                    self.applyRenderedRecord(record)
                }
            }
        }
    }

    private func applyRenderedRecord(_ record: RenderedSourceRecord) {
        currentPath = record.path
        currentVMLSource = record.vml
        selectedRoute = SlateSection.section(forPath: record.path)
        lastRenderedAcceptHeader = record.acceptHeader
    }

    private func syncLatestRenderedSource() {
        if let latest = renderedSourceBox.latest() {
            applyRenderedRecord(latest)
        }
    }

    private func ensureEngineStarted() async -> Bool {
        if let pendingShutdown = shutdownTask {
            await pendingShutdown.value
        }
        guard !Task.isCancelled else { return false }

        if engine.isStarted {
            registerHostHandlers()
            startEventConsumers()
            return true
        }

        let task: Task<Void, Error>
        if let existing = startTask {
            task = existing
        } else {
            let newTask = Task { @MainActor [weak self] in
                guard let self else { return }
                try await self.engine.start()
            }
            startTask = newTask
            task = newTask
        }

        do {
            try await task.value
            if startTask == task {
                startTask = nil
            }
            guard !Task.isCancelled, engine.isStarted else {
                return false
            }
            // Register interactive handlers AFTER `engine.start()` so restart recovery always re-registers cleanly.
            registerHostHandlers()
            startEventConsumers()
            startupError = nil
            return true
        } catch is CancellationError {
            if startTask == task {
                startTask = nil
            }
            return false
        } catch {
            if startTask == task {
                startTask = nil
            }
            let message = error.localizedDescription
            Self.logger.error("Failed to start FyreEngine: \(message, privacy: .private)")
            startupError = message
            return false
        }
    }

    public func ensureStarted() async {
        _ = await ensureEngineStarted()
    }

    public func ensureStartedAndOpenActive() async {
        await open(url: initialURL)
    }

    public func ensureStartedAndOpen(_ route: SlateSection) async {
        selectedRoute = route
        stateBox.mutate { $0.activeSection = route }
        await open(url: route.url)
    }

    public func open(url: URL) async {
        guard await ensureEngineStarted() else { return }
        guard !Task.isCancelled else { return }

        if let existing = activeSession {
            existing.navigate(to: url)
            selectedRoute = SlateSection.section(forPath: url.path)
            currentPath = url.path.isEmpty ? "/" : url.path
            return
        }

        if let inFlight = openTask {
            _ = await inFlight.value
            return
        }

        let task = Task<FyreTabSession?, Never> { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.engine.isStarted else { return nil }
            let startNanos = DispatchTime.now().uptimeNanoseconds
            do {
                let session = try await self.engine.openTab(url: url)
                if Task.isCancelled || !self.engine.isStarted {
                    await self.engine.closeTab(session)
                    return nil
                }
                let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds &- startNanos) / 1_000_000.0
                self.activeSession = session
                self.latestCommitLatencyMs = elapsedMs
                self.startupError = nil
                self.syncLatestRenderedSource()
                return session
            } catch is CancellationError {
                return nil
            } catch {
                let message = error.localizedDescription
                Self.logger.error("Failed to open Slate tab: \(message, privacy: .private)")
                self.startupError = message
                return nil
            }
        }

        openTask = task
        _ = await task.value
        if openTask == task {
            openTask = nil
        }
    }

    // MARK: - Public Controls & Theme Switching

    public func selectTheme(_ theme: SlateTheme) {
        selectedTheme = theme
        stateBox.mutate { $0.theme = theme }
        guard let session = activeSession else { return }
        elementIndexByTab.removeValue(forKey: session.id)
        session.reload()
    }

    public func selectSection(_ section: SlateSection) {
        if section != .onSet && isOnSetOffline {
            setOnSetOffline(false)
        }
        selectedRoute = section
        stateBox.mutate { $0.activeSection = section }
        guard let session = activeSession else { return }
        elementIndexByTab.removeValue(forKey: session.id)
        if session.url?.path == "/" {
            session.reload()
        } else {
            session.navigate(to: section.url)
        }
    }

    public func navigateHome() {
        if isOnSetOffline {
            setOnSetOffline(false)
        }
        selectedRoute = .screening
        stateBox.mutate { $0.activeSection = .screening }
        activeSession?.navigate(to: SlateCatalog.url(path: "/"))
    }

    public func reloadActiveRoute() {
        guard let session = activeSession else { return }
        elementIndexByTab.removeValue(forKey: session.id)
        session.clearDiagnostics()
        session.clearNavigationError()
        session.reload()
    }

    public func setOnSetOffline(_ offline: Bool) {
        isOnSetOffline = offline
        stateBox.mutate { $0.isOnSetOffline = offline }
        host.setSimulatedOffline(offline)
        reachability.statusOverride = offline ? .offline : .connected(interfaceKind: .wifi)
    }

    public func setVisionImmersiveOpen(_ isOpen: Bool) async {
        stateBox.mutate { $0.stage.isImmersiveOpen = isOpen }
        guard let session = activeSession else { return }
        let path = session.url?.path ?? "/"
        if path == "/" || path == "/stage" {
            await reloadSession(tabID: session.id)
        }
    }

    public func shutdown() async {
        if let existing = shutdownTask {
            await existing.value
            return
        }

        let task = Task { @MainActor in
            self.archiveSyncTask?.cancel()
            self.archiveSyncTask = nil

            self.inputStreamBox.finish()
            self.inputConsumerTask?.cancel()
            self.inputConsumerTask = nil

            self.dialogResponseStreamBox.finish()
            self.dialogResponseConsumerTask?.cancel()
            self.dialogResponseConsumerTask = nil

            self.clientProfileStreamBox.finish()
            self.clientProfileConsumerTask?.cancel()
            self.clientProfileConsumerTask = nil

            self.renderedSourceBox.finish()
            self.renderedSourceConsumerTask?.cancel()
            self.renderedSourceConsumerTask = nil

            self.onOpenVisionVolume = nil
            self.onToggleVisionImmersive = nil

            self.startTask?.cancel()
            self.startTask = nil

            self.openTask?.cancel()
            self.openTask = nil

            self.isOnSetOffline = false
            self.stateBox.mutate { $0.isOnSetOffline = false }
            self.host.setSimulatedOffline(false)
            self.reachability.statusOverride = nil
            self.reachability.stop()

            self.hasRegisteredHostHandlers = false
            self.elementIndexByTab.removeAll()
            self.pendingDialogTabs.removeAll()
            self.lastRenderedAcceptHeader = nil
            self.activeSession = nil

            await self.engine.shutdown()

            self.isOnSetOffline = false
            self.host.setSimulatedOffline(false)
            self.reachability.statusOverride = nil
            self.reachability.stop()
            self.hasRegisteredHostHandlers = false
            self.shutdownTask = nil
        }

        shutdownTask = task
        await task.value
        if shutdownTask == task {
            shutdownTask = nil
        }
    }

    // MARK: - Live Store Element Index

    private func elementNode(
        withElementID elementID: String,
        tabID: FyreTabID,
        session: FyreTabSession
    ) -> FyreNode? {
        guard let rootNode = session.store.root else {
            elementIndexByTab.removeValue(forKey: tabID)
            return nil
        }

        let rootObjectID = ObjectIdentifier(rootNode)
        if elementIndexByTab[tabID]?.rootObjectID != rootObjectID {
            elementIndexByTab[tabID] = Self.buildElementIndex(for: rootNode)
        }

        if let cachedNodeID = elementIndexByTab[tabID]?.elementsByID[elementID] {
            if let liveNode = session.store.node(for: cachedNodeID),
               (liveNode.explicitID ?? liveNode.attributes["id"]) == elementID {
                return liveNode
            }
            let rebuilt = Self.buildElementIndex(for: rootNode)
            elementIndexByTab[tabID] = rebuilt
            if let refreshedID = rebuilt.elementsByID[elementID],
               let liveNode = session.store.node(for: refreshedID),
               (liveNode.explicitID ?? liveNode.attributes["id"]) == elementID {
                return liveNode
            }
            return nil
        }

        return nil
    }

    private static func buildElementIndex(for rootNode: FyreNode) -> TabElementIndex {
        var elementsByID: [String: FyreNodeID] = [:]
        var stack: [FyreNode] = [rootNode]
        while let current = stack.popLast() {
            if current.kind == .element, let elementID = current.explicitID ?? current.attributes["id"] {
                elementsByID[elementID] = current.id
            }
            for child in current.children.reversed() {
                stack.append(child)
            }
        }
        return TabElementIndex(rootObjectID: ObjectIdentifier(rootNode), elementsByID: elementsByID)
    }

    private static func findElements(
        in root: FyreNode,
        matching predicate: (FyreNode) -> Bool
    ) -> [FyreNode] {
        var matches: [FyreNode] = []
        var stack: [FyreNode] = [root]
        while let current = stack.popLast() {
            if current.kind == .element, predicate(current) {
                matches.append(current)
            }
            for child in current.children.reversed() {
                stack.append(child)
            }
        }
        return matches
    }

    private func textUpdateOp(
        elementID: String,
        text: String,
        tabID: FyreTabID,
        session: FyreTabSession
    ) -> RenderOp? {
        guard let node = elementNode(withElementID: elementID, tabID: tabID, session: session) else {
            return nil
        }
        return Self.textUpdateOp(for: node, text: text)
    }

    private static func textUpdateOp(for node: FyreNode, text: String) -> RenderOp {
        if let textChild = node.children.first(where: { $0.kind == .text }) {
            return .setText(nodeID: textChild.id, text: text)
        }
        return .setAttribute(nodeID: node.id, name: "verbatim", value: text)
    }

    private func attributeUpdateOp(
        elementID: String,
        name: String,
        value: String,
        tabID: FyreTabID,
        session: FyreTabSession
    ) -> RenderOp? {
        guard let node = elementNode(withElementID: elementID, tabID: tabID, session: session) else {
            return nil
        }
        return .setAttribute(nodeID: node.id, name: name, value: value)
    }

    private func reloadSession(tabID: FyreTabID) async {
        elementIndexByTab.removeValue(forKey: tabID)
        await host.reload(tabID: tabID)
    }

    // MARK: - Interactive Host Input Routing

    private func handleInput(tabID: FyreTabID, event: FyreInputEvent) async {
        guard let session = engine.session(for: tabID),
              session.store.root != nil else {
            return
        }

        switch event {
        case let .activate(nodeID):
            guard let element = session.store.node(for: nodeID),
                  let elementID = element.explicitID ?? element.attributes["id"] else {
                return
            }
            await handleActivation(elementID: elementID, tabID: tabID, session: session)

        case let .editControl(nodeID, controlState, _, _, isFromUser):
            guard isFromUser,
                  let element = session.store.node(for: nodeID),
                  let elementID = element.explicitID ?? element.attributes["id"] else {
                return
            }
            await handleControlEdit(
                elementID: elementID,
                controlState: controlState,
                tabID: tabID,
                session: session
            )

        case let .customEvent(nodeID, name, detailJSON, _):
            guard let element = session.store.node(for: nodeID) else {
                return
            }
            let elementID = element.explicitID ?? element.attributes["id"] ?? ""
            await handleCustomEvent(
                element: element,
                elementID: elementID,
                name: name,
                detailJSON: detailJSON,
                tabID: tabID,
                session: session
            )

        case .key, .ime, .focus, .hover, .setValidity:
            break
        }
    }

    private func handleActivation(
        elementID: String,
        tabID: FyreTabID,
        session: FyreTabSession
    ) async {
        switch elementID {
        // MARK: Theme Switcher & Source Inspector
        case "btn-theme-system", "btn-theme-system-menu":
            await switchTheme(.system, tabID: tabID)

        case "btn-theme-editorial", "btn-theme-editorial-menu":
            await switchTheme(.editorial, tabID: tabID)

        case "btn-theme-cinema", "btn-theme-cinema-menu":
            await switchTheme(.cinema, tabID: tabID)

        case "btn-toggle-source", "btn-toggle-source-compact":
            showVMLInspector.toggle()

        // MARK: macOS Sidebar Navigation
        case "nav-screening":
            await switchMacSidebarSection(.screening, tabID: tabID, session: session)
        case "nav-production":
            await switchMacSidebarSection(.production, tabID: tabID, session: session)
        case "nav-archive":
            await switchMacSidebarSection(.archive, tabID: tabID, session: session)
        case "nav-composer":
            await switchMacSidebarSection(.composer, tabID: tabID, session: session)
        case "nav-onset":
            await switchMacSidebarSection(.onSet, tabID: tabID, session: session)
        case "nav-stage":
            await switchMacSidebarSection(.stage, tabID: tabID, session: session)

        // MARK: Screening & Film Detail
        case let id where id.hasPrefix("btn-watchlist-"):
            let slug = String(id.dropFirst("btn-watchlist-".count))
            guard !slug.isEmpty else { return }
            stateBox.mutate { state in
                if state.watchlistSlugs.contains(slug) {
                    state.watchlistSlugs.remove(slug)
                } else {
                    state.watchlistSlugs.insert(slug)
                }
            }
            await reloadSession(tabID: tabID)

        case let id where id.hasPrefix("btn-book-screening-"):
            let slug = String(id.dropFirst("btn-book-screening-".count))
            let film = SlateCatalog.film(slug: slug)
            let requestID = allocateDialogID()
            pendingDialogTabs[requestID] = PendingDialog(
                tabID: tabID,
                filmTitle: film.title,
                isBookingConfirmation: true
            )
            host.emitDialog(
                FyreDialogRequest(
                    id: requestID,
                    tabID: tabID,
                    origin: SlateCatalog.baseURL.absoluteString,
                    kind: .confirm(
                        message: "Reserve screening seats for \(film.title) (\(film.screeningTime)) in Screening Room A?"
                    )
                )
            )

        case let id where id.hasPrefix("btn-film-alert-"):
            let slug = String(id.dropFirst("btn-film-alert-".count))
            let film = SlateCatalog.film(slug: slug)
            let requestID = allocateDialogID()
            pendingDialogTabs[requestID] = PendingDialog(
                tabID: tabID,
                filmTitle: film.title,
                isBookingConfirmation: false
            )
            host.emitDialog(
                FyreDialogRequest(
                    id: requestID,
                    tabID: tabID,
                    origin: SlateCatalog.baseURL.absoluteString,
                    kind: .alert(
                        message: "\(film.title) (\(film.format), \(film.runtimeMinutes) min) screens at \(film.screeningTime) — \(film.location)."
                    )
                )
            )

        // MARK: Production Desk
        case "btn-toggle-inspector":
            let nextVisible = stateBox.mutate { state -> Bool in
                state.showShotInspector.toggle()
                return state.showShotInspector
            }
            await syncBooleanAttribute(
                names: ["showInspector", "showShotInspector"],
                value: nextVisible,
                tabID: tabID,
                session: session
            )

        case "btn-close-inspector":
            stateBox.mutate { $0.showShotInspector = false }
            await syncBooleanAttribute(
                names: ["showInspector", "showShotInspector"],
                value: false,
                tabID: tabID,
                session: session
            )

        case let id where id.hasPrefix("btn-schedule-"):
            let rowID = String(id.dropFirst("btn-schedule-".count))
            guard SlateCatalog.schedule.contains(where: { $0.id == rowID }) else { return }
            let didChange = stateBox.mutate { state -> Bool in
                guard state.selectedScheduleID != rowID else { return false }
                state.selectedScheduleID = rowID
                return true
            }
            if didChange {
                await reloadSession(tabID: tabID)
            }

        case "btn-storyboard-add":
            stateBox.mutate { state in
                let nextIndex = state.storyboard.count + 1
                let code = String(format: "ST-%02d", nextIndex)
                state.storyboard.append(
                    SlateStoryboardShot(
                        id: "shot-\(nextIndex)-\(UUID().uuidString.prefix(6))",
                        code: code,
                        title: "Pickup Insert \(nextIndex)",
                        framing: "Close-Up · 50mm",
                        durationSeconds: 6
                    )
                )
            }
            await reloadSession(tabID: tabID)

        case "btn-storyboard-reset":
            stateBox.mutate { state in
                state.storyboard = SlateCatalog.defaultStoryboard
            }
            await reloadSession(tabID: tabID)

        // MARK: Archive
        case "btn-scope-all":
            await setArchiveScope("all", tabID: tabID)
        case "btn-scope-selects":
            await setArchiveScope("selects", tabID: tabID)
        case "btn-scope-vfx":
            await setArchiveScope("vfx", tabID: tabID)
        case "btn-scope-sound":
            await setArchiveScope("sound", tabID: tabID)
        case "btn-archive-sync":
            await runArchiveSyncBurst(tabID: tabID, session: session)

        // MARK: Scene Composer & Script Notes
        case "btn-scene-reset":
            stateBox.mutate { state in
                state.sceneDraft = SlateSceneDraft()
            }
            await reloadSession(tabID: tabID)

        case "btn-notes-find":
            let nextFind = stateBox.mutate { state -> Bool in
                state.sceneDraft.showFindNavigator.toggle()
                return state.sceneDraft.showFindNavigator
            }
            await syncBooleanAttribute(
                names: ["showFind", "showFindNavigator", "findPresented", "isFindPresented"],
                value: nextFind,
                tabID: tabID,
                session: session
            )

        case "btn-notes-save":
            stateBox.mutate { state in
                state.sceneDraft.isScriptNoteDirty = false
            }
            host.runScript("removeEventListener", ["beforeunload"], in: tabID)
            if let statusOp = textUpdateOp(
                elementID: "script-notes-status",
                text: "Synced with Day 12 script supervisor log. Edit notes and press Back to trigger the leave-page guard.",
                tabID: tabID,
                session: session
            ) {
                _ = await emitAndMeasureOps([statusOp], tabID: tabID, session: session)
            } else {
                await reloadSession(tabID: tabID)
            }

        // MARK: On Set
        case "btn-cue-clap":
            await triggerCueClap(tabID: tabID, session: session)

        case "btn-onset-offline":
            setOnSetOffline(true)
            var offlineOps: [RenderOp] = []
            if let badgeOp = textUpdateOp(
                elementID: "onset-tally-badge",
                text: "OFFLINE · CACHE MODE",
                tabID: tabID,
                session: session
            ) {
                offlineOps.append(badgeOp)
            }
            if let linkOp = textUpdateOp(
                elementID: "onset-link-status",
                text: "Studio link interrupted. Cached call sheet stays open without dropping live take state.",
                tabID: tabID,
                session: session
            ) {
                offlineOps.append(linkOp)
            }
            if !offlineOps.isEmpty {
                _ = await emitAndMeasureOps(offlineOps, tabID: tabID, session: session)
            }
            host.simulateConnectionState(
                tabID: tabID,
                state: .disconnected(reason: "Simulated On-Set offline mode")
            )

        case "btn-onset-503":
            if isOnSetOffline {
                session.clearNavigationError()
                setOnSetOffline(false)
            }
            session.navigate(to: SlateCatalog.url(path: Self.onSetError503Path))

        case "btn-onset-online":
            setOnSetOffline(false)
            session.clearNavigationError()
            host.simulateConnectionState(tabID: tabID, state: .connected)
            if !session.hasRenderedBody || session.url?.path == Self.onSetError503Path {
                session.navigate(to: SlateSection.onSet.url)
            } else {
                await reloadSession(tabID: tabID)
            }

        // MARK: Stage Blocking (visionOS & Cross-Platform)
        case "btn-stage-rotate":
            stateBox.mutate { state in
                state.stage.cameraAngleDegrees = (state.stage.cameraAngleDegrees + 45) % 360
            }
            await reloadSession(tabID: tabID)

        case "btn-stage-preset":
            stateBox.mutate { state in
                state.stage.presetIndex = (state.stage.presetIndex + 1) % 4
            }
            await reloadSession(tabID: tabID)

        case "btn-stage-open-volume":
            onOpenVisionVolume?()

        case "btn-stage-toggle-immersive":
            onToggleVisionImmersive?()

        case let id where id.hasPrefix("stage-rig-"):
            let rigName = Self.stageRigDescription(for: id)
            let updatedStage = stateBox.mutate { state -> SlateStageState in
                state.stage.selectedRig = rigName
                return state.stage
            }
            let readout = "\(rigName) · Dolly \(String(format: "%.1f", updatedStage.dollyDistanceMeters))m · Orbit \(updatedStage.cameraAngleDegrees)°"
            if let op = textUpdateOp(
                elementID: "stage-rig-readout",
                text: readout,
                tabID: tabID,
                session: session
            ) {
                _ = await emitAndMeasureOps([op], tabID: tabID, session: session)
            } else {
                await reloadSession(tabID: tabID)
            }

        default:
            break
        }
    }

    private func handleControlEdit(
        elementID: String,
        controlState: FyreControlState,
        tabID: FyreTabID,
        session: FyreTabSession
    ) async {
        var ops: [RenderOp] = []

        switch (elementID, controlState) {
        // MARK: Multiplatform TabView Selection Sync
        case ("slate-tabs", .selection(let values)),
             ("slate-tv-tabs", .selection(let values)),
             ("slate-vision-tabs", .selection(let values)):
            guard let rawTab = values.first, !rawTab.isEmpty else { return }
            let section = SlateSection.section(forPath: "/\(rawTab)")
            selectedRoute = section
            stateBox.mutate { $0.activeSection = section }
            return

        // MARK: Production Schedule Table Selection
        case ("schedule-table", .selection(let values)):
            guard let selected = values.first,
                  SlateCatalog.schedule.contains(where: { $0.id == selected }) else {
                return
            }
            let didChange = stateBox.mutate { state -> Bool in
                guard state.selectedScheduleID != selected else { return false }
                state.selectedScheduleID = selected
                return true
            }
            if didChange {
                await reloadSession(tabID: tabID)
            }
            return

        // MARK: Archive Search Fallback Field
        case ("archive-search-list", .text(let value, _, _)):
            let didChange = stateBox.mutate { state -> Bool in
                guard state.archiveQuery != value else { return false }
                state.archiveQuery = value
                return true
            }
            if didChange {
                await reloadSession(tabID: tabID)
            }
            return

        // MARK: Scene Composer Unidirectional Form Controls
        case ("scene-title", .text(let value, _, _)):
            stateBox.mutate { $0.sceneDraft.title = value }

        case ("screener-pin", .text(let value, _, _)):
            stateBox.mutate { $0.sceneDraft.screenerPIN = value }

        case ("scene-circle", .checked(let isOn)):
            stateBox.mutate { $0.sceneDraft.circleTake = isOn }

        case ("scene-nd", .numeric(let value, _, _, _)):
            let clamped = min(max(value, 0.0), 6.0)
            stateBox.mutate { $0.sceneDraft.ndStop = clamped }
            if let op = textUpdateOp(
                elementID: "scene-nd-readout",
                text: String(format: "ND %.1f", clamped),
                tabID: tabID,
                session: session
            ) {
                ops.append(op)
            }

        case ("scene-takes", .numeric(let value, _, _, _)):
            let count = max(1, Int(value.rounded()))
            stateBox.mutate { $0.sceneDraft.takeCount = count }
            if let labelNode = elementNode(withElementID: "scene-takes-label", tabID: tabID, session: session) {
                let existing = labelNode.textContent
                let text = existing.contains("Logged") ? "Takes Logged: \(count)" : "Takes: \(count)"
                ops.append(Self.textUpdateOp(for: labelNode, text: text))
            }

        case ("scene-camera", .selection(let values)):
            if let rig = values.first, !rig.isEmpty {
                stateBox.mutate { $0.sceneDraft.cameraRig = rig }
            }

        case ("scene-lighting", .selection(let values)):
            if let setup = values.first, !setup.isEmpty {
                stateBox.mutate { $0.sceneDraft.lightingSetup = setup }
            }

        case ("scene-calltime", .date(let iso)):
            stateBox.mutate { $0.sceneDraft.callTimeISO = iso }

        case ("scene-pickups", .multiDate(let dates)):
            stateBox.mutate { $0.sceneDraft.pickupDates = dates }

        case ("scene-tint", .color(let cssColor)):
            let sanitized = SlateCatalog.sanitizedHex(cssColor)
            stateBox.mutate { $0.sceneDraft.gradeTintHex = sanitized }
            // Update selection incrementally so dragging inside the native ColorPicker never tears down the picker.
            if let op = attributeUpdateOp(
                elementID: "scene-tint",
                name: "selection",
                value: sanitized,
                tabID: tabID,
                session: session
            ) {
                ops.append(op)
            }

        case ("scene-scout", .files(let fileIDs)):
            stateBox.mutate { $0.sceneDraft.scoutPhotoCount = fileIDs.count }
            if let scoutNode = elementNode(withElementID: "scene-scout", tabID: tabID, session: session),
               let textNode = Self.firstTextDescendant(in: scoutNode) {
                ops.append(.setText(nodeID: textNode.id, text: "Attach Location Still (\(fileIDs.count) attached)"))
            }

        // MARK: Script Notes Dirty Tracking
        case ("script-notes-editor", .text(let value, _, _)):
            stateBox.mutate { state in
                state.sceneDraft.directorNotes = value
                state.sceneDraft.isScriptNoteDirty = true
            }
            host.runScript("addEventListener", ["beforeunload", "preventDefault"], in: tabID)
            if let op = textUpdateOp(
                elementID: "script-notes-status",
                text: "Unsaved revisions — navigating away will ask before leaving this page.",
                tabID: tabID,
                session: session
            ) {
                ops.append(op)
            }

        // MARK: On Set Focus Dial Fallback
        case ("watch-focus-dial", .numeric(let value, _, _, _)):
            await applyWatchFocus(value, tabID: tabID, session: session)
            return

        default:
            return
        }

        guard !ops.isEmpty else { return }
        _ = await emitAndMeasureOps(ops, tabID: tabID, session: session)
    }

    private func handleCustomEvent(
        element: FyreNode,
        elementID: String,
        name: String,
        detailJSON: String?,
        tabID: FyreTabID,
        session: FyreTabSession
    ) async {
        // Sync unidirectional boolean presentation dismissals/changes (inspector, findNavigator).
        if name == "dismiss" || name == "change",
           let detail = Self.parseJSONObject(detailJSON),
           let attribute = detail["attribute"] as? String {
            let boolValue = detail["value"] as? Bool ?? (name != "dismiss")
            if attribute == "showShotInspector" || attribute == "showInspector" {
                stateBox.mutate { $0.showShotInspector = boolValue }
                _ = await emitAndMeasureOps(
                    [.setAttribute(nodeID: element.id, name: attribute, value: boolValue ? "true" : "false")],
                    tabID: tabID,
                    session: session
                )
                return
            }
            if attribute == "showFind" || attribute == "showFindNavigator" || attribute == "findPresented" || attribute == "isFindPresented" {
                stateBox.mutate { $0.sceneDraft.showFindNavigator = boolValue }
                _ = await emitAndMeasureOps(
                    [.setAttribute(nodeID: element.id, name: attribute, value: boolValue ? "true" : "false")],
                    tabID: tabID,
                    session: session
                )
                return
            }
        }

        switch (elementID, name) {
        case ("paste-script-btn", "paste"):
            let snippet = Self.pastedSummary(detailJSON)
            stateBox.mutate { $0.pastedScriptSnippet = snippet }
            if let op = textUpdateOp(
                elementID: "pasted-script-preview",
                text: snippet,
                tabID: tabID,
                session: session
            ) {
                _ = await emitAndMeasureOps([op], tabID: tabID, session: session)
            } else {
                await reloadSession(tabID: tabID)
            }

        case ("prod-script-sides", "scriptDrop"):
            let dropped = Self.droppedSummary(detailJSON)
            stateBox.mutate { $0.pastedScriptSnippet = dropped }
            if let op = textUpdateOp(
                elementID: "pasted-script-preview",
                text: dropped,
                tabID: tabID,
                session: session
            ) {
                _ = await emitAndMeasureOps([op], tabID: tabID, session: session)
            } else {
                await reloadSession(tabID: tabID)
            }

        case ("schedule-table", "change"):
            guard let detail = Self.parseJSONObject(detailJSON),
                  let selected = detail["value"] as? String,
                  SlateCatalog.schedule.contains(where: { $0.id == selected }) else {
                return
            }
            let didChange = stateBox.mutate { state -> Bool in
                guard state.selectedScheduleID != selected else { return false }
                state.selectedScheduleID = selected
                return true
            }
            if didChange {
                await reloadSession(tabID: tabID)
            }

        case (let id, "delete") where id == "storyboard-list" || id.hasPrefix("storyboard-"):
            guard let detail = Self.parseJSONObject(detailJSON),
                  let rawIndices = detail["indices"] as? [Int] else {
                return
            }
            let didDelete = stateBox.mutate { state -> Bool in
                let valid = Set(rawIndices.filter { $0 >= 0 && $0 < state.storyboard.count }).sorted(by: >)
                guard !valid.isEmpty else { return false }
                for index in valid {
                    state.storyboard.remove(at: index)
                }
                return true
            }
            if didDelete {
                await reloadSession(tabID: tabID)
            }

        case (let id, "move") where id == "storyboard-list" || id.hasPrefix("storyboard-"):
            guard let detail = Self.parseJSONObject(detailJSON),
                  let rawOffsets = detail["fromOffsets"] as? [Int],
                  let toOffset = detail["toOffset"] as? Int else {
                return
            }
            let didMove = stateBox.mutate { state -> Bool in
                let validOffsets = rawOffsets.filter { $0 >= 0 && $0 < state.storyboard.count }
                guard !validOffsets.isEmpty else { return false }
                let clampedDestination = min(max(toOffset, 0), state.storyboard.count)
                let moving = validOffsets.sorted().map { state.storyboard[$0] }
                let removedBefore = validOffsets.filter { $0 < clampedDestination }.count
                for index in Set(validOffsets).sorted(by: >) {
                    state.storyboard.remove(at: index)
                }
                let insertAt = min(max(clampedDestination - removedBefore, 0), state.storyboard.count)
                state.storyboard.insert(contentsOf: moving, at: insertAt)
                return true
            }
            if didMove {
                await reloadSession(tabID: tabID)
            }

        case ("archive-search-list", "input"), ("archive-search-list", "change"):
            guard let detail = Self.parseJSONObject(detailJSON),
                  let value = detail["value"] as? String else {
                return
            }
            let attribute = (detail["attribute"] as? String ?? "").lowercased()
            let didChange = stateBox.mutate { state -> Bool in
                if attribute.contains("scope") {
                    guard state.archiveScope != value else { return false }
                    state.archiveScope = value
                    return true
                }
                guard state.archiveQuery != value else { return false }
                state.archiveQuery = value
                return true
            }
            if didChange {
                await reloadSession(tabID: tabID)
            }

        case ("archive-search-list", "dismiss"):
            let didClear = stateBox.mutate { state -> Bool in
                guard !state.archiveQuery.isEmpty else { return false }
                state.archiveQuery = ""
                return true
            }
            if didClear {
                await reloadSession(tabID: tabID)
            }

        case ("scene-form", "reset"):
            stateBox.mutate { state in
                state.sceneDraft = SlateSceneDraft()
            }
            await reloadSession(tabID: tabID)

        case ("scene-scout", "change"):
            if let detail = Self.parseJSONObject(detailJSON),
               let files = detail["files"] as? [Any] {
                stateBox.mutate { $0.sceneDraft.scoutPhotoCount = files.count }
            }

        case ("script-notes-editor", "input"):
            let textValue = Self.parseJSONObject(detailJSON)?["value"] as? String
            stateBox.mutate { state in
                if let textValue {
                    state.sceneDraft.directorNotes = textValue
                }
                state.sceneDraft.isScriptNoteDirty = true
            }
            host.runScript("addEventListener", ["beforeunload", "preventDefault"], in: tabID)

        case ("watch-focus-dial", "change"):
            guard let detail = Self.parseJSONObject(detailJSON) else { return }
            let parsed: Double?
            if let num = detail["value"] as? Double {
                parsed = num
            } else if let str = detail["value"] as? String {
                parsed = Double(str)
            } else {
                parsed = nil
            }
            guard let value = parsed, value.isFinite else { return }
            await applyWatchFocus(value, tabID: tabID, session: session)

        default:
            break
        }
    }

    // MARK: - Feature Action Helpers

    private func switchTheme(_ theme: SlateTheme, tabID: FyreTabID) async {
        selectedTheme = theme
        stateBox.mutate { $0.theme = theme }
        await reloadSession(tabID: tabID)
    }

    private func switchMacSidebarSection(
        _ section: SlateSection,
        tabID: FyreTabID,
        session: FyreTabSession
    ) async {
        if section != .onSet && isOnSetOffline {
            setOnSetOffline(false)
        }
        selectedRoute = section
        stateBox.mutate { $0.activeSection = section }
        if session.url?.path == "/" {
            await reloadSession(tabID: tabID)
        } else {
            session.navigate(to: SlateCatalog.url(path: "/"))
        }
    }

    private func setArchiveScope(_ scope: String, tabID: FyreTabID) async {
        let didChange = stateBox.mutate { state -> Bool in
            guard state.archiveScope != scope else { return false }
            state.archiveScope = scope
            return true
        }
        guard didChange else { return }
        await reloadSession(tabID: tabID)
    }

    private func syncBooleanAttribute(
        names: [String],
        value: Bool,
        tabID: FyreTabID,
        session: FyreTabSession
    ) async {
        if let root = session.store.root {
            let matching = Self.findElements(in: root) { node in
                names.contains(where: { node.attributes[$0] != nil })
            }
            let ops = matching.compactMap { node -> RenderOp? in
                guard let attr = names.first(where: { node.attributes[$0] != nil }) else { return nil }
                return .setAttribute(nodeID: node.id, name: attr, value: value ? "true" : "false")
            }
            if !ops.isEmpty {
                _ = await emitAndMeasureOps(ops, tabID: tabID, session: session)
                return
            }
        }
        await reloadSession(tabID: tabID)
    }

    private func runArchiveSyncBurst(tabID: FyreTabID, session: FyreTabSession) async {
        archiveSyncTask?.cancel()
        let syncCount = stateBox.mutate { state -> Int in
            state.archiveSyncCount += 1
            return state.archiveSyncCount
        }

        let burstTask = Task { @MainActor [weak self] in
            guard let self else { return }
            guard let root = session.store.root else { return }

            let statusNodes = Self.findElements(in: root) { node in
                guard let id = node.explicitID ?? node.attributes["id"] else { return false }
                return id.hasPrefix("archive-status-")
            }
            let readoutNode = self.elementNode(
                withElementID: "archive-latency-readout",
                tabID: tabID,
                session: session
            )

            guard readoutNode != nil || !statusNodes.isEmpty else {
                self.stateBox.mutate { $0.archiveLastLatencyMs = 0.0 }
                await self.reloadSession(tabID: tabID)
                return
            }

            let burstSteps = 10
            var totalLatencyMs: Double = 0
            var completedSteps = 0

            for step in 1...burstSteps {
                guard !Task.isCancelled, self.engine.session(for: tabID) === session else { return }
                var ops: [RenderOp] = []
                if let readoutNode {
                    ops.append(
                        Self.textUpdateOp(
                            for: readoutNode,
                            text: "Sync #\(syncCount) · pass \(step)/\(burstSteps)..."
                        )
                    )
                }
                for (idx, statusNode) in statusNodes.prefix(20).enumerated() {
                    let checksum = (syncCount * 37 + step * 13 + idx) % 1000
                    ops.append(
                        Self.textUpdateOp(
                            for: statusNode,
                            text: String(format: "SYNC #%d · %03d", syncCount, checksum)
                        )
                    )
                }
                if let latency = await self.emitAndMeasureOps(ops, tabID: tabID, session: session) {
                    totalLatencyMs += latency
                    completedSteps += 1
                }
            }

            guard !Task.isCancelled, self.engine.session(for: tabID) === session else { return }
            let averageMs = completedSteps > 0 ? totalLatencyMs / Double(completedSteps) : 0.0
            self.stateBox.mutate { $0.archiveLastLatencyMs = averageMs }
            if let readoutNode {
                let finalText = String(format: "Sync #%d · %.2f ms RenderOp commit", syncCount, averageMs)
                let finalOp = Self.textUpdateOp(for: readoutNode, text: finalText)
                _ = await self.emitAndMeasureOps([finalOp], tabID: tabID, session: session)
            }
        }

        archiveSyncTask = burstTask
        await burstTask.value
    }

    private func triggerCueClap(tabID: FyreTabID, session: FyreTabSession) async {
        let (sceneCode, takeNumber, triggerCount) = stateBox.mutate { state -> (String, Int, Int) in
            state.cueTakeNumber += 1
            state.cueTriggerCount += 1
            return (state.sceneDraft.sceneCode, state.cueTakeNumber, state.cueTriggerCount)
        }

        let takeFormatted = String(format: "%02d", takeNumber)
        let nextTakeFormatted = String(format: "%02d", takeNumber + 1)
        var ops: [RenderOp] = []

        if let onsetNode = elementNode(withElementID: "onset-take-readout", tabID: tabID, session: session) {
            ops.append(Self.textUpdateOp(for: onsetNode, text: "\(sceneCode) · Take \(takeFormatted)"))
            ops.append(.setAttribute(nodeID: onsetNode.id, name: "cueTick", value: "\(triggerCount)"))
        }

        if let watchNode = elementNode(withElementID: "watch-take-readout", tabID: tabID, session: session) {
            ops.append(Self.textUpdateOp(for: watchNode, text: "Take \(takeFormatted)"))
        }

        if let clapButton = elementNode(withElementID: "btn-cue-clap", tabID: tabID, session: session) {
            ops.append(.setAttribute(nodeID: clapButton.id, name: "cueTick", value: "\(triggerCount)"))
            if let textNode = Self.firstTextDescendant(in: clapButton) {
                ops.append(.setText(nodeID: textNode.id, text: "Clap Take \(nextTakeFormatted)"))
            }
        }

        if !ops.isEmpty {
            _ = await emitAndMeasureOps(ops, animation: ".snappy", tabID: tabID, session: session)
        } else {
            await reloadSession(tabID: tabID)
        }
    }

    private func applyWatchFocus(
        _ value: Double,
        tabID: FyreTabID,
        session: FyreTabSession
    ) async {
        let clamped = min(max(value, 0.4), 12.0)
        stateBox.mutate { $0.watchFocusMeters = clamped }

        let formattedNumber = String(format: "%.1f", clamped)
        let formattedLabel = "\(formattedNumber)m"
        var ops: [RenderOp] = []

        if let dialNode = elementNode(withElementID: "watch-focus-dial", tabID: tabID, session: session) {
            if dialNode.attributes["focusMeters"] != nil {
                ops.append(.setAttribute(nodeID: dialNode.id, name: "focusMeters", value: formattedNumber))
            } else if dialNode.attributes["crownValue"] != nil {
                ops.append(.setAttribute(nodeID: dialNode.id, name: "crownValue", value: formattedNumber))
            } else if dialNode.attributes["value"] != nil {
                ops.append(.setAttribute(nodeID: dialNode.id, name: "value", value: formattedNumber))
            }
        }

        if let op = textUpdateOp(elementID: "watch-focus-readout", text: formattedLabel, tabID: tabID, session: session) {
            ops.append(op)
        }

        if !ops.isEmpty {
            _ = await emitAndMeasureOps(ops, tabID: tabID, session: session)
        } else {
            await reloadSession(tabID: tabID)
        }
    }

    private func handleDialogResponse(requestID: UInt64, response: FyreDialogResponse) async {
        guard let pending = pendingDialogTabs.removeValue(forKey: requestID),
              let session = engine.session(for: pending.tabID),
              session.store.root != nil else {
            return
        }

        let notice: String
        switch response {
        case .accepted:
            notice = pending.isBookingConfirmation
                ? "Confirmed screening pass for \(pending.filmTitle)."
                : "Acknowledged screening notice for \(pending.filmTitle)."
        case .dismissed:
            notice = "Dismissed screening dialog for \(pending.filmTitle)."
        }

        stateBox.mutate { $0.lastScreeningNotice = notice }

        if let op = textUpdateOp(
            elementID: "screening-notice-readout",
            text: notice,
            tabID: session.id,
            session: session
        ) {
            _ = await emitAndMeasureOps([op], tabID: session.id, session: session)
        } else {
            await reloadSession(tabID: session.id)
        }
    }

    /// Reloads the active tab only when layout-driving profile traits (`target`,
    /// `horizontalSizeClass`, `spatial`) change or when `/on-set` is displaying live
    /// `Accept` telemetry. Dynamic Type, Dark Mode, and contrast update natively in place
    /// via SwiftUI and VSS without resetting active forms or focus.
    private func handleClientProfileUpdated(tabID: FyreTabID) async {
        guard let session = engine.session(for: tabID), session === activeSession else { return }
        let currentProfile = session.clientProfile
        let currentHeader = FyreAcceptHeader(currentProfile).rawHeader
        let renderedHeader = lastRenderedAcceptHeader ?? host.lastRequestAcceptHeader(for: tabID)
        guard let renderedHeader, renderedHeader != currentHeader else {
            lastRenderedAcceptHeader = currentHeader
            return
        }
        lastRenderedAcceptHeader = currentHeader
        let renderedProfile = FyreAcceptHeader.parse(renderedHeader, fallbackProfile: currentProfile)?.profile
        let layoutChanged = renderedProfile?.target != currentProfile.target
            || renderedProfile?.horizontalSizeClass != currentProfile.horizontalSizeClass
            || renderedProfile?.spatial != currentProfile.spatial
        guard layoutChanged || selectedRoute == .onSet else {
            return
        }
        await reloadSession(tabID: tabID)
    }

    // MARK: - Commit-to-Apply Helpers

    private func emitAndMeasureOps(
        _ ops: [RenderOp],
        animation: String? = nil,
        tabID: FyreTabID,
        session: FyreTabSession
    ) async -> Double? {
        let startNanos = DispatchTime.now().uptimeNanoseconds
        let commit = host.emitOps(tabID: tabID, ops: ops, animation: animation)
        let applied = await waitUntilApplied(sequence: commit.sequence, in: session, tabID: tabID)
        let endNanos = DispatchTime.now().uptimeNanoseconds
        let latencyMs = Double(endNanos &- startNanos) / 1_000_000.0
        if applied {
            latestCommitLatencyMs = latencyMs
            return latencyMs
        }
        return nil
    }

    private func waitUntilApplied(
        sequence targetSequence: UInt64,
        in session: FyreTabSession,
        tabID: FyreTabID
    ) async -> Bool {
        guard targetSequence > 0 else { return false }
        let deadline = ContinuousClock.now.advanced(by: Self.commitWaitTimeout)

        while session.store.lastSequence < targetSequence {
            if Task.isCancelled || engine.session(for: tabID) !== session {
                return false
            }
            let remaining = deadline - ContinuousClock.now
            if remaining <= .zero {
                return false
            }
            await waitForSequenceChange(
                in: session,
                targetSequence: targetSequence,
                timeout: min(remaining, Self.commitWaitSliceTimeout)
            )
        }
        return true
    }

    private func waitForSequenceChange(
        in session: FyreTabSession,
        targetSequence: UInt64,
        timeout: Duration
    ) async {
        let signal = SignalContinuation()
        let observed = withObservationTracking {
            session.store.lastSequence
        } onChange: {
            signal.resume()
        }
        if observed >= targetSequence {
            return
        }

        let timeoutTask = Task {
            try? await Task.sleep(for: timeout)
            signal.resume()
        }
        defer { timeoutTask.cancel() }

        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                signal.install(continuation)
            }
        } onCancel: {
            signal.resume()
        }
    }

    private func allocateDialogID() -> UInt64 {
        let id = nextDialogID
        nextDialogID &+= 1
        return id
    }

    private static func parseJSONObject(_ raw: String?) -> [String: Any]? {
        guard let raw,
              let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }

    private static func firstTextDescendant(in root: FyreNode) -> FyreNode? {
        var stack: [FyreNode] = [root]
        while let current = stack.popLast() {
            if current.kind == .text {
                return current
            }
            for child in current.children.reversed() {
                stack.append(child)
            }
        }
        return nil
    }

    private static func pastedSummary(_ detailJSON: String?) -> String {
        guard let detail = parseJSONObject(detailJSON),
              let text = (detail["text"] as? [String])?.first,
              !text.isEmpty else {
            return "Clipboard contained no text."
        }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(120))
    }

    private static func droppedSummary(_ detailJSON: String?) -> String {
        guard let detail = parseJSONObject(detailJSON) else {
            return "Dropped script side onto production desk."
        }
        if let items = detail["items"] as? [String], let first = items.first, !first.isEmpty {
            return "Dropped: \(first.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))"
        }
        if let texts = detail["text"] as? [String], let first = texts.first, !first.isEmpty {
            return "Dropped: \(first.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))"
        }
        if let value = detail["value"] as? String, !value.isEmpty {
            return "Dropped: \(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))"
        }
        return "Dropped script side onto production desk."
    }

    private static func stageRigDescription(for elementID: String) -> String {
        switch elementID {
        case "stage-rig-camera":
            return "Camera Dolly A · 40mm Anamorphic"
        case "stage-rig-light":
            return "Skypanel S60 Key · 4200K"
        case "stage-rig-mark-a":
            return "Mark A · Maren Pier Entrance"
        case "stage-rig-mark-b":
            return "Mark B · Lantern Counter-Shot"
        default:
            return elementID
        }
    }
}
