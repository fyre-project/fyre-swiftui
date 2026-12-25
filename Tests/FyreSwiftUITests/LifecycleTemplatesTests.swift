import Foundation
import SwiftUI
import Synchronization
import Testing
#if canImport(CoreText)
import CoreText
#endif
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

// MARK: - Deterministic Test Doubles

/// Deterministic test double for ``FyreReachabilityProviding`` so offline/online transitions
/// never depend on live OS network state.
private final class LifecycleMockReachabilityProvider: FyreReachabilityProviding, Sendable {
    private struct State: Sendable {
        var onUpdate: (@Sendable (FyreReachabilitySnapshot) -> Void)?
        var startCount: Int = 0
        var stopCount: Int = 0
        var isRunning: Bool = false
    }

    private let state = Mutex(State())

    var startCount: Int {
        state.withLock { $0.startCount }
    }

    var isRunning: Bool {
        state.withLock { $0.isRunning }
    }

    func start(onUpdate: @escaping @Sendable (FyreReachabilitySnapshot) -> Void) {
        state.withLock { state in
            state.startCount += 1
            state.isRunning = true
            state.onUpdate = onUpdate
        }
    }

    func stop() {
        state.withLock { state in
            state.stopCount += 1
            state.isRunning = false
            state.onUpdate = nil
        }
    }

    func emit(_ snapshot: FyreReachabilitySnapshot) {
        let callback = state.withLock { $0.onUpdate }
        callback?(snapshot)
    }
}

/// Deterministic mock font fetcher so `<head><FontFace src="https://..."/></head>` tests never
/// perform live network I/O while still verifying exact fetch dispatch and deduplication.
private final class LifecycleMockFontFetcher: FyreFontResourceFetcher, Sendable {
    private struct State: Sendable {
        var responses: [URL: Result<FyreFontFetchResponse, any Error>] = [:]
        var fetchCounts: [URL: Int] = [:]
    }

    private let state = Mutex(State())

    init(responses: [URL: Result<FyreFontFetchResponse, any Error>] = [:]) {
        state.withLock { $0.responses = responses }
    }

    func fetchCount(for url: URL) -> Int {
        state.withLock { $0.fetchCounts[url] ?? 0 }
    }

    func fetchFontData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreFontFetchResponse {
        let responseResult: Result<FyreFontFetchResponse, any Error>? = state.withLock { state in
            state.fetchCounts[url, default: 0] += 1
            return state.responses[url]
        }
        guard let responseResult else {
            throw FyreFontRegistrationError.invalidHTTPStatus(404)
        }
        let response = try responseResult.get()
        if response.data.count > maxBytes {
            throw FyreFontRegistrationError.dataTooLarge(limitBytes: maxBytes)
        }
        return response
    }
}

private extension FyreLifecycleTemplate {
    /// All texts on the screen.
    var text: String {
        var texts: [String] = []
        var nodes = [subtree]
        while let node = nodes.popLast() {
            texts.append(node.textValue)
            nodes += node.children.reversed()
        }
        return texts.joined(separator: "\n")
    }
}

// MARK: - Lifecycle Templates & PWA Offline UX Test Suite

@Suite("VML §3.1/§3.3 Lifecycle Templates, 4-Tier Cascade & PWA Offline UX", .oneAtATime)
struct LifecycleTemplatesTests {
    // MARK: - Shared Helpers

    private static let bundledLifecycleVML = """
    <!doctype swiftui+vml>
    <vml>
      <head>
        <VStack template="launch">
          <Text>Bundled Launch</Text>
        </VStack>
        <VStack template="connecting">
          <Text>Bundled Connecting</Text>
        </VStack>
        <VStack template="disconnected">
          <Text>Bundled Offline</Text>
          <Button action="retry">Retry</Button>
        </VStack>
        <VStack template="error">
          <Text context="errorMessage">Bundled Error Fallback</Text>
          <Button action="retry">Retry</Button>
        </VStack>
      </head>
    </vml>
    """

    @MainActor
    private static func makeBundledTemplateSet() throws -> FyreLifecycleTemplateSet {
        try screens(in: bundledLifecycleVML)
    }

    /// The screens that an app brings along in `vml`.
    @MainActor
    private static func screens(in vml: String) throws -> FyreLifecycleTemplateSet {
        try FyreLifecycleTemplateSet(vml: vml, host: ProgrammaticMockHost(), registry: .standard())
    }

    /// A screen as it is written in a file.
    private static func savedScreen(text: String) -> String {
        #"{"presentation": "automatic", "nodes": [{"kind": 1, "tagName": "Text", "childCount": 1}, {"kind": 2, "text": "\#(text)"}]}"#
    }

    private static func makeIsolatedTempDirectory(label: String = "lifecycle") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fyre-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func loadSystemFontSample() -> Data? {
        #if canImport(CoreText)
        let candidates = ["Helvetica", "HelveticaNeue", "Arial", "Menlo", "Courier"]
        for name in candidates {
            let ctFont = CTFontCreateWithName(name as CFString, 16, nil)
            if let fontURL = CTFontCopyAttribute(ctFont, kCTFontURLAttribute) as? URL,
               fontURL.isFileURL,
               let data = try? Data(contentsOf: fontURL),
               !data.isEmpty
            {
                return data
            }
        }
        #endif
        return nil
    }

    private static func collectTextValues(in subtree: FyreSubtreeNode) -> [String] {
        var result: [String] = []
        var stack: [FyreSubtreeNode] = [subtree]
        while let node = stack.popLast() {
            if node.kind == .text, !node.textValue.isEmpty {
                result.append(node.textValue)
            }
            for child in node.children.reversed() {
                stack.append(child)
            }
        }
        return result
    }

    @MainActor
    private static func collectTextValues(in root: FyreNode?) -> [String] {
        guard let root else { return [] }
        var result: [String] = []
        var stack: [FyreNode] = [root]
        while let node = stack.popLast() {
            if node.kind == .text, !node.textValue.isEmpty {
                result.append(node.textValue)
            }
            for child in node.children.reversed() {
                stack.append(child)
            }
        }
        return result
    }

    private static func findSubtreeNode(
        in root: FyreSubtreeNode,
        where predicate: (FyreSubtreeNode) -> Bool
    ) -> FyreSubtreeNode? {
        var stack: [FyreSubtreeNode] = [root]
        while let node = stack.popLast() {
            if predicate(node) {
                return node
            }
            for child in node.children.reversed() {
                stack.append(child)
            }
        }
        return nil
    }

    private static func collectAllNodeIDs(in root: FyreSubtreeNode) -> [FyreNodeID] {
        var ids: [FyreNodeID] = []
        var stack: [FyreSubtreeNode] = [root]
        while let node = stack.popLast() {
            ids.append(node.id)
            for child in node.children.reversed() {
                stack.append(child)
            }
        }
        return ids
    }

    @MainActor
    private static func findLiveNode(
        in root: FyreNode?,
        where predicate: (FyreNode) -> Bool
    ) -> FyreNode? {
        guard let root else { return nil }
        var stack: [FyreNode] = [root]
        while let node = stack.popLast() {
            if predicate(node) {
                return node
            }
            for child in node.children.reversed() {
                stack.append(child)
            }
        }
        return nil
    }

    @MainActor
    private static func collectLiveNodeIDs(in root: FyreNode) -> [FyreNodeID] {
        var ids: [FyreNodeID] = []
        var stack: [FyreNode] = [root]
        while let node = stack.popLast() {
            ids.append(node.id)
            for child in node.children.reversed() {
                stack.append(child)
            }
        }
        return ids
    }

