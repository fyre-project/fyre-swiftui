import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// Deterministic test double for ``FyreReachabilityProviding`` so tests never depend on live network changes.
private final class MockReachabilityProvider: FyreReachabilityProviding, Sendable {
    private struct State: Sendable {
        var onUpdate: (@Sendable (FyreReachabilitySnapshot) -> Void)?
        var stoppedOnUpdate: (@Sendable (FyreReachabilitySnapshot) -> Void)?
        var startCount: Int = 0
        var stopCount: Int = 0
        var isRunning: Bool = false
    }

    private let state = Mutex(State())

    var startCount: Int {
        state.withLock { $0.startCount }
    }

    var stopCount: Int {
        state.withLock { $0.stopCount }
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
            state.stoppedOnUpdate = state.onUpdate
            state.onUpdate = nil
        }
    }

    func emit(_ snapshot: FyreReachabilitySnapshot) {
        let callback = state.withLock { $0.onUpdate }
        callback?(snapshot)
    }

    /// Delivers an update that was already on its way when the provider was stopped.
    func emitAfterStop(_ snapshot: FyreReachabilitySnapshot) {
        let callback = state.withLock { $0.stoppedOnUpdate }
        callback?(snapshot)
    }
}

@Suite("App Lifecycle, Deep Links, Multi-Window, State Restoration & Offline UX", .oneAtATime)
struct AppLifecycleAndOfflineTests {
    // MARK: - 1. Deep Links & Universal Links

    @Test("FyreDeepLinkConfiguration.resolve validates schemes, own sites, custom scheme rewriting, path traversal, and transforms")
    @MainActor
    func deepLinkConfigurationResolve() throws {
        let engine = FyreEngine(host: ProgrammaticMockHost())
        engine.additionalSites = ["https://shop.example.com", "https://example.com", "http://localhost:4000"]
        let shopOrigin = try #require(URL(string: "https://shop.example.com"))
        let defaultConfig = FyreDeepLinkConfiguration()

        // Only the own sites are allowed.
        let httpsURL = try #require(URL(string: "https://example.com/items/7?sort=asc#top"))
        let localURL = try #require(URL(string: "http://localhost:4000/health"))
        #expect(defaultConfig.resolve(httpsURL, engine: engine) == httpsURL)
        #expect(defaultConfig.resolve(localURL, engine: engine) == localURL)
        #expect(defaultConfig.resolve(try #require(URL(string: "http://example.com/health")), engine: engine) == nil)

        // Dangerous and disallowed schemes are rejected.
        #expect(defaultConfig.resolve(try #require(URL(string: "javascript:alert(1)")), engine: engine) == nil)
        #expect(defaultConfig.resolve(try #require(URL(string: "file:///etc/passwd")), engine: engine) == nil)
        #expect(defaultConfig.resolve(try #require(URL(string: "data:text/html,<script>alert(1)</script>")), engine: engine) == nil)
        #expect(defaultConfig.resolve(try #require(URL(string: "vbscript:msgbox(1)")), engine: engine) == nil)
        #expect(defaultConfig.resolve(try #require(URL(string: "https://")), engine: engine) == nil)

        // Custom scheme rewriting preserves path, query, and fragment safely.
        let rewriteConfig = FyreDeepLinkConfiguration(
            customSchemeToOrigin: ["fyreapp": shopOrigin]
        )
        let customDeepLink = try #require(URL(string: "fyreapp://products/42?tab=specs"))
        #expect(
            rewriteConfig.resolve(customDeepLink, engine: engine)?.absoluteString
                == "https://shop.example.com/products/42?tab=specs"
        )