    /// A lifecycle template that covers the whole view.
    @MainActor
    private static func fullScreen(spacing: CGFloat? = nil, @ViewBuilder content: () -> some View) -> some View {
        SwiftUI.VStack(spacing: spacing, content: content)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background)
    }

    /// A lifecycle template that lies over the top of the page.
    @MainActor
    private static func banner(@ViewBuilder content: () -> some View) -> some View {
        SwiftUI.VStack(content: content)
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .frame(maxWidth: .infinity, alignment: .top)
    }

    /// Removes what would make a debug build draw its diagnostics pill over the page.
    @MainActor
    private static func dismissDiagnostics(of session: FyreTabSession) {
        session.clearDiagnostics()
        #if DEBUG
        session.engine.clearConsoleDiagnostics()
        #endif
    }

    // MARK: - The Screens of the App

    @Test("The engine reads the screens that an app brings along, and a mistake in them is reported")
    @MainActor
    func screensOfTheApp() async throws {
        let engine = FyreEngine(host: ProgrammaticMockHost(), bundledTemplates: Self.bundledLifecycleVML)
        let screen = try #require(engine.lifecycleTemplates.template(for: .disconnected, origin: nil))
        #expect(screen.source == .bundled)
        #expect(screen.text.contains("Bundled Offline"))

        let events = await captureDiagnostics {
            let engine = FyreEngine(host: ProgrammaticMockHost(), bundledTemplates: "<Text template=\"error\">Failed")
            #expect(engine.lifecycleTemplates.bundledTemplates.isEmpty)
        }
        #expect(events.map(\.code) == ["FYRE-LIFECYCLE-001"])
    }

    @Test("An app can forget the screens of all sites, but keeps its own")
    @MainActor
    func forgottenScreens() async throws {
        let folder = try Self.makeIsolatedTempDirectory(label: "forgotten")
        defer { try? FileManager.default.removeItem(at: folder) }
        let own = try Self.makeBundledTemplateSet()
        let store = FyreLifecycleTemplateStore(bundledTemplates: own, cacheDirectory: folder)
        let engine = FyreEngine(host: ProgrammaticMockHost(), lifecycleTemplateStore: store)
        let site = "https://app.example"
        store.updateRemoteTemplates(try Self.screens(in: "<Text template=\"error\">Failed</Text>"), forOrigin: site)
        await store.flushPersistence()
        #expect(store.template(for: .error, origin: site)?.source == .liveRemoteHead)

        engine.clearSavedScreens()
        await store.flushPersistence()
        let later = FyreLifecycleTemplateStore(bundledTemplates: own, cacheDirectory: folder)
        for store in [store, later] {
            store.preloadOrigin(site)
            await store.flushPersistence()
            #expect(store.template(for: .error, origin: site)?.source == .bundled)
        }
    }

    // MARK: - 1. Fresh App Store Install, Offline (Tier 3 Bundled Fallback)

    @Test("1. Fresh install offline resolves Tier 3 bundled templates, logs FYRE-NAV-003, and mounts cleanly")
    @MainActor
    func freshInstallOfflineUsesBundledFallbackAndLogsFYRENAV003() async throws {
        let tempDir = try Self.makeIsolatedTempDirectory(label: "tier3-bundled")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bundledSet = try Self.makeBundledTemplateSet()
        #expect(bundledSet[.launch]?.source == .bundled)
        #expect(bundledSet[.connecting]?.source == .bundled)
        #expect(bundledSet[.disconnected]?.source == .bundled)
        #expect(bundledSet[.error]?.source == .bundled)

        let store = FyreLifecycleTemplateStore(
            bundledTemplates: bundledSet,
            cacheDirectory: tempDir
        )
        let host = LocalVMLMockHost()
        host.setSimulatedOffline(true)

        let engine = FyreEngine(host: host, lifecycleTemplateStore: store)
        let uncachedURL = try #require(URL(string: "https://fresh.example.com/welcome"))
        let origin = try #require(FyreLifecycleTemplateStore.originKey(for: uncachedURL))
        #expect(origin == "https://fresh.example.com")

        // Tier 3 bundled fallback resolves before any network or disk cache exists. A tab has the screens of its site
        // read first.
        store.preloadOrigin(origin)
        await store.flushPersistence()
        let resolvedLaunch = try #require(engine.lifecycleTemplates.template(for: .launch, origin: origin))
        let resolvedDisconnected = try #require(engine.lifecycleTemplates.template(for: .disconnected, origin: origin))
        #expect(resolvedLaunch.source == .bundled)
        #expect(resolvedDisconnected.source == .bundled)
        #expect(resolvedLaunch.text.contains("Bundled Launch"))
        #expect(resolvedDisconnected.text.contains("Bundled Offline"))

        var observedDiagnostics: [FyreDiagnosticEvent] = []
        let diagToken = FyreDiagnostics.addObserver { observedDiagnostics.append($0) }
        defer { FyreDiagnostics.removeObserver(diagToken) }

        let session = try await engine.openTab(url: uncachedURL)

        let failedOffline = await waitUntil {
            session.lastNavigationFailure?.isOffline == true
        }
        #expect(failedOffline == true)
        #expect(session.hasRenderedBody == false)
        #expect(session.activeOrigin == origin)
        #expect(session.lastFailedNavigationURL == uncachedURL)
        #expect(session.lastNavigationFailure?.isOffline == true)
        if case let .disconnected(reason) = session.connectionState {
            #expect(reason?.isEmpty == false)
        } else {
            Issue.record("Expected .disconnected(reason:), got \(session.connectionState)")
        }

        // FYRE-NAV-003 diagnostic must be recorded on both the session and FyreDiagnostics.
        #expect(session.debugDiagnostics.contains { $0.code == "FYRE-NAV-003" })
        #expect(observedDiagnostics.contains { $0.code == "FYRE-NAV-003" })

        // The template on its own and FyreView(session:) both show the bundled offline screen.
        let templateView = FyreLifecycleTemplateView(
            template: resolvedDisconnected,
            engine: engine,
            session: session,
            hasRenderedBody: false,
            context: FyreLifecycleRenderContext(
                errorMessage: session.lastNavigationFailure?.message,
                statusCode: session.lastNavigationFailure?.statusCode,
                url: uncachedURL
            ),
            onAction: { _ in }
        )
        let size = CGSize(width: 360, height: 240)
        let bundledScreen = Self.fullScreen {
            SwiftUI.Text("Bundled Offline")
            SwiftUI.Button("Retry") {}
        }
        await expectMatch(templateView, size: size) { bundledScreen }
        #expect(session.debugDiagnostics.allSatisfy { $0.code == "FYRE-NAV-003" })
        Self.dismissDiagnostics(of: session)
        await expectMatch(FyreView(session: session), size: size) { bundledScreen }
        #expect(session.debugDiagnostics.isEmpty)

        // Verify Tier 4 built-in fallback (empty bundled templates) also renders cleanly without crashing.
        let emptyStore = FyreLifecycleTemplateStore(
            bundledTemplates: FyreLifecycleTemplateSet(),
            cacheDirectory: nil
        )
        let tier4Host = LocalVMLMockHost()
        tier4Host.setSimulatedOffline(true)
        let tier4Engine = FyreEngine(host: tier4Host, lifecycleTemplateStore: emptyStore)
        #expect(tier4Engine.lifecycleTemplates.template(for: .disconnected, origin: origin) == nil)
        let tier4Session = try await tier4Engine.openTab(url: uncachedURL)
        let tier4FailedOffline = await waitUntil { tier4Session.lastNavigationFailure?.isOffline == true }
        #expect(tier4FailedOffline == true)
        let loadError = try #require(tier4Session.lastNavigationError)
        Self.dismissDiagnostics(of: tier4Session)
        await expectMatch(FyreView(session: tier4Session), size: size) {
            SwiftUI.ContentUnavailableView {
                SwiftUI.Label("Unable to Load Page", systemImage: "wifi.exclamationmark")
            } description: {
                SwiftUI.Text(loadError)
            } actions: {
                SwiftUI.Button("Retry") {}
            }
        }

        await tier4Engine.shutdown()
        await engine.shutdown()
    }

    // MARK: - 2. First Online Connect Overrides Bundled Templates & Extracts <FontFace> + <link rel="stylesheet">

    @Test("2. First online connect overrides bundled templates (Tier 1 live remote head), loads FontFace, and never renders head inline")
    @MainActor
    func firstOnlineConnectOverridesBundledHeadTemplatesAndLoadsFontFace() async throws {
        let tempDir = try Self.makeIsolatedTempDirectory(label: "tier1-live-head")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fontURL = try #require(URL(string: "https://cdn.example.com/head.ttf"))
        let sampleFontData = Self.loadSystemFontSample() ?? Data("dummy".utf8)
        let fontFetcher = LifecycleMockFontFetcher(
            responses: [
                fontURL: .success(
                    FyreFontFetchResponse(data: sampleFontData, statusCode: 200)
                ),
            ]
        )
        let fontRegistry = FyreFontRegistry(fetcher: fontFetcher)

        let bundledSet = try Self.makeBundledTemplateSet()
        let store = FyreLifecycleTemplateStore(
            bundledTemplates: bundledSet,
            cacheDirectory: tempDir
        )
        let host = LocalVMLMockHost()
        host.fontResourceFetcher = fontFetcher

        let homeURL = try #require(URL(string: "https://app.example.com/home"))
        let origin = try #require(FyreLifecycleTemplateStore.originKey(for: homeURL))

        let remoteDocumentVML = """
        <!doctype swiftui+vml>
        <vml>
          <head>
            <link rel="stylesheet" type="text/swiftui+vss" href="/styles/main.vss"/>
            <link rel="stylesheet" type="text/vss" href="/styles/tokens.vss"/>
            <link rel="stylesheet" type="text/jetpack+vss" href="/styles/android-only.vss"/>
            <link rel="alternate stylesheet" href="/styles/alt.vss"/>
            <link rel="manifest" href="/manifest.webmanifest"/>
            <FontFace family="HeadFont" src="https://cdn.example.com/head.ttf"/>
            <VStack template="launch"><Text>Remote Launch Splash</Text></VStack>
            <VStack template="disconnected" presentation="overlay"><Text>Remote Offline Overlay</Text></VStack>
            <VStack template="error" presentation="replace"><Text context="errorMessage">Remote Error Page</Text></VStack>
          </head>
          <body>
            <VStack>
              <Text id="body-greeting">Hello Body</Text>
            </VStack>
          </body>
        </vml>
        """
        host.registerRoute("/home", vml: remoteDocumentVML)

        let engine = FyreEngine(
            host: host,
            fontRegistry: fontRegistry,
            lifecycleTemplateStore: store
        )
        let session = try await engine.openTab(url: homeURL)

        let loaded = await waitUntil {
            session.hasRenderedBody && session.connectionState == .connected
        }
        #expect(loaded == true)
        #expect(session.hasRenderedBody == true)
        #expect(session.connectionState == .connected)
        #expect(session.activeOrigin == origin)

        var rawNextID: FyreNodeID = 1
        let rawDocument = try LocalVMLParser.parse(remoteDocumentVML, manifest: .standard, startingNodeID: &rawNextID)
        let rawStore = FyreNodeStore()
        #expect(rawStore.apply(RenderCommit(tabID: session.id, sequence: 1, ops: [.resetDocument(root: rawDocument)])) == .applied)
        let rawRoot = try #require(rawStore.root)

        // Wait for asynchronous <FontFace> load dispatch against mock fetcher (zero live network).
        let fetchedFont = await waitUntil {
            fontFetcher.fetchCount(for: fontURL) == 1
        }
        #expect(fetchedFont == true)

        // Tier 1 live remote <head> overrides bundled templates with exact presentation attributes.
        let liveLaunch = try #require(engine.lifecycleTemplates.template(for: .launch, origin: origin))
        let liveDisconnected = try #require(engine.lifecycleTemplates.template(for: .disconnected, origin: origin))
        let liveError = try #require(engine.lifecycleTemplates.template(for: .error, origin: origin))
        let unchangedConnecting = try #require(engine.lifecycleTemplates.template(for: .connecting, origin: origin))

        #expect(liveLaunch.source == .liveRemoteHead)
        #expect(liveLaunch.presentation == .automatic)
        #expect(liveLaunch.text.contains("Remote Launch Splash"))
        #expect(liveLaunch.subtree.attributes["template"] == nil)

        #expect(liveDisconnected.source == .liveRemoteHead)
        #expect(liveDisconnected.presentation == .overlay)
        #expect(liveDisconnected.text.contains("Remote Offline Overlay"))

        #expect(liveError.source == .liveRemoteHead)
        #expect(liveError.presentation == .replace)
        #expect(liveError.text.contains("Remote Error Page"))

        // Non-overridden kinds remain on Tier 3 bundled fallback.
        #expect(unchangedConnecting.source == .bundled)

        // Verify <head> is NOT rendered inline in NodeView: renders cleanly with zero diagnostics.
        await expectMatch(FyreView(session: session), size: CGSize(width: 400, height: 300)) {
            SwiftUI.VStack {
                SwiftUI.Text("Hello Body")
            }
        }
        #expect(session.debugDiagnostics.isEmpty)

        // On macOS, also mount in NSHostingView and verify zero <head> nodes are ever tracked
        // in session.geometry while <body>'s Text node IS rendered and tracked.
        #if os(macOS)
        do {
            let liveRoot = try #require(session.store.root)
            #expect(Self.findLiveNode(in: liveRoot) { $0.kind == .element && $0.tagName == "head" } == nil)
            let bodyTextNode = try #require(Self.findLiveNode(in: liveRoot) { $0.explicitID == "body-greeting" })
            let headDescendantIDs: [FyreNodeID] = Self.findLiveNode(in: rawRoot) { $0.kind == .element && $0.tagName == "head" }
                .map { Self.collectLiveNodeIDs(in: $0) } ?? []

            let window = HostedWindow(
                FyreView(session: session).frame(width: 400, height: 300),
                size: CGSize(width: 400, height: 300)
            )
            defer { window.close() }

            session.receiveMeasurementRequest(.untilStopped)
            let bodyTracked = await waitUntil { session.geometry.layoutBox(for: bodyTextNode.id) != nil }
            #expect(bodyTracked == true)
            for headID in headDescendantIDs {
                #expect(session.geometry.layoutBox(for: headID) == nil)
            }
            #expect(session.debugDiagnostics.isEmpty)
        }
        #endif

        await engine.lifecycleTemplates.flushPersistence()
        await engine.shutdown()
    }

    // MARK: - 3. Strict VML §3.3.1 <head>-Only Scoping

    @Test("3. Strict VML §3.3.1 head-only scoping ignores template attributes in body and nested head descendants")
    @MainActor
    func strictHeadOnlyScopingIgnoresBodyTemplateSlots() async throws {
        let tempDir = try Self.makeIsolatedTempDirectory(label: "head-only-scoping")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bundledSet = try Self.makeBundledTemplateSet()
        let store = FyreLifecycleTemplateStore(
            bundledTemplates: bundledSet,
            cacheDirectory: tempDir
        )
        let host = LocalVMLMockHost()

        let bodySlotVML = """
        <!doctype swiftui+vml>
        <vml>
          <head></head>
          <body>
            <VStack>
              <Text template="error">Body Slot Only</Text>
              <Text template="disconnected">Not Lifecycle</Text>
            </VStack>
          </body>
        </vml>
        """
        host.registerRoute("/slots", vml: bodySlotVML)

        // Direct VML initializer with <vml><head></head><body>...</body></vml> must extract zero lifecycle templates.
        let parsedBodySlotSet = try Self.screens(in: bodySlotVML)
        #expect(parsedBodySlotSet.isEmpty == true)

        // Document with <vml> and no <head> must also extract zero lifecycle templates.
        let noHeadVML = """
        <vml>
          <body>
            <VStack template="error"><Text>No Head Element</Text></VStack>
          </body>
        </vml>
        """
        let parsedNoHeadSet = try Self.screens(in: noHeadVML)
        #expect(parsedNoHeadSet.isEmpty == true)

        // Nested grandchildren inside <head> (not direct children of <head>) must be ignored per §3.3.1.
        let nestedHeadVML = """
        <vml>
          <head>
            <VStack>
              <Text template="error">Nested Not Direct Child</Text>
              <Text template="disconnected">Nested Disconnected</Text>
            </VStack>
          </head>
          <body><Text>Body Content</Text></body>
        </vml>
        """
        let parsedNestedHeadSet = try Self.screens(in: nestedHeadVML)
        #expect(parsedNestedHeadSet.isEmpty == true)

        // Live session serving bodySlotVML must extract empty templates and NEVER override bundled error/disconnected.
        let engine = FyreEngine(host: host, lifecycleTemplateStore: store)
        let slotsURL = try #require(URL(string: "https://slots.example.com/slots"))
        let origin = try #require(FyreLifecycleTemplateStore.originKey(for: slotsURL))

        let session = try await engine.openTab(url: slotsURL)
        let slotsLoaded = await waitUntil { session.hasRenderedBody && session.connectionState == .connected }
        #expect(slotsLoaded == true)
        await store.flushPersistence()

        let errorTemplate = try #require(engine.lifecycleTemplates.template(for: .error, origin: origin))
        let disconnectedTemplate = try #require(engine.lifecycleTemplates.template(for: .disconnected, origin: origin))
        #expect(errorTemplate.source == .bundled)
        #expect(disconnectedTemplate.source == .bundled)
        #expect(errorTemplate.text.contains("Bundled Error Fallback"))
        #expect(disconnectedTemplate.text.contains("Bundled Offline"))

        // The same for nestedHeadVML and noHeadVML.
        host.registerRoute("/nested", vml: nestedHeadVML)
        host.registerRoute("/nohead", vml: noHeadVML)

        session.navigate(to: try #require(URL(string: "https://slots.example.com/nested")))
        let nestedLoaded = await waitUntil {
            Self.collectTextValues(in: session.store.root).contains("Body Content")
        }
        #expect(nestedLoaded == true)
        #expect(engine.lifecycleTemplates.template(for: .error, origin: origin)?.source == .bundled)

        session.navigate(to: try #require(URL(string: "https://slots.example.com/nohead")))
        let noHeadLoaded = await waitUntil {
            Self.collectTextValues(in: session.store.root).contains("No Head Element")
        }
        #expect(noHeadLoaded == true)
        #expect(engine.lifecycleTemplates.template(for: .error, origin: origin)?.source == .bundled)

        await engine.shutdown()
    }

    // MARK: - 4. Disk Persistence Across Relaunch (Tier 2 Cached Remote <head>)

    @Test("4. Disk persistence restores Tier 2 cached remote head across relaunch offline and clearCachedTemplates falls back to bundled")
    @MainActor
    func diskPersistenceRestoresCachedRemoteHeadAcrossRelaunchAndClearsCleanly() async throws {
        let tempDir = try Self.makeIsolatedTempDirectory(label: "tier2-disk-cache")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bundledSet = try Self.makeBundledTemplateSet()
        let homeURL = try #require(URL(string: "https://relaunch.example.com/home"))
        let origin = try #require(FyreLifecycleTemplateStore.originKey(for: homeURL))

        // Launch 1 (Online): receive updated server <head> templates and flush atomic persistence.
        let host1 = LocalVMLMockHost()
        host1.registerRoute(
            "/home",
            vml: """
            <!doctype swiftui+vml>
            <vml>
              <head>
                <VStack template="launch"><Text>Server Updated Launch v2</Text></VStack>
                <VStack template="disconnected" presentation="overlay"><Text>Server Updated Offline v2</Text></VStack>
                <VStack template="error" presentation="replace"><Text context="errorMessage">Server Updated Error v2</Text></VStack>
              </head>
              <body><VStack><Text>Online Home</Text></VStack></body>
            </vml>
            """
        )
        let store1 = FyreLifecycleTemplateStore(
            bundledTemplates: bundledSet,
            cacheDirectory: tempDir
        )
        let engine1 = FyreEngine(host: host1, lifecycleTemplateStore: store1)
        let session1 = try await engine1.openTab(url: homeURL)
        let session1Loaded = await waitUntil { session1.hasRenderedBody && session1.connectionState == .connected }
        #expect(session1Loaded == true)
        #expect(engine1.lifecycleTemplates.template(for: .disconnected, origin: origin)?.source == .liveRemoteHead)

        await engine1.lifecycleTemplates.flushPersistence()

        let expectedCacheFile = FyreLifecycleTemplateStore.cacheFileURL(forOrigin: origin, in: tempDir)
        #expect(FileManager.default.fileExists(atPath: expectedCacheFile.path))

        await engine1.shutdown()

        // Launch 2 (Offline): brand-new FyreEngine on the SAME temp cacheDirectory with old bundled templates.
        let host2 = LocalVMLMockHost()
        host2.setSimulatedOffline(true)
        let store2 = FyreLifecycleTemplateStore(
            bundledTemplates: bundledSet,
            cacheDirectory: tempDir
        )
        let engine2 = FyreEngine(host: host2, lifecycleTemplateStore: store2)

        // BEFORE any network response, Tier 2 disk cache must override old Tier 3 bundled templates.
        engine2.lifecycleTemplates.preloadOrigin(origin)
        await engine2.lifecycleTemplates.flushPersistence()
        let cachedDisconnected = try #require(engine2.lifecycleTemplates.template(for: .disconnected, origin: origin))
        let cachedLaunch = try #require(engine2.lifecycleTemplates.template(for: .launch, origin: origin))
        let cachedError = try #require(engine2.lifecycleTemplates.template(for: .error, origin: origin))
        let fallbackConnecting = try #require(engine2.lifecycleTemplates.template(for: .connecting, origin: origin))

        #expect(cachedDisconnected.source == .cachedRemoteHead)
        #expect(cachedDisconnected.presentation == .overlay)
        #expect(cachedDisconnected.text.contains("Server Updated Offline v2"))
        #expect(!cachedDisconnected.text.contains("Bundled Offline"))

        #expect(cachedLaunch.source == .cachedRemoteHead)
        #expect(cachedLaunch.text.contains("Server Updated Launch v2"))

        #expect(cachedError.source == .cachedRemoteHead)
        #expect(cachedError.presentation == .replace)
        #expect(cachedError.text.contains("Server Updated Error v2"))

        // Kind never published by remote <head> still resolves cleanly from .bundled.
        #expect(fallbackConnecting.source == .bundled)

        // Opening an uncached tab offline renders the cached remote template cleanly.
        let session2 = try await engine2.openTab(url: homeURL)
        let session2FailedOffline = await waitUntil { session2.lastNavigationFailure?.isOffline == true }
        #expect(session2FailedOffline == true)
        #expect(session2.hasRenderedBody == false)
        Self.dismissDiagnostics(of: session2)
        await expectMatch(FyreView(session: session2), size: CGSize(width: 360, height: 240)) {
            Self.fullScreen {
                SwiftUI.Text("Server Updated Offline v2")
            }
        }

        // Clearing cached templates for the origin immediately falls back to .bundled and deletes disk file.
        engine2.lifecycleTemplates.clearCachedTemplates(forOrigin: origin)
        let revertedDisconnected = try #require(engine2.lifecycleTemplates.template(for: .disconnected, origin: origin))
        #expect(revertedDisconnected.source == .bundled)
        #expect(revertedDisconnected.text.contains("Bundled Offline"))

        await engine2.lifecycleTemplates.flushPersistence()
        #expect(!FileManager.default.fileExists(atPath: expectedCacheFile.path))

        // A third engine launched on the same directory confirms cleared data is not resurrected.
        let store3 = FyreLifecycleTemplateStore(
            bundledTemplates: bundledSet,
            cacheDirectory: tempDir
        )
        store3.preloadOrigin(origin)
        await store3.flushPersistence()
        #expect(store3.template(for: .disconnected, origin: origin)?.source == .bundled)

        await engine2.shutdown()
    }

    // MARK: - 5. PWA Offline-First Cache Hit (No Forced Disconnected Screen)

    @Test("5. PWA offline-first cache hit renders connected body, forwards reachability to host, and does not force-reload on reconnect")
    @MainActor
    func pwaOfflineFirstCacheHitRendersWithoutForcedDisconnectedScreenOrAutoReload() async throws {
        let tempDir = try Self.makeIsolatedTempDirectory(label: "pwa-offline-hit")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let host = LocalVMLMockHost()
        let notesURL = try #require(URL(string: "https://pwa.example.com/notes"))
        let aboutURL = try #require(URL(string: "https://pwa.example.com/about"))
        host.registerRoute("/about", vml: "<VStack><Text>About</Text></VStack>")

        // Distinct live vs SW-cached VML so any unintended reload on reconnect is immediately caught.
        host.registerRoute(
            "/notes",
            vml: """
            <!doctype swiftui+vml>
            <vml>
              <head>
                <VStack template="disconnected"><Text>Disconnected Screen</Text></VStack>
              </head>
              <body><VStack><Text>Live Server Notes</Text></VStack></body>
            </vml>
            """
        )
        host.registerOfflineCachedRoute(
            "/notes",
            vml: """
            <!doctype swiftui+vml>
            <vml>
              <head>
                <VStack template="disconnected"><Text>Disconnected Screen</Text></VStack>
              </head>
              <body><VStack><Text>Cached Notes</Text></VStack></body>
            </vml>
            """
        )
        host.setSimulatedOffline(true)

        let store = FyreLifecycleTemplateStore(
            bundledTemplates: try Self.makeBundledTemplateSet(),
            cacheDirectory: tempDir
        )
        let engine = FyreEngine(host: host, lifecycleTemplateStore: store)
        let session = try await engine.openTab()
        let provider = LifecycleMockReachabilityProvider()
        let monitor = FyreReachabilityMonitor(provider: provider)

        #if os(macOS)
        do {
            let rootView = FyreView(session: session)
                .fyreReachabilityMonitor(monitor)
                .frame(width: 420, height: 280)

            let window = HostedWindow(rootView, size: CGSize(width: 420, height: 280))
            defer { window.close() }

            // Mounting FyreView starts reachability lazily and forwards initial reachability to host.
            let monitorStarted = await waitUntil { monitor.isMonitoring && provider.startCount == 1 }
            #expect(monitorStarted == true)

            // Transition OS reachability to .offline and verify forwarding to host (`navigator.onLine`).
            provider.emit(.offline)
            let offlineForwarded = await waitUntil {
                !monitor.isConnected
                    && host.recordedReachabilityStates.contains { $0.isConnected == false }
            }
            #expect(offlineForwarded == true)

            // Navigate to SW-cached /notes while completely offline.
            session.navigate(to: notesURL)
            let notesRendered = await waitUntil {
                session.hasRenderedBody
                    && Self.collectTextValues(in: session.store.root).contains("Cached Notes")
            }
            #expect(notesRendered == true)

            // PWA offline cache hit stays .connected — NO forced .disconnected screen!
            #expect(session.hasRenderedBody == true)
            #expect(session.connectionState == .connected)
            #expect(session.lastNavigationFailure == nil)
            #expect(host.recordedReachabilityStates.contains { $0.isConnected == false })

            let sequenceBeforeReconnect = session.store.lastSequence

            // Restore connectivity (.offline -> .connected): healthy PWA must NOT force-reload with default autoReloadOnReconnect == false.
            host.setSimulatedOffline(false)
            provider.emit(.connected(interfaceKind: .wifi))
            let reconnectedForwarded = await waitUntil {
                monitor.isConnected
                    && monitor.reconnectRevision == 1
                    && host.recordedReachabilityStates.last?.isConnected == true
            }
            #expect(reconnectedForwarded == true)

            #expect(Self.collectTextValues(in: session.store.root).contains("Cached Notes"))
            #expect(FyreReconnectPolicy.handleReconnect(session: session, autoReloadOnReconnect: false) == false)

            // A reload would have been asked for before this page, and would have added a commit of its own.
            session.navigate(to: aboutURL)
            let aboutRendered = await waitUntil {
                Self.collectTextValues(in: session.store.root).contains("About")
            }
            #expect(aboutRendered == true)
            #expect(session.store.lastSequence == sequenceBeforeReconnect + 1)
        }
        #else
        provider.emit(.offline)
        engine.setNetworkReachability(.offline)
        session.navigate(to: notesURL)
        let pwaLoaded = await waitUntil { session.hasRenderedBody && session.connectionState == .connected }
        #expect(pwaLoaded == true)
        let offlineRecorded = await waitUntil { host.recordedReachabilityStates.contains { $0.isConnected == false } }
        #expect(offlineRecorded == true)
        #expect(FyreReconnectPolicy.handleReconnect(session: session, autoReloadOnReconnect: false) == false)
        #endif

        await engine.lifecycleTemplates.flushPersistence()
        await engine.shutdown()
    }

    // MARK: - 6. PWA Offline Cache Miss Mid-Session (Overlay vs Replace Preserving FyreNodeStore)

    @Test("6. PWA offline cache miss mid-session preserves live FyreNodeStore underneath, renders overlay & replace, and retries on reconnect")
    @MainActor
    func pwaOfflineCacheMissMidSessionPreservesBodyAndRendersOverlayAndReplace() async throws {
        let tempDir = try Self.makeIsolatedTempDirectory(label: "pwa-offline-miss")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let host = LocalVMLMockHost()
        let notesURL = try #require(URL(string: "https://pwa.example.com/notes"))
        let settingsURL = try #require(URL(string: "https://pwa.example.com/settings"))
        let origin = try #require(FyreLifecycleTemplateStore.originKey(for: notesURL))

        host.registerRoute(
            "/notes",
            vml: """
            <!doctype swiftui+vml>
            <vml>
              <head>
                <VStack template="disconnected" presentation="overlay">
                  <Text context="errorMessage">Offline Banner Overlay</Text>
                  <Button action="retry">Retry</Button>
                </VStack>
              </head>
              <body>
                <VStack style="frame(maxWidth: .infinity, maxHeight: .infinity)">
                  <Text id="notes-body">Saved Notes Body</Text>
                </VStack>
              </body>
            </vml>
            """
        )
        host.registerRoute(
            "/settings",
            vml: """
            <!doctype swiftui+vml>
            <vml>
              <head></head>
              <body>
                <VStack>
                  <Text id="settings-body">Settings Loaded</Text>
                </VStack>
              </body>
            </vml>
            """
        )

        let store = FyreLifecycleTemplateStore(
            bundledTemplates: try Self.makeBundledTemplateSet(),
            cacheDirectory: tempDir
        )
        let engine = FyreEngine(host: host, lifecycleTemplateStore: store)
        let session = try await engine.openTab(url: notesURL)

        let notesLoaded = await waitUntil { session.hasRenderedBody && session.connectionState == .connected }
        #expect(notesLoaded == true)
        let preservedRoot = try #require(session.store.root)
        let preservedSequence = session.store.lastSequence

        // Go offline and navigate to an uncached route /settings.
        host.setSimulatedOffline(true)
        session.navigate(to: settingsURL)

        let failedSettings = await waitUntil {
            session.lastNavigationFailure?.url == settingsURL
        }
        #expect(failedSettings == true)
        #expect(session.lastNavigationFailure?.isOffline == true)
        #expect(session.lastFailedNavigationURL == settingsURL)
        if case let .disconnected(reason) = session.connectionState {
            #expect(reason?.isEmpty == false)
        } else {
            Issue.record("Expected .disconnected(reason:), got \(session.connectionState)")
        }

        // Previous <body> and live FyreNodeStore MUST remain completely intact underneath!
        #expect(session.hasRenderedBody == true)
        #expect(session.store.root === preservedRoot)
        #expect(session.store.lastSequence == preservedSequence)
        #expect(Self.collectTextValues(in: session.store.root).contains("Saved Notes Body"))

        // Render with presentation="overlay" in both FyreLifecycleTemplateView and FyreView.
        let overlayTemplate = try #require(engine.lifecycleTemplates.template(for: .disconnected, origin: origin))
        #expect(overlayTemplate.presentation == .overlay)

        let offlineMessage = try #require(session.lastNavigationFailure?.message)
        let size = CGSize(width: 380, height: 260)
        let overlayTemplateView = FyreLifecycleTemplateView(
            template: overlayTemplate,
            engine: engine,
            session: session,
            hasRenderedBody: true,
            context: FyreLifecycleRenderContext(errorMessage: offlineMessage, statusCode: nil, url: settingsURL),
            onAction: { _ in }
        )
        let overlayBanner = Self.banner {
            SwiftUI.Text(offlineMessage)
            SwiftUI.Button("Retry") {}
        }
        await expectMatch(overlayTemplateView, size: size) { overlayBanner }

        // The saved page stays visible below the banner.
        Self.dismissDiagnostics(of: session)
        await expectMatch(FyreView(session: session), size: size) {
            SwiftUI.VStack {
                SwiftUI.Text("Saved Notes Body")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) { overlayBanner }
        }

        // Switch disconnected template to presentation="replace" and verify rendering + store preservation.
        let replaceSet = try Self.screens(in: """
        <VStack template="disconnected" presentation="replace">
          <Text context="errorMessage">Full Screen Offline Replace</Text>
          <Button action="retry">Try Again</Button>
        </VStack>
        """)
        engine.lifecycleTemplates.updateRemoteTemplates(replaceSet, forOrigin: origin)

        let replaceTemplate = try #require(engine.lifecycleTemplates.template(for: .disconnected, origin: origin))
        #expect(replaceTemplate.presentation == .replace)
        #expect(session.store.root === preservedRoot)

        let replaceTemplateView = FyreLifecycleTemplateView(
            template: replaceTemplate,
            engine: engine,
            session: session,
            hasRenderedBody: true,
            context: FyreLifecycleRenderContext(errorMessage: offlineMessage, statusCode: nil, url: settingsURL),
            onAction: { _ in }
        )
        let replaceScreen = Self.fullScreen {
            SwiftUI.Text(offlineMessage)
            SwiftUI.Button("Try Again") {}
        }
        await expectMatch(replaceTemplateView, size: size) { replaceScreen }

        // Nothing of the saved page shows through.
        Self.dismissDiagnostics(of: session)
        await expectMatch(FyreView(session: session), size: size) { replaceScreen }
        #expect(session.store.root === preservedRoot)

        // Connectivity returns: handleReconnect(autoReloadOnReconnect: false) MUST still retry /settings!
        host.setSimulatedOffline(false)
        let didRetry = FyreReconnectPolicy.handleReconnect(
            session: session,
            autoReloadOnReconnect: false
        )
        #expect(didRetry == true)

        let settingsLoaded = await waitUntil {
            session.connectionState == .connected
                && session.lastNavigationFailure == nil
                && Self.collectTextValues(in: session.store.root).contains("Settings Loaded")
        }
        #expect(settingsLoaded == true)
        #expect(session.lastFailedNavigationURL == nil)

        await engine.lifecycleTemplates.flushPersistence()
        await engine.shutdown()
    }

    // MARK: - 7. Server HTTP 500/503 Error & Dynamic Context Injection

    @Test("7. Server HTTP 503 failure transitions to .error and injects context errorMessage/statusCode/failedURL with fallbacks")
    @MainActor
    func serverHTTPErrorAndDynamicContextInjection() async throws {
        let tempDir = try Self.makeIsolatedTempDirectory(label: "http-error-context")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let host = LocalVMLMockHost()
        let boomURL = try #require(URL(string: "https://api.example.com/boom"))
        host.registerFailingRoute(
            "/boom",
            statusCode: 503,
            message: "Service Temporarily Unavailable",
            isOffline: false
        )

        let errorTemplateVML = """
        <VStack template="error">
          <Text id="msg" context="errorMessage">Fallback</Text>
          <Text id="code" context="statusCode">0</Text>
          <Text id="url" context="failedURL">No URL</Text>
        </VStack>
        """
        let bundledErrorSet = try Self.screens(in: errorTemplateVML)
        let errorTemplate = try #require(bundledErrorSet[.error])

        let store = FyreLifecycleTemplateStore(
            bundledTemplates: bundledErrorSet,
            cacheDirectory: tempDir
        )
        let engine = FyreEngine(host: host, lifecycleTemplateStore: store)
        let session = try await engine.openTab(url: boomURL)

        let expectedFailure = FyreNavigationFailure(
            url: boomURL,
            message: "Service Temporarily Unavailable",
            statusCode: 503,
            isOffline: false
        )
        let errored = await waitUntil {
            session.connectionState == .error(expectedFailure)
        }
        #expect(errored == true)
        #expect(session.lastNavigationFailure == expectedFailure)
        #expect(session.lastNavigationError == "Service Temporarily Unavailable")
        #expect(session.lastFailedNavigationURL == boomURL)

        // Materialize with populated live error context.
        let populatedContext = FyreLifecycleRenderContext(
            errorMessage: expectedFailure.message,
            statusCode: expectedFailure.statusCode,
            url: expectedFailure.url
        )
        let populatedSubtree = FyreLifecycleTemplateView.contextualSubtree(
            for: errorTemplate,
            context: populatedContext
        )

        #expect(populatedSubtree.attributes["template"] == nil)
        #expect(populatedSubtree.attributes["errorMessage"] == "Service Temporarily Unavailable")
        #expect(populatedSubtree.attributes["statusCode"] == "503")
        #expect(populatedSubtree.attributes["failedURL"] == boomURL.absoluteString)

        let msgNode = try #require(Self.findSubtreeNode(in: populatedSubtree) { $0.attributes["id"] == "msg" })
        let codeNode = try #require(Self.findSubtreeNode(in: populatedSubtree) { $0.attributes["id"] == "code" })
        let urlNode = try #require(Self.findSubtreeNode(in: populatedSubtree) { $0.attributes["id"] == "url" })
        #expect(Self.collectTextValues(in: msgNode) == ["Service Temporarily Unavailable"])
        #expect(Self.collectTextValues(in: codeNode) == ["503"])
        #expect(Self.collectTextValues(in: urlNode) == [boomURL.absoluteString])

        // All assigned IDs in the cloned subtree must be unique and non-zero.
        let populatedIDs = Self.collectAllNodeIDs(in: populatedSubtree)
        #expect(Set(populatedIDs).count == populatedIDs.count)
        #expect(!populatedIDs.contains(0))

        // Materialize with nil context fields -> fallback text children must be preserved verbatim.
        let nilContextSubtree = FyreLifecycleTemplateView.contextualSubtree(
            for: errorTemplate,
            context: FyreLifecycleRenderContext(errorMessage: nil, statusCode: nil, url: nil)
        )
        #expect(nilContextSubtree.attributes["errorMessage"] == nil)
        #expect(nilContextSubtree.attributes["statusCode"] == nil)
        #expect(nilContextSubtree.attributes["failedURL"] == nil)

        let fallbackMsgNode = try #require(Self.findSubtreeNode(in: nilContextSubtree) { $0.attributes["id"] == "msg" })
        let fallbackCodeNode = try #require(Self.findSubtreeNode(in: nilContextSubtree) { $0.attributes["id"] == "code" })
        let fallbackURLNode = try #require(Self.findSubtreeNode(in: nilContextSubtree) { $0.attributes["id"] == "url" })
        #expect(Self.collectTextValues(in: fallbackMsgNode) == ["Fallback"])
        #expect(Self.collectTextValues(in: fallbackCodeNode) == ["0"])
        #expect(Self.collectTextValues(in: fallbackURLNode) == ["No URL"])

        // Original stored template subtree remains immutable.
        let originalMsgNode = try #require(Self.findSubtreeNode(in: errorTemplate.subtree) { $0.attributes["id"] == "msg" })
        #expect(Self.collectTextValues(in: originalMsgNode) == ["Fallback"])

        // FyreLifecycleTemplateView and FyreView(session:) both show the live error.
        let templateView = FyreLifecycleTemplateView(
            template: errorTemplate,
            engine: engine,
            session: session,
            hasRenderedBody: false,
            context: populatedContext,
            onAction: { _ in }
        )
        let size = CGSize(width: 380, height: 240)
        let errorScreen = Self.fullScreen {
            SwiftUI.Text("Service Temporarily Unavailable")
            SwiftUI.Text("503")
            SwiftUI.Text(boomURL.absoluteString)
        }
        await expectMatch(templateView, size: size) { errorScreen }
        Self.dismissDiagnostics(of: session)
        await expectMatch(FyreView(session: session), size: size) { errorScreen }

        await engine.shutdown()
    }

    // MARK: - 8. Offline Local <Button action="retry" | "reload" | "back"> Without JS/Server

    @Test("8. Lifecycle Button action=retry|reload|back invokes local handler without host activate, while normal buttons still dispatch activate")
    @MainActor
    func offlineLocalButtonActionsInvokeHandlerAndNormalButtonsStillActivateHost() async throws {
        // 1. Verify FyreLifecycleLocalAction raw parsing and default environment value.
        #expect(FyreLifecycleLocalAction(rawValue: "retry") == .retry)
        #expect(FyreLifecycleLocalAction(rawValue: "reload") == .reload)
        #expect(FyreLifecycleLocalAction(rawValue: "back") == .back)
        #expect(FyreLifecycleLocalAction(rawValue: "custom") == nil)
        #expect(EnvironmentValues().fyreLifecycleActionHandler == nil)

        let host = LocalVMLMockHost()
        let recordedActivations = Mutex<[FyreNodeID]>([])
        host.onInput { _, _, event in
            if case let .activate(nodeID) = event {
                recordedActivations.withLock { $0.append(nodeID) }
            }
        }

        let lifecycleButtonsVML = """
        <VStack template="disconnected" spacing="0">
          <Button action="retry" style="frame(width: 240, height: 60)">Retry</Button>
          <Button action="reload" style="frame(width: 240, height: 60)">Reload</Button>
          <Button action="back" style="frame(width: 240, height: 60)">Back</Button>
        </VStack>
        """
        let templateSet = try Self.screens(in: lifecycleButtonsVML)
        let disconnectedTemplate = try #require(templateSet[.disconnected])

        let engine = FyreEngine(
            host: host,
            lifecycleTemplateStore: FyreLifecycleTemplateStore(
                bundledTemplates: templateSet,
                cacheDirectory: nil
            )
        )
        let session = try await engine.openTab()

        // The template shows its three buttons.
        let staticView = FyreLifecycleTemplateView(
            template: disconnectedTemplate,
            engine: engine,
            session: session,
            hasRenderedBody: false,
            onAction: { _ in }
        )
        await expectMatch(staticView, size: CGSize(width: 300, height: 240)) {
            Self.fullScreen(spacing: 0) {
                SwiftUI.Button("Retry") {}.frame(width: 240, height: 60)
                SwiftUI.Button("Reload") {}.frame(width: 240, height: 60)
                SwiftUI.Button("Back") {}.frame(width: 240, height: 60)
            }
        }

        #if os(macOS)
        do {
            // Part A: Inside FyreLifecycleTemplateView (fyreLifecycleActionHandler != nil),
            // clicking Retry, Reload, and Back invokes onAction locally with ZERO host activate events.
            var receivedActions: [FyreLifecycleLocalAction] = []
            let windowSize = CGSize(width: 300, height: 180)
            let templateView = FyreLifecycleTemplateView(
                template: disconnectedTemplate,
                engine: engine,
                session: session,
                hasRenderedBody: false,
                onAction: { action in
                    receivedActions.append(action)
                }
            )
            .frame(width: windowSize.width, height: windowSize.height)

            let lifecycleWindow = HostedWindow(templateView, size: windowSize)
            defer { lifecycleWindow.close() }
            #expect(await waitUntil { lifecycleWindow.hasAppeared } == true)

            // Three stacked 240x60 buttons centered inside 300x180 sit at y=0..60, y=60..120, y=120..180
            // in content-view coordinates (origin top-left of contentView).
            let retryRect = CGRect(x: 30, y: 0, width: 240, height: 60)
            let reloadRect = CGRect(x: 30, y: 60, width: 240, height: 60)
            let backRect = CGRect(x: 30, y: 120, width: 240, height: 60)

            lifecycleWindow.click(content: retryRect)
            #expect(await waitUntil { receivedActions.count == 1 } == true)
            lifecycleWindow.click(content: reloadRect)
            #expect(await waitUntil { receivedActions.count == 2 } == true)
            lifecycleWindow.click(content: backRect)
            #expect(await waitUntil { receivedActions.count == 3 } == true)
            #expect(receivedActions == [.retry, .reload, .back])
            #expect(recordedActivations.withLock { $0 }.isEmpty)

            lifecycleWindow.close()

            // Part B: End-to-end offline FyreView(session:) Retry button recovers a failed navigation
            // via FyreRootDocumentView's local action handler without JS/server round-trip.
            let retryTargetURL = try #require(URL(string: "https://app.example.com/recovered"))
            host.registerRoute(
                "/recovered",
                vml: """
                <!doctype swiftui+vml>
                <vml>
                  <head></head>
                  <body><VStack><Text>Recovered Successfully</Text></VStack></body>
                </vml>
                """
            )
            host.setSimulatedOffline(true)
            let offlineSession = try await engine.openTab(url: retryTargetURL)
            let offlineFailed = await waitUntil {
                offlineSession.lastNavigationFailure?.isOffline == true
            }
            #expect(offlineFailed == true)

            let retryWindow = HostedWindow(
                FyreView(session: offlineSession).frame(width: windowSize.width, height: windowSize.height),
                size: windowSize
            )
            defer { retryWindow.close() }
            #expect(await waitUntil { retryWindow.hasAppeared } == true)

            // Restore network and click the local <Button action="retry"> inside the mounted offline template.
            host.setSimulatedOffline(false)
            retryWindow.click(content: retryRect)
            let recovered = await waitUntil {
                offlineSession.hasRenderedBody
                    && offlineSession.connectionState == .connected
                    && Self.collectTextValues(in: offlineSession.store.root).contains("Recovered Successfully")
            }
            #expect(recovered == true)
            #expect(recordedActivations.withLock { $0 }.isEmpty)

            retryWindow.close()

            // Part C: Outside lifecycle templates (fyreLifecycleActionHandler == nil),
            // a normal <Button action="retry"> in <body> MUST dispatch normal .activate(nodeID:) to the host.
            let bodyURL = try #require(URL(string: "https://app.example.com/normal-button"))
            host.registerRoute(
                "/normal-button",
                vml: """
                <!doctype swiftui+vml>
                <vml>
                  <head></head>
                  <body>
                    <VStack>
                      <Button id="normal-retry" action="retry" style="frame(width: 200, height: 60)">Normal Retry</Button>
                    </VStack>
                  </body>
                </vml>
                """
            )
            session.navigate(to: bodyURL)
            let normalButtonRendered = await waitUntil {
                session.hasRenderedBody
                    && Self.findLiveNode(in: session.store.root) { $0.explicitID == "normal-retry" } != nil
            }
            #expect(normalButtonRendered == true)

            let buttonNode = try #require(
                Self.findLiveNode(in: session.store.root) { $0.explicitID == "normal-retry" }
            )

            let bodyWindow = HostedWindow(
                FyreView(session: session).frame(width: 300, height: 200),
                size: CGSize(width: 300, height: 200)
            )
            defer { bodyWindow.close() }

            #expect(await bodyWindow.click(buttonNode.id, in: session))

            let activated = await waitUntil {
                recordedActivations.withLock { $0.contains(buttonNode.id) }
            }
            #expect(activated == true)
        }
        #endif

        await engine.shutdown()
    }

    // MARK: - 9. Host-Driven Transport Disconnect (`simulateConnectionState`)

    @Test("9. Host-driven simulateConnectionState mirrors connecting -> disconnected -> connected while keeping store.root alive")
    @MainActor
    func hostDrivenTransportDisconnectMirrorsConnectionStatePreservingStoreRoot() async throws {
        let host = LocalVMLMockHost()
        let liveURL = try #require(URL(string: "https://live.example.com/feed"))
        host.registerRoute(
            "/feed",
            vml: """
            <!doctype swiftui+vml>
            <vml>
              <head>
                <VStack template="disconnected" presentation="overlay">
                  <Text context="errorMessage">Reconnecting...</Text>
                </VStack>
              </head>
              <body>
                <VStack style="frame(maxWidth: .infinity, maxHeight: .infinity)">
                  <Text id="feed-item">Live Feed Item</Text>
                </VStack>
              </body>
            </vml>
            """
        )

        let engine = FyreEngine(
            host: host,
            lifecycleTemplateStore: FyreLifecycleTemplateStore(
                bundledTemplates: try Self.makeBundledTemplateSet(),
                cacheDirectory: nil
            )
        )
        let session = try await engine.openTab(url: liveURL)

        let feedLoaded = await waitUntil { session.hasRenderedBody && session.connectionState == .connected }
        #expect(feedLoaded == true)
        let liveRoot = try #require(session.store.root)
        let liveSequence = session.store.lastSequence

        // .connected -> .connecting
        host.simulateConnectionState(tabID: session.id, state: .connecting)
        let reachedConnecting = await waitUntil { session.connectionState == .connecting }
        #expect(reachedConnecting == true)
        #expect(session.hasRenderedBody == true)
        #expect(session.store.root === liveRoot)
        #expect(session.store.lastSequence == liveSequence)

        // .connecting -> .disconnected(reason: "Socket closed")
        host.simulateConnectionState(tabID: session.id, state: .disconnected(reason: "Socket closed"))
        let reachedDisconnected = await waitUntil { session.connectionState == .disconnected(reason: "Socket closed") }
        #expect(reachedDisconnected == true)
        #expect(session.hasRenderedBody == true)
        #expect(session.store.root === liveRoot)
        #expect(session.store.lastSequence == liveSequence)

        // The overlay names the reason and the live page stays visible below it.
        await expectMatch(FyreView(session: session), size: CGSize(width: 380, height: 240)) {
            SwiftUI.VStack {
                SwiftUI.Text("Live Feed Item")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                Self.banner {
                    SwiftUI.Text("Socket closed")
                }
            }
        }

        // .disconnected -> .connected
        host.simulateConnectionState(tabID: session.id, state: .connected)
        let reachedConnected = await waitUntil { session.connectionState == .connected }
        #expect(reachedConnected == true)
        #expect(session.hasRenderedBody == true)
        #expect(session.store.root === liveRoot)
        #expect(session.store.lastSequence == liveSequence)
        #expect(Self.collectTextValues(in: session.store.root).contains("Live Feed Item"))

        // Host-driven .error(failure) also mirrors failure fields while keeping liveRoot alive.
        let transportFailure = FyreNavigationFailure(
            url: liveURL,
            message: "Upstream 502",
            statusCode: 502,
            isOffline: false
        )
        host.simulateConnectionState(tabID: session.id, state: .error(transportFailure))
        let reachedError = await waitUntil { session.connectionState == .error(transportFailure) }
        #expect(reachedError == true)
        #expect(session.lastNavigationFailure == transportFailure)
        #expect(session.store.root === liveRoot)

        await engine.shutdown()
    }

    @Test("A disconnected screen is as large as the window, even over a page with one word", arguments: ["overlay", "replace"])
    @MainActor
    func disconnectedScreenCoversTheWindow(presentation: String) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/short", vml: """
        <vml>
          <head>
            <VStack template="disconnected" presentation="\(presentation)">
              <Text context="errorMessage">Offline</Text>
            </VStack>
          </head>
          <body>
            <Text>Page</Text>
          </body>
        </vml>
        """)
        let engine = FyreEngine(host: host, lifecycleTemplateStore: FyreLifecycleTemplateStore(cacheDirectory: nil))
        let session = try await engine.openTab(url: URL(string: "https://live.example.com/short"))
        #expect(await waitUntil { session.hasRenderedBody && session.connectionState == .connected })
        host.simulateConnectionState(tabID: session.id, state: .disconnected(reason: "Socket closed"))
        #expect(await waitUntil { session.connectionState == .disconnected(reason: "Socket closed") })

        let message = SwiftUI.Text("Socket closed")
        await expectMatch(FyreView(session: session)) {
            if presentation == "replace" {
                Self.fullScreen { message }
            } else {
                SwiftUI.Text("Page")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .top) { Self.banner { message } }
            }
        }

        await engine.shutdown()
    }

    // MARK: - 10. Disk Cache Security & Resilience

    @Test("Each app has its own folder for offline screens")
    @MainActor
    func cacheFolderBelongsToTheApp() {
        let app = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        let folder = FyreLifecycleTemplateStore.defaultCacheDirectory()
        #expect(folder?.pathComponents.suffix(3) == ["Caches", app, "dev.fyre.crane.lifecycle"])
    }

    @Test("A damaged file does not stay, unless another version of the app has saved it", arguments: [
        (#"{"schemaVersion": 1, "templates": "an older form"}"#, false),
        ("not even JSON", false),
        (#"{"schemaVersion": 2, "screens": ["a newer form"]}"#, true),
    ])
    @MainActor
    func damagedFile(content: String, stays: Bool) async throws {
        let folder = try Self.makeIsolatedTempDirectory(label: "cache-damaged")
        defer { try? FileManager.default.removeItem(at: folder) }
        let origin = "https://app.example.com"
        let file = FyreLifecycleTemplateStore.cacheFileURL(forOrigin: origin, in: folder)

        try Data(content.utf8).write(to: file)
        let first = FyreLifecycleTemplateStore(cacheDirectory: folder)
        first.preloadOrigin(origin)
        await first.flushPersistence()
        #expect(FileManager.default.fileExists(atPath: file.path) == stays)

        // What a page brings takes its place, also if that is before the store looks for a file.
        try Data(content.utf8).write(to: file)
        let second = FyreLifecycleTemplateStore(cacheDirectory: folder)
        let screens = try Self.screens(in: #"<VStack template="disconnected"><Text>New</Text></VStack>"#)
        second.updateRemoteTemplates(screens, forOrigin: origin)
        second.preloadOrigin(origin)
        await second.flushPersistence()
        let third = FyreLifecycleTemplateStore(cacheDirectory: folder)
        third.preloadOrigin(origin)
        await third.flushPersistence()
        #expect(third.template(for: .disconnected, origin: origin)?.text.contains("New") == true)
    }

    @Test("10. Disk cache safely ignores corrupt JSON, wrong schemaVersion, mismatched origin, oversized files, and non-regular entries")
    @MainActor
    func diskCacheSecurityAndResilienceIgnoresCorruptInvalidAndOversizedFiles() async throws {
        let tempDir = try Self.makeIsolatedTempDirectory(label: "cache-security")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bundledSet = try Self.makeBundledTemplateSet()
        let now = Date().timeIntervalSinceReferenceDate

        // 1. Corrupt JSON file.
        let corruptOrigin = "https://corrupt.example.com"
        let corruptFile = FyreLifecycleTemplateStore.cacheFileURL(forOrigin: corruptOrigin, in: tempDir)
        try Data("{this is not valid json".utf8).write(to: corruptFile, options: [.atomic])

        // 2. Wrong schemaVersion (99).
        let wrongVersionOrigin = "https://schema99.example.com"
        let wrongVersionFile = FyreLifecycleTemplateStore.cacheFileURL(forOrigin: wrongVersionOrigin, in: tempDir)
        let wrongVersionJSON = """
        {
          "origin": "\(wrongVersionOrigin)",
          "schemaVersion": 99,
          "templates": {
            "disconnected": \(Self.savedScreen(text: "Poisoned Schema"))
          },
          "updatedAt": {"disconnected": \(now), "error": \(now)}
        }
        """
        try Data(wrongVersionJSON.utf8).write(to: wrongVersionFile, options: [.atomic])

        // 3. Mismatched origin inside JSON vs requested origin filename hash.
        let victimOrigin = "https://victim.example.com"
        let victimFile = FyreLifecycleTemplateStore.cacheFileURL(forOrigin: victimOrigin, in: tempDir)
        let mismatchedOriginJSON = """
        {
          "origin": "https://attacker.example.com",
          "schemaVersion": 1,
          "templates": {
            "disconnected": \(Self.savedScreen(text: "Cross Origin Spoof"))
          },
          "updatedAt": {"disconnected": \(now), "error": \(now)}
        }
        """
        try Data(mismatchedOriginJSON.utf8).write(to: victimFile, options: [.atomic])

        // 4. Oversized (> 128 KB) file.
        let oversizedOrigin = "https://oversized.example.com"
        let oversizedFile = FyreLifecycleTemplateStore.cacheFileURL(forOrigin: oversizedOrigin, in: tempDir)
        let hugePadding = String(repeating: "X", count: FyreLifecycleTemplateStore.maxOriginCacheBytes + 4_096)
        let oversizedJSON = """
        {
          "origin": "\(oversizedOrigin)",
          "schemaVersion": 1,
          "templates": {
            "disconnected": \(Self.savedScreen(text: hugePadding))
          },
          "updatedAt": {"disconnected": \(now), "error": \(now)}
        }
        """
        let oversizedData = Data(oversizedJSON.utf8)
        #expect(oversizedData.count > FyreLifecycleTemplateStore.maxOriginCacheBytes)
        try oversizedData.write(to: oversizedFile, options: [.atomic])

        // 5. Non-regular directory placed where a cache JSON file is expected.
        let directoryOrigin = "https://directory.example.com"
        let directoryFile = FyreLifecycleTemplateStore.cacheFileURL(forOrigin: directoryOrigin, in: tempDir)
        try FileManager.default.createDirectory(at: directoryFile, withIntermediateDirectories: true)

        // 6. One corrupt screen inside a valid file: it is ignored, and its valid sibling is kept.
        let partialOrigin = "https://partial.example.com"
        let partialFile = FyreLifecycleTemplateStore.cacheFileURL(forOrigin: partialOrigin, in: tempDir)
        let partialJSON = """
        {
          "origin": "\(partialOrigin)",
          "schemaVersion": 1,
          "templates": {
            "disconnected": \(Self.savedScreen(text: "Cut off").replacing(#""childCount": 1"#, with: #""childCount": 2"#)),
            "error": \(Self.savedScreen(text: "Valid Cached Error"))
          },
          "updatedAt": {"disconnected": \(now), "error": \(now)}
        }
        """
        try Data(partialJSON.utf8).write(to: partialFile, options: [.atomic])

        let store = FyreLifecycleTemplateStore(
            bundledTemplates: bundledSet,
            cacheDirectory: tempDir
        )
        let hostileOrigins = [corruptOrigin, wrongVersionOrigin, victimOrigin, oversizedOrigin, directoryOrigin]
        // The second one reads the same files again, as an app does that starts again.
        let readers = [store, FyreLifecycleTemplateStore(cacheDirectory: tempDir)]
        let events = await captureDiagnostics {
            // One after the other, so that no reader meets a file that the other one is deleting.
            for reader in readers {
                for origin in hostileOrigins + [partialOrigin] { reader.preloadOrigin(origin) }
                await reader.flushPersistence()
            }
        }
        #expect(events.map(\.code) == Array(repeating: "FYRE-LIFECYCLE-001", count: 6))
        for (event, origin) in zip(events, hostileOrigins + [partialOrigin]) {
            #expect(event.message.contains(origin))
            #expect(!event.formattedConsoleLine.contains(/attacker|Poisoned|Spoof|Cut off|XXX|not valid/))
        }

        // Every hostile/invalid cache entry must be ignored safely and fall back to .bundled with zero crashes.
        for hostileOrigin in hostileOrigins {
            store.preloadOrigin(hostileOrigin)
            let resolved = try #require(store.template(for: .disconnected, origin: hostileOrigin))
            #expect(resolved.source == .bundled)
            #expect(resolved.text.contains("Bundled Offline"))
        }

        // Partial recovery: malformed disconnected falls back to .bundled while valid error loads from .cachedRemoteHead.
        store.preloadOrigin(partialOrigin)
        let partialDisconnected = try #require(store.template(for: .disconnected, origin: partialOrigin))
        let partialError = try #require(store.template(for: .error, origin: partialOrigin))
        #expect(partialDisconnected.source == .bundled)
        #expect(partialError.source == .cachedRemoteHead)
        #expect(partialError.text.contains("Valid Cached Error"))

        // Verify originKey normalization edge cases.
        #expect(
            FyreLifecycleTemplateStore.originKey(for: URL(string: "HTTPS://APP.EXAMPLE.COM:443/path?a=1"))
                == "https://app.example.com"
        )
        #expect(
            FyreLifecycleTemplateStore.originKey(for: URL(string: "http://LOCALHOST:80/index"))
                == "http://localhost"
        )
        #expect(
            FyreLifecycleTemplateStore.originKey(for: URL(string: "https://app.example.com:8443/api"))
                == "https://app.example.com:8443"
        )
        #expect(FyreLifecycleTemplateStore.originKey(for: URL(string: "about:blank")) == nil)
        #expect(FyreLifecycleTemplateStore.originKey(for: nil) == nil)

        // Verify LRU directory pruning caps cached files on disk at maxCachedOrigins (32).
        let pruneDir = try Self.makeIsolatedTempDirectory(label: "cache-prune")
        defer { try? FileManager.default.removeItem(at: pruneDir) }

        let pruneStore = FyreLifecycleTemplateStore(
            bundledTemplates: bundledSet,
            cacheDirectory: pruneDir
        )
        let singleTemplate = try Self.screens(in: #"<VStack template="disconnected"><Text>Cached</Text></VStack>"#)
        for index in 1...(FyreLifecycleTemplateStore.maxCachedOrigins + 3) {
            pruneStore.updateRemoteTemplates(singleTemplate, forOrigin: "https://origin-\(index).example.com")
        }
        await pruneStore.flushPersistence()

        let jsonFiles = try FileManager.default
            .contentsOfDirectory(at: pruneDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "json" }
        #expect(jsonFiles.count <= FyreLifecycleTemplateStore.maxCachedOrigins)

        // Verify clearAllCachedTemplates wipes every persisted origin file.
        pruneStore.clearAllCachedTemplates()
        await pruneStore.flushPersistence()
        let remainingFiles = try FileManager.default
            .contentsOfDirectory(at: pruneDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "json" }
        #expect(remainingFiles.isEmpty)
    }
}