        let uppercaseCustom = try #require(URL(string: "FYREAPP://products/42?tab=specs#reviews"))
        #expect(
            rewriteConfig.resolve(uppercaseCustom, engine: engine)?.absoluteString
                == "https://shop.example.com/products/42?tab=specs#reviews"
        )

        let tripleSlashCustom = try #require(URL(string: "fyreapp:///orders/99"))
        #expect(
            rewriteConfig.resolve(tripleSlashCustom, engine: engine)?.absoluteString
                == "https://shop.example.com/orders/99"
        )

        // Origin with base path appends safely.
        let basePathOrigin = try #require(URL(string: "https://shop.example.com/store"))
        let basePathConfig = FyreDeepLinkConfiguration(
            customSchemeToOrigin: ["fyreapp": basePathOrigin]
        )
        #expect(
            basePathConfig.resolve(try #require(URL(string: "fyreapp://orders/42")), engine: engine)?.absoluteString
                == "https://shop.example.com/store/orders/42"
        )

        // Path traversal, encoded traversal, backslash, null byte, userinfo, and port injection are rejected.
        let traversalCandidates = [
            "fyreapp://../etc/passwd",
            "fyreapp://products/../../secret",
            "fyreapp://products/%2e%2e/secret",
            "fyreapp://products/%2E%2E/secret",
            "fyreapp://products/%252e%252e/secret",
            "fyreapp://products/foo%5cbar",
            "fyreapp://products/foo%00bar",
            "fyreapp://user:pass@products/42",
            "fyreapp://products:8080/42",
        ]
        for raw in traversalCandidates {
            if let url = URL(string: raw) {
                #expect(rewriteConfig.resolve(url, engine: engine) == nil, "Expected traversal candidate to be rejected: \(raw)")
            }
        }

        // The own sites filter direct Universal Links (case-insensitive), and what a custom scheme or a transform gives.
        #expect(
            rewriteConfig.resolve(try #require(URL(string: "https://SHOP.EXAMPLE.COM/cart")), engine: engine)?.absoluteString
                == "https://shop.example.com/cart"
        )
        #expect(
            rewriteConfig.resolve(try #require(URL(string: "https://evil.example.com/cart")), engine: engine) == nil
        )

        let foreignConfig = FyreDeepLinkConfiguration(
            customSchemeToOrigin: ["fyreapp": try #require(URL(string: "https://evil.example.com"))]
        )
        #expect(foreignConfig.resolve(customDeepLink, engine: engine) == nil)
        let leavingConfig = FyreDeepLinkConfiguration { _ in URL(string: "https://evil.example.com/cart") }
        #expect(leavingConfig.resolve(httpsURL, engine: engine) == nil)

        // Custom transform rewrites or rejects, and cannot produce an unsafe scheme.
        let transformConfig = FyreDeepLinkConfiguration(
            transform: { url in
                if url.path.hasPrefix("/blocked") {
                    return nil
                }
                if url.path == "/unsafe" {
                    return URL(string: "javascript:alert(1)")
                }
                var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
                let existingItems = comps?.queryItems ?? []
                comps?.queryItems = existingItems + [URLQueryItem(name: "src", value: "deeplink")]
                return comps?.url
            }
        )
        #expect(
            transformConfig.resolve(try #require(URL(string: "https://example.com/home")), engine: engine)?.absoluteString
                == "https://example.com/home?src=deeplink"
        )
        #expect(transformConfig.resolve(try #require(URL(string: "https://example.com/blocked")), engine: engine) == nil)
        #expect(transformConfig.resolve(try #require(URL(string: "https://example.com/unsafe")), engine: engine) == nil)
        #expect(transformConfig.resolve(try #require(URL(string: "http://example.com/home")), engine: engine) == nil)

        #expect(transformConfig == transformConfig)
    }

    @Test("fyreHandleDeepLinks and FyreDeepLinkRouter navigate a live FyreTabSession and drop rejected URLs")
    @MainActor
    func deepLinksNavigateLiveSession() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://shop.example.com/"))
        defer {
            Task { @MainActor in
                await engine.shutdown()
            }
        }

        let shopOrigin = try #require(URL(string: "https://shop.example.com"))
        let config = FyreDeepLinkConfiguration(customSchemeToOrigin: ["fyreapp": shopOrigin])

        // Verify the ViewModifier wrapper compiles cleanly on SwiftUI View.
        let _ = FyreView(session: session)
            .fyreHandleDeepLinks(session: session, configuration: config)
        let _ = FyreView(session: session, deepLinkConfiguration: config)

        let router = FyreDeepLinkRouter(configuration: config)

        let rejectedJS = try #require(URL(string: "javascript:alert(1)"))
        let rejectedHost = try #require(URL(string: "https://evil.example.com/orders"))
        #expect(router.handle(rejectedJS, session: session) == nil)
        #expect(router.handle(rejectedHost, session: session) == nil)

        let incomingCustom = try #require(URL(string: "fyreapp://products/42?tab=specs"))
        let expectedResolved = try #require(URL(string: "https://shop.example.com/products/42?tab=specs"))
        let resolved = router.handle(incomingCustom, session: session)
        #expect(resolved == expectedResolved)

        let universalLink = try #require(URL(string: "https://shop.example.com/checkout"))
        #expect(router.handle(universalLink, session: session) == universalLink)

        let navigated = await waitUntil {
            host.recordedNavigations.count == 2
        }
        #expect(navigated == true)
        #expect(
            host.recordedNavigations == [
                ProgrammaticMockHost.RecordedNavigation(tabID: session.id, action: .navigate(url: expectedResolved)),
                ProgrammaticMockHost.RecordedNavigation(tabID: session.id, action: .navigate(url: universalLink)),
            ]
        )

        await engine.shutdown()
    }

    @Test("A page can't ask for the addresses that the system gives the app, and learns why", arguments: [
        #"onOpenURL(perform: "leak")"#,
        #"onContinueUserActivity("NSUserActivityTypeBrowsingWeb", perform: "leak")"#,
        #"handlesExternalEvents(preferring: ["*"], allowing: ["*"])"#,
    ])
    @MainActor
    func pagesNeverReceiveIncomingAddresses(style: String) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/leak", vml: "<Text style='\(style).bold()'>Hello</Text>")
        let engine = FyreEngine(host: host, registry: .standard())
        let url = try #require(URL(string: "https://fyre.local/leak"))
        let session = try await engine.openTab(url: url)
        #expect(await waitUntil { session.store.root != nil })
        let root = try #require(session.store.root)

        var events: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { events.append($0) }
        defer { FyreDiagnostics.removeObserver(token) }
        await expectMatch(NodeView(node: root).fyreSessionEnvironment(session), size: CGSize(width: 200, height: 100)) {
            SwiftUI.Text("Hello").bold()
        }

        #expect(await waitUntil { !events.isEmpty })
        #expect(events.map(\.code) == ["FYRE-MOD-001"])
        #expect(events.first?.message.contains("only the app handles addresses from the system") == true)
        #expect(events.first?.hint?.contains("FyreDeepLinkConfiguration") == true)

        await engine.shutdown()
    }

    @Test("A refused deep link reports FYRE-NAV-003 without its path and query")
    @MainActor
    func refusedDeepLinkIsReported() async throws {
        let engine = FyreEngine(host: ProgrammaticMockHost())
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let refused = try #require(URL(string: "https://other.example/reset?token=abc#access_token=def"))

        let events = await captureDiagnostics {
            FyreDeepLinkRouter().handle(refused, session: session)
        }
        #expect(events.map(\.code) == ["FYRE-NAV-003"])
        for event in events {
            #expect(event.message.contains("other.example"))
            #expect(!event.message.contains("reset"))
            #expect(!event.message.contains("abc"))
        }

        await engine.shutdown()
    }

    // MARK: - 2. Multi-Window `window.open` Scene Support

    @Test("FyreWindowCoordinator binds to session.navigation.onWindowOpen and dispatches FyreWindowOpenRequest")
    @MainActor
    func windowCoordinatorDispatchesWindowOpenRequests() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()

        let coordinator = FyreWindowCoordinator()
        var receivedRequests: [FyreWindowOpenRequest] = []
        coordinator.onOpenRequest = { request in
            receivedRequests.append(request)
        }

        coordinator.bind(to: session)

        let popupURL = try #require(URL(string: "https://docs.example.com/reference?section=api"))
        session.navigation.onWindowOpen?(popupURL)

        let latest = try #require(coordinator.latestRequest)
        #expect(latest.url == popupURL)
        #expect(coordinator.dispatchRevision == 1)
        #expect(coordinator.pendingRequests == [latest])
        #expect(coordinator.requestHistory == [latest])
        #expect(receivedRequests == [latest])

        // Codable + Hashable round-trip for SwiftUI WindowGroup(id:for:) payloads.
        let richRequest = FyreWindowOpenRequest(
            url: popupURL,
            targetName: "docs-window",
            features: "width=900,height=640"
        )
        let encoded = try JSONEncoder().encode(richRequest)
        let decoded = try JSONDecoder().decode(FyreWindowOpenRequest.self, from: encoded)
        #expect(decoded == richRequest)

        // Unsafe URLs are rejected without incrementing dispatchRevision.
        let unsafeURL = try #require(URL(string: "javascript:window.close()"))
        session.navigation.onWindowOpen?(unsafeURL)
        #expect(coordinator.dispatchRevision == 1)
        #expect(coordinator.pendingRequests.count == 1)

        // Consuming pending requests drains pending queue while retaining history.
        let drained = coordinator.consumeAllPendingRequests()
        #expect(drained == [latest])
        #expect(coordinator.pendingRequests.isEmpty)
        #expect(coordinator.requestHistory == [latest])

        // Unbinding clears the navigation hook.
        coordinator.unbind(from: session)
        #expect(session.navigation.onWindowOpen == nil)

        // Verify ViewModifier compiles cleanly across platforms.
        let _ = FyreView(session: session)
            .fyreWindowOpenSupport(session: session, windowID: "fyre-secondary", coordinator: coordinator)

        await engine.shutdown()
    }

    // MARK: - 3. State Restoration

    @Test("FyreRestorableSessionState supports Codable round-trip and rejects corrupt or >64 KB payloads")
    func restorableSessionStateRoundTripAndValidation() throws {
        let url = try #require(URL(string: "https://app.example.com/orders/42?view=detail"))
        let timestamp = Date(timeIntervalSinceReferenceDate: 790_123_456.789123)
        let original = FyreRestorableSessionState(
            currentURL: url,
            title: "Order #42",
            scrollOffsets: [
                "id:main-scroll": FyreSavedScrollOffset(x: 0, y: 420.5),
                "id:gallery": FyreSavedScrollOffset(x: 128.25, y: 0),
            ],
            timestamp: timestamp
        )

        let data = try #require(original.encodedData())
        #expect(data.count <= FyreRestorableSessionState.maxEncodedByteCount)

        let decoded = try #require(FyreRestorableSessionState.decode(from: data))
        #expect(decoded == original)

        // Reject empty and corrupt JSON payloads.
        #expect(FyreRestorableSessionState.decode(from: Data()) == nil)
        #expect(FyreRestorableSessionState.decode(from: Data("{not valid json".utf8)) == nil)
        #expect(FyreRestorableSessionState.decode(from: Data("{\"schemaVersion\":99,\"currentURL\":\"https://example.com\",\"timestamp\":0}".utf8)) == nil)

        // Reject unsafe URL schemes on both encode and decode.
        let unsafeState = FyreRestorableSessionState(
            currentURL: try #require(URL(string: "javascript:alert(1)")),
            title: "XSS"
        )
        #expect(unsafeState.encodedData() == nil)
        let unsafeJSON = Data("{\"schemaVersion\":1,\"currentURL\":\"file:///etc/passwd\",\"timestamp\":0}".utf8)
        #expect(FyreRestorableSessionState.decode(from: unsafeJSON) == nil)

        // Reject oversized (>64 KB) payloads on both encode and decode.
        let hugeTitle = String(repeating: "A", count: FyreRestorableSessionState.maxEncodedByteCount + 1_024)
        let oversizedState = FyreRestorableSessionState(currentURL: url, title: hugeTitle)
        #expect(oversizedState.encodedData() == nil)
        do {
            _ = try oversizedState.encodedDataStrict()
            Issue.record("Expected encodedDataStrict() to throw payloadTooLarge")
        } catch let error as FyreStateRestorationError {
            if case let .payloadTooLarge(byteCount, limit) = error {
                #expect(byteCount > limit)
                #expect(limit == FyreRestorableSessionState.maxEncodedByteCount)
            } else {
                Issue.record("Unexpected error: \(error)")
            }
        }

        let oversizedRawData = Data(repeating: 0x20, count: FyreRestorableSessionState.maxEncodedByteCount + 1)
        #expect(FyreRestorableSessionState.decode(from: oversizedRawData) == nil)
        do {
            _ = try FyreRestorableSessionState.decodeStrict(from: oversizedRawData)
            Issue.record("Expected decodeStrict(from:) to throw payloadTooLarge")
        } catch let error as FyreStateRestorationError {
            if case let .payloadTooLarge(byteCount, limit) = error {
                #expect(byteCount == FyreRestorableSessionState.maxEncodedByteCount + 1)
                #expect(limit == FyreRestorableSessionState.maxEncodedByteCount)
            } else {
                Issue.record("Unexpected error: \(error)")
            }
        }
    }

    @Test("State restoration persists active URL/scroll offsets and restores on relaunch without clobbering explicit overrides")
    @MainActor
    func stateRestorationRelaunchBehavior() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        engine.additionalSites = ["https://app.example.com"]

        // Session 1: navigate to /orders/42 with scrolled ScrollView, then capture encoded state.
        let session1 = try await engine.openTab()
        let homeURL = try #require(URL(string: "https://app.example.com/home"))
        let ordersURL = try #require(URL(string: "https://app.example.com/orders/42"))
        let overrideURL = try #require(URL(string: "https://app.example.com/promo"))

        let doc = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [
                FyreSubtreeNode(
                    id: 2,
                    kind: .element,
                    tagName: "ScrollView",
                    attributes: ["id": "orders-list"]
                ),
            ]
        )
        host.emitOps(tabID: session1.id, ops: [.resetDocument(root: doc)])
        host.emitNavigation(
            FyreNavigationEvent(
                tabID: session1.id,
                kind: .committed,
                url: ordersURL,
                title: "Order 42",
                entryIndex: 1,
                entryKey: "orders-42"
            )
        )
        #expect(await waitUntil { session1.navigation.rootEntry?.url == ordersURL && session1.store.node(for: 2) != nil } == true)

        session1.geometry.updateScroll(
            2,
            metrics: FyreScrollMetrics(
                offsetX: 0,
                offsetY: 315,
                contentWidth: 320,
                contentHeight: 1600,
                viewportWidth: 320,
                viewportHeight: 600
            ),
            isFromUser: false
        )

        let restorer1 = FyreSessionStateRestorer()
        let persistedData = try #require(restorer1.captureEncodedData(from: session1))
        let decoded = try #require(FyreRestorableSessionState.decode(from: persistedData))
        #expect(decoded.currentURL == ordersURL)
        #expect(decoded.title == "Order 42")
        #expect(decoded.scrollOffsets["id:orders-list"] == FyreSavedScrollOffset(x: 0, y: 315))

        // Session 2 (relaunch with defaultURL == homeURL): restores persisted /orders/42 and scroll offset.
        let session2 = try await engine.openTab()
        host.emitNavigation(
            FyreNavigationEvent(
                tabID: session2.id,
                kind: .committed,
                url: homeURL,
                title: "Home",
                entryIndex: 0,
                entryKey: "home"
            )
        )
        #expect(await waitUntil { session2.navigation.rootEntry?.url == homeURL } == true)

        host.resetRecordings()
        let restorer2 = FyreSessionStateRestorer()
        let restored = restorer2.restoreIfNeeded(
            into: session2,
            from: persistedData,
            defaultURL: homeURL,
            explicitOverrideURL: nil
        )
        #expect(restored?.currentURL == ordersURL)
        #expect(
            await waitUntil {
                host.recordedNavigations.contains(
                    ProgrammaticMockHost.RecordedNavigation(tabID: session2.id, action: .navigate(url: ordersURL))
                )
            } == true
        )

        // When target document mounts, pending scroll offsets replay via session.scrollTo.
        host.emitOps(tabID: session2.id, ops: [.resetDocument(root: doc)])
        #expect(await waitUntil { session2.store.node(for: 2) != nil } == true)
        restorer2.applyPendingScrollOffsetsIfPossible(to: session2)
        #expect(session2.latestScrollCommand?.target == .offset(containerNodeID: 2, x: 0, y: 315))

        // Session 3 (relaunch with explicitOverrideURL): must NOT restore persisted URL.
        let session3 = try await engine.openTab()
        host.resetRecordings()
        let restorer3 = FyreSessionStateRestorer()
        let skippedRestore = restorer3.restoreIfNeeded(
            into: session3,
            from: persistedData,
            defaultURL: homeURL,
            explicitOverrideURL: overrideURL
        )
        #expect(skippedRestore == nil)
        // The next request is the first one the host sees.
        session3.reload()
        #expect(await waitUntil { !host.recordedNavigations.isEmpty })
        #expect(
            host.recordedNavigations == [
                ProgrammaticMockHost.RecordedNavigation(tabID: session3.id, action: .reload),
            ]
        )

        // NSUserActivity continuation restores valid URLs and rejects unsafe ones.
        let activity = NSUserActivity(activityType: "dev.fyre.test.browse")
        activity.addUserInfoEntries(from: [FyreRestorableSessionState.userActivityStateKey: persistedData])
        let continuedURL = restorer3.continueUserActivity(activity, into: session3)
        #expect(continuedURL == ordersURL)
        #expect(
            await waitUntil {
                host.recordedNavigations.contains(
                    ProgrammaticMockHost.RecordedNavigation(tabID: session3.id, action: .navigate(url: ordersURL))
                )
            } == true
        )

        // Verify ViewModifier compiles cleanly across all platforms.
        let _ = FyreView(session: session2)
            .fyreStateRestoration(
                session: session2,
                storageKey: "fyre.test.restoration",
                defaultURL: homeURL,
                activityType: "dev.fyre.test.browse"
            )

        await engine.shutdown()
    }

    /// A saved session that shows `address`, as it is stored or handed over.
    private func savedSession(at address: String) -> Data {
        Data(#"{"schemaVersion":1,"currentURL":"\#(address)","timestamp":0}"#.utf8)
    }

    @Test(
        "A saved session and Handoff open no address of another site",
        arguments: [
            "https://other.example/login",
            "intent://app.example/scan",
            "blob:https://app.example/1",
            "http://app.example/login",
            "ftp://app.example/file",
        ]
    )
    @MainActor
    func refusedAddressIsNotRestored(address: String) async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let restorer = FyreSessionStateRestorer()
        let saved = savedSession(at: address)
        let activity = NSUserActivity(activityType: "dev.fyre.test.browse")
        activity.addUserInfoEntries(from: [FyreRestorableSessionState.userActivityStateKey: saved])

        let restoring = await captureDiagnostics {
            restorer.restoreIfNeeded(into: session, from: saved)
        }
        #expect(restoring.map(\.code) == ["FYRE-NAV-003"])

        let continuing = await captureDiagnostics {
            restorer.continueUserActivity(activity, into: session)
        }
        #expect(continuing.map(\.code) == ["FYRE-NAV-003"])

        // The next request is the first one the host sees.
        session.reload()
        #expect(await waitUntil { !host.recordedNavigations.isEmpty })
        #expect(host.recordedNavigations == [.init(tabID: session.id, action: .reload)])

        await engine.shutdown()
    }

    @Test("A saved session and Handoff open the address that the deep-link rules of the app return")
    @MainActor
    func restoredAddressIsResolved() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let restorer = FyreSessionStateRestorer()
        let old = try #require(URL(string: "https://app.example/old"))
        let new = try #require(URL(string: "https://app.example/new"))
        let rules = FyreDeepLinkConfiguration(transform: { $0 == old ? new : nil })
        let saved = savedSession(at: old.absoluteString)
        let withState = NSUserActivity(activityType: "dev.fyre.test.browse")
        withState.addUserInfoEntries(from: [FyreRestorableSessionState.userActivityStateKey: saved])
        let withAddress = NSUserActivity(activityType: "dev.fyre.test.browse")
        withAddress.webpageURL = old

        let restored = restorer.restoreIfNeeded(into: session, from: saved, deepLinkConfiguration: rules)
        #expect(restored?.currentURL == new)
        #expect(restorer.continueUserActivity(withState, into: session, deepLinkConfiguration: rules) == new)
        #expect(restorer.continueUserActivity(withAddress, into: session, deepLinkConfiguration: rules) == new)

        #expect(await waitUntil { host.recordedNavigations.count == 3 })
        #expect(host.recordedNavigations.allSatisfy { $0.action == .navigate(url: new) })

        // The rules also refuse an address that comes without a saved session.
        withAddress.webpageURL = new
        let events = await captureDiagnostics {
            restorer.continueUserActivity(withAddress, into: session, deepLinkConfiguration: rules)
        }
        #expect(events.map(\.code) == ["FYRE-NAV-003"])

        await engine.shutdown()
    }

    @Test("A saved session that cannot be read is reported, and a first launch is not")
    @MainActor
    func unreadableSessionIsReported() async throws {
        let engine = FyreEngine(host: ProgrammaticMockHost())
        let session = try await engine.openTab()

        let unreadable = await captureDiagnostics {
            FyreSessionStateRestorer().restoreIfNeeded(into: session, from: Data("{not valid json".utf8))
        }
        #expect(unreadable.map(\.code) == ["FYRE-NAV-003"])

        let firstLaunch = await captureDiagnostics {
            FyreSessionStateRestorer().restoreIfNeeded(into: session, from: nil)
        }
        #expect(firstLaunch.isEmpty)

        await engine.shutdown()
    }

    #if !os(tvOS)
    @Test("An address leaves the app without its query, unless the app opts in to system search", arguments: [false, true])
    @MainActor
    func advertisedAddress(isEligibleForSearch: Bool) async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        let page = try #require(URL(string: "https://app.example/reset?token=abc#access_token=def"))
        let advertised = isEligibleForSearch ? page : try #require(URL(string: "https://app.example/reset"))
        host.emitNavigation(
            FyreNavigationEvent(tabID: session.id, kind: .committed, url: page, entryIndex: 0, entryKey: "reset")
        )
        #expect(await waitUntil { session.navigation.rootEntry?.url == page })

        let activity = NSUserActivity(activityType: "dev.fyre.test.browse")
        FyreSessionStateRestorer().advertise(session, in: activity, isEligibleForSearch: isEligibleForSearch)

        #expect(activity.isEligibleForHandoff)
        #expect(activity.isEligibleForSearch == isEligibleForSearch)
        #expect(activity.title == "app.example")
        #expect(activity.webpageURL == advertised)
        #expect(activity.targetContentIdentifier == advertised.absoluteString)
        let saved = try #require(activity.userInfo?[FyreRestorableSessionState.userActivityStateKey] as? Data)
        #expect(FyreRestorableSessionState.decode(from: saved)?.currentURL == advertised)

        await engine.shutdown()
    }
    #endif

    // MARK: - 4. Network Reachability Monitor & Offline / Reconnect UX

    @Test("FyreReachabilityMonitor starts lazily, stops on stop()/deinit, tracks interfaces, and fires onReconnect ONLY on false -> true")
    @MainActor
    func reachabilityMonitorTransitionsAndLifecycle() async throws {
        let provider = MockReachabilityProvider()
        var reconnectCount = 0

        do {
            let monitor = FyreReachabilityMonitor(provider: provider)
            #expect(provider.startCount == 0)
            #expect(monitor.isMonitoring == false)
            #expect(monitor.isConnected == true)
            #expect(monitor.isExpensive == false)
            #expect(monitor.isConstrained == false)

            monitor.onReconnect = {
                reconnectCount += 1
            }

            // Start is idempotent.
            monitor.start()
            monitor.start()
            #expect(provider.startCount == 1)
            #expect(monitor.isMonitoring == true)

            // Online -> online interface switch must NOT fire onReconnect.
            provider.emit(.connected(interfaceKind: .cellular, isExpensive: true, isConstrained: true))
            #expect(await waitUntil { monitor.interfaceKind == .cellular } == true)
            #expect(monitor.isConnected == true)
            #expect(monitor.isExpensive == true)
            #expect(monitor.isConstrained == true)
            #expect(reconnectCount == 0)
            #expect(monitor.reconnectRevision == 0)

            // Online -> offline must NOT fire onReconnect.
            provider.emit(.offline)
            #expect(await waitUntil { monitor.isConnected == false } == true)
            #expect(monitor.interfaceKind == .none)
            #expect(monitor.isExpensive == false)
            #expect(monitor.isConstrained == false)
            #expect(reconnectCount == 0)

            // Offline -> offline duplicate must NOT fire onReconnect, and offline -> online MUST:
            // both updates arrive in order, and together they fire it once.
            provider.emit(.offline)
            provider.emit(.connected(interfaceKind: .wiredEthernet))
            #expect(await waitUntil { monitor.isConnected == true } == true)
            #expect(reconnectCount == 1)
            #expect(monitor.interfaceKind == .wiredEthernet)
            #expect(monitor.reconnectRevision == 1)

            // Manual statusOverride supports deterministic offline -> online transition too.
            monitor.statusOverride = .offline
            #expect(monitor.isConnected == false)
            #expect(reconnectCount == 1)
            monitor.statusOverride = .connected(interfaceKind: .wifi)
            #expect(monitor.isConnected == true)
            #expect(monitor.interfaceKind == .wifi)
            #expect(reconnectCount == 2)
            monitor.statusOverride = nil

            // Explicit stop stops provider and ignores an update that was already on its way.
            monitor.stop()
            #expect(monitor.isMonitoring == false)
            #expect(provider.stopCount == 1)
            provider.emitAfterStop(.offline)

            // Had the late update counted, the first update after a restart would be a reconnect.
            monitor.start()
            #expect(provider.startCount == 2)
            #expect(provider.isRunning == true)
            provider.emit(.connected(interfaceKind: .cellular))
            #expect(await waitUntil { monitor.interfaceKind == .cellular } == true)
            #expect(monitor.isConnected == true)
            #expect(reconnectCount == 2)

            // Let deinit stop deterministically.
        }

        // deinit stopped the provider deterministically.
        #expect(provider.stopCount == 2)
        #expect(provider.isRunning == false)
    }

    @Test("FyreOfflineBannerView manual retry and auto-retry on offline -> online transition")
    @MainActor
    func offlineBannerManualRetryAndReconnectPolicy() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        let provider = MockReachabilityProvider()
        let monitor = FyreReachabilityMonitor(provider: provider, initialSnapshot: .offline)

        let failedURL = try #require(URL(string: "https://app.example.com/dashboard"))
        host.emitNavigationFailure(
            tabID: session.id,
            url: failedURL,
            errorDescription: "The Internet connection appears to be offline."
        )
        #expect(await waitUntil { session.lastFailedNavigationURL == failedURL } == true)

        // Manual retry button retries `lastFailedNavigationURL`.
        let banner = FyreOfflineBannerView(session: session, reachability: monitor)
        banner.triggerManualRetry()
        #expect(
            await waitUntil {
                host.recordedNavigations == [
                    ProgrammaticMockHost.RecordedNavigation(tabID: session.id, action: .navigate(url: failedURL)),
                ]
            } == true
        )

        // When no failed navigation URL is stored, manual retry falls back to `session.reload()`.
        session.clearNavigationError()
        host.resetRecordings()
        banner.triggerManualRetry()
        #expect(
            await waitUntil {
                host.recordedNavigations == [
                    ProgrammaticMockHost.RecordedNavigation(tabID: session.id, action: .reload),
                ]
            } == true
        )

        // With `autoReloadOnReconnect == false` and no active navigation error, reconnect does not reload.
        host.resetRecordings()
        let didReloadHealthy = FyreReconnectPolicy.handleReconnect(
            session: session,
            autoReloadOnReconnect: false
        )
        #expect(didReloadHealthy == false)
        // The next request is the first one the host sees.
        let nextURL = try #require(URL(string: "https://app.example.com/next"))
        session.navigate(to: nextURL)
        #expect(await waitUntil { !host.recordedNavigations.isEmpty })
        #expect(
            host.recordedNavigations == [
                ProgrammaticMockHost.RecordedNavigation(tabID: session.id, action: .navigate(url: nextURL)),
            ]
        )
        host.resetRecordings()

        // With `autoReloadOnReconnect == false` AND an active failed navigation, reconnect STILL retries.
        host.emitNavigationFailure(tabID: session.id, url: failedURL, errorDescription: "Network lost")
        #expect(await waitUntil { session.lastFailedNavigationURL == failedURL } == true)
        let didRetryFailed = FyreReconnectPolicy.handleReconnect(
            session: session,
            autoReloadOnReconnect: false
        )
        #expect(didRetryFailed == true)
        #expect(
            await waitUntil {
                host.recordedNavigations == [
                    ProgrammaticMockHost.RecordedNavigation(tabID: session.id, action: .navigate(url: failedURL)),
                ]
            } == true
        )

        await engine.shutdown()
    }

    #if os(macOS)
    @Test("Mounted FyreView with FyreReachabilityMonitor auto-retries lastFailedNavigationURL on offline -> online transition")
    @MainActor
    func mountedFyreViewAutoRetriesOnReconnect() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        let provider = MockReachabilityProvider()
        let monitor = FyreReachabilityMonitor(provider: provider)

        let doc = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [
                FyreSubtreeNode(
                    id: 2,
                    kind: .element,
                    tagName: "Text",
                    children: [FyreSubtreeNode(id: 3, kind: .text, textValue: "Dashboard")]
                ),
            ]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: doc)])
        #expect(await waitUntil { session.store.root != nil } == true)

        // Inject reachability via environment modifier to verify environment wiring too.
        let window = HostedWindow(
            FyreView(session: session)
                .fyreReachabilityMonitor(monitor)
                .frame(width: 420, height: 280),
            size: CGSize(width: 420, height: 280)
        )
        defer { window.close() }

        // Mounting FyreView starts the reachability monitor lazily.
        #expect(await waitUntil { monitor.isMonitoring && provider.startCount == 1 } == true)

        // Transition offline and simulate a failed navigation.
        provider.emit(.offline)
        #expect(await waitUntil { monitor.isConnected == false } == true)

        let failedURL = try #require(URL(string: "https://app.example.com/reports/q4"))
        host.emitNavigationFailure(
            tabID: session.id,
            url: failedURL,
            errorDescription: "Offline"
        )
        #expect(await waitUntil { session.lastFailedNavigationURL == failedURL } == true)
        host.resetRecordings()

        // Transition offline -> online: mounted FyreView automatically retries `failedURL`!
        provider.emit(.connected(interfaceKind: .wifi))
        let autoRetried = await waitUntil {
            host.recordedNavigations.contains(
                ProgrammaticMockHost.RecordedNavigation(tabID: session.id, action: .navigate(url: failedURL))
            )
        }
        #expect(autoRetried == true)
        #expect(monitor.isConnected == true)
        #expect(monitor.reconnectRevision == 1)

        await engine.shutdown()
    }
    #endif
}
