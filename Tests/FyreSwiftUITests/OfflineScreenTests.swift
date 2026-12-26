import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

@Suite("Whose offline screen is kept, for how long, and how it looks after the next start", .oneAtATime)
@MainActor
struct OfflineScreenTests {
    private static let app = "https://app.example"
    private static let day: TimeInterval = 24 * 60 * 60
    private static let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private let folder = FileManager.default.temporaryDirectory.appending(path: "fyre-screens-\(UUID().uuidString)")

    /// The store of an app that starts, or starts again, so many days after ``start``.
    private func makeStore(day: Double = 0) -> FyreLifecycleTemplateStore {
        let store = FyreLifecycleTemplateStore(cacheDirectory: folder)
        store.now = { Self.start + day * Self.day }
        return store
    }

    /// The store of a later start, which has read the screens of `sites`.
    private func laterStart(day: Double = 0, reading sites: String...) async -> FyreLifecycleTemplateStore {
        let store = makeStore(day: day)
        for site in sites { store.preloadOrigin(site) }
        await store.flushPersistence()
        return store
    }

    private func screen(_ kind: FyreLifecycleTemplateKind, _ text: String) -> FyreDocument.LifecycleTemplate {
        .init(kind: kind, root: FyreSubtreeNode(id: 2, kind: .element, tagName: "Text", textValue: text))
    }

    private func page(of site: String, screens: FyreDocument.LifecycleTemplate...) -> FyreDocument {
        FyreDocument(
            url: URL(string: site + "/")!,
            lifecycleTemplates: screens,
            root: FyreSubtreeNode(id: 1, kind: .element, tagName: "Text", textValue: site)
        )
    }

    @Test("A screen belongs to the site of its page, not to the site before")
    func screenOfTheNextSite() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = ProgrammaticMockHost()
        let store = makeStore()
        let engine = FyreEngine(host: host, lifecycleTemplateStore: store)
        engine.additionalSites = ["https://evil.example"]
        let bank = URL(string: "https://bank.example/")!
        let evil = URL(string: "https://evil.example/")!
        let session = try await engine.openTab(url: bank)
        host.emitNavigation(FyreNavigationEvent(tabID: session.id, kind: .committed, url: bank))
        // The engine sends a page before it says that the tab has navigated.
        let page = FyreDocument(
            url: evil,
            lifecycleTemplates: [
                .init(kind: .disconnected, root: FyreSubtreeNode(id: 2, kind: .element, tagName: "Text", textValue: "Sign in")),
            ],
            root: FyreSubtreeNode(id: 1, kind: .element, tagName: "Text", textValue: "Evil")
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(page)])
        host.emitNavigation(FyreNavigationEvent(tabID: session.id, kind: .committed, url: evil))
        #expect(await waitUntil { session.activeOrigin == "https://evil.example" })

        #expect(store.template(for: .disconnected, origin: "https://bank.example") == nil)
        #expect(store.template(for: .disconnected, origin: "https://evil.example") != nil)
        await store.flushPersistence()
        let later = await laterStart(reading: "https://bank.example")
        #expect(later.template(for: .disconnected, origin: "https://bank.example") == nil)
        await engine.shutdown()
    }

    @Test("A screen that cannot be saved is reported once for each site", arguments: [true, false])
    func reportsWhatIsNotSaved(isTooLarge: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        // There is a file in the place of the folder.
        if !isTooLarge { try Data().write(to: folder) }
        var events: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { events.append($0) }
        defer { FyreDiagnostics.removeObserver(token) }

        let store = makeStore()
        let text = String(repeating: "secret ", count: isTooLarge ? 30_000 : 1)
        let sites = [Self.app, "https://other.example"]
        for site in sites + sites { store.keepTemplates(of: page(of: site, screens: screen(.disconnected, text))) }
        await store.flushPersistence()
        // A diagnostic arrives in a task of its own. This one starts later, so it ends later.
        await Task { @MainActor in }.value

        #expect(events.map(\.code) == ["FYRE-LIFECYCLE-001", "FYRE-LIFECYCLE-001"])
        for (event, site) in zip(events, sites) {
            #expect(event.message.contains(site))
            #expect(!event.formattedConsoleLine.contains(/secret|fyre-screens/))
        }
        #expect(await laterStart(reading: Self.app).template(for: .disconnected, origin: Self.app) == nil)
    }

    @Test("The screens of a site are read in the background, and until then the client shows none")
    func readsInTheBackground() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let other = "https://other.example"
        let written = makeStore()
        written.keepTemplates(of: page(of: Self.app, screens: screen(.launch, "Saved")))
        await written.flushPersistence()

        let own = FyreLifecycleTemplateSet([screen(.launch, "Own")], source: .bundled)
        let store = FyreLifecycleTemplateStore(bundledTemplates: own, cacheDirectory: folder)
        store.now = { Self.start }
        func launch(of site: String) -> String? { store.template(for: .launch, origin: site)?.subtree.textValue }

        store.preloadOrigin(Self.app)
        // Nothing can have been read yet, so no call so far has waited for the file.
        #expect(launch(of: Self.app) == nil)
        // The screen of the app does not flash before a saved one.
        #expect(launch(of: other) == nil)

        store.preloadOrigin(other)
        await store.flushPersistence()
        #expect(launch(of: Self.app) == "Saved")
        #expect(launch(of: other) == "Own")
    }

    @Test("A page can clear the screens of its site, and only those")
    func clearedScreens() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = ProgrammaticMockHost()
        let store = makeStore()
        let engine = FyreEngine(host: host, lifecycleTemplateStore: store)
        engine.additionalSites = [Self.app, "https://other.example"]
        let session = try await engine.openTab()
        func show(_ site: String, screen: String?, clears: Bool = false) {
            let screens = screen.map {
                [FyreDocument.LifecycleTemplate(
                    kind: .disconnected,
                    root: FyreSubtreeNode(id: 2, kind: .element, tagName: "Text", textValue: $0)
                )]
            }
            host.emitOps(tabID: session.id, ops: [.resetDocument(FyreDocument(
                url: URL(string: site + "/")!,
                clearsSavedTemplates: clears,
                lifecycleTemplates: screens ?? [],
                root: FyreSubtreeNode(id: 1, kind: .element, tagName: "Text", textValue: site)
            ))])
        }
        show("https://other.example", screen: "Other")
        show("https://app.example", screen: "Offline")
        // A page without a screen of its own keeps the saved one.
        show("https://app.example", screen: nil)
        #expect(await waitUntil { session.store.lastSequence == 3 })
        #expect(store.template(for: .disconnected, origin: "https://app.example") != nil)

        show("https://app.example", screen: nil, clears: true)
        #expect(await waitUntil { session.store.lastSequence == 4 })
        #expect(store.template(for: .disconnected, origin: "https://app.example") == nil)
        await store.flushPersistence()
        let later = await laterStart(reading: "https://app.example", "https://other.example")
        #expect(later.template(for: .disconnected, origin: "https://app.example") == nil)
        #expect(later.template(for: .disconnected, origin: "https://other.example") != nil)
        await engine.shutdown()
    }

    @Test("Only the screens of the app's own sites are kept", arguments: ["https://news.example", "http://app.example"])
    func screenOfAnotherSite(site: String) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = ProgrammaticMockHost()
        let store = makeStore()
        let engine = FyreEngine(host: host, lifecycleTemplateStore: store)
        let session = try await engine.openTab(url: URL(string: Self.app))
        host.emitOps(tabID: session.id, ops: [.resetDocument(page(of: site, screens: screen(.error, "Sign in")))])
        host.emitOps(tabID: session.id, ops: [.resetDocument(page(of: Self.app, screens: screen(.error, "Failed")))])
        #expect(await waitUntil { store.template(for: .error, origin: Self.app) != nil })

        #expect(store.template(for: .error, origin: site) == nil)
        await store.flushPersistence()
        let later = await laterStart(reading: Self.app, site)
        #expect(later.template(for: .error, origin: Self.app) != nil)
        #expect(later.template(for: .error, origin: site) == nil)
        await engine.shutdown()
    }

    @Test("A screen counts for 30 days after its site has last sent it, in memory and on disk")
    func expiry() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = makeStore()
        func isKept(_ kind: FyreLifecycleTemplateKind, onDay day: Double) async -> [Bool] {
            store.now = { Self.start + day * Self.day }
            let later = await laterStart(day: day, reading: Self.app)
            return [store, later].map { $0.template(for: kind, origin: Self.app) != nil }
        }
        store.keepTemplates(of: page(of: Self.app, screens: screen(.disconnected, "Planted"), screen(.error, "Failed")))
        await store.flushPersistence()
        #expect(await isKept(.disconnected, onDay: 29.9) == [true, true])
        #expect(await isKept(.disconnected, onDay: 30.1) == [false, false])

        // The site sends only one of them again, and this one has not changed.
        store.now = { Self.start + 20 * Self.day }
        store.keepTemplates(of: page(of: Self.app, screens: screen(.error, "Failed")))
        await store.flushPersistence()
        #expect(await isKept(.disconnected, onDay: 30.1) == [false, false])
        #expect(await isKept(.error, onDay: 49.9) == [true, true])
        #expect(await isKept(.error, onDay: 50.1) == [false, false])

        // The clock was wrong when the site sent the screen.
        store.now = { Self.start + 1_000 * Self.day }
        store.keepTemplates(of: page(of: Self.app, screens: screen(.error, "Failed")))
        await store.flushPersistence()
        #expect(await isKept(.error, onDay: 51) == [false, false])
    }

    @Test("A screen that has expired comes back when the site sends it again")
    func renewal() {
        let store = FyreLifecycleTemplateStore(cacheDirectory: nil)
        let page = page(of: Self.app, screens: screen(.error, "Failed"))
        store.keepTemplates(of: page)
        store.now = { Date() + 31 * Self.day }
        #expect(store.template(for: .error, origin: Self.app) == nil)

        // The views hear about it.
        let revision = store.revision
        store.keepTemplates(of: page)
        #expect(store.revision != revision)
        #expect(store.template(for: .error, origin: Self.app) != nil)
        store.keepTemplates(of: page)
        #expect(store.revision == revision + 1)
    }

    /// The engine has kept the page, so the site has not sent its screens again.
    @Test("A page that comes back does not renew the screens of its site")
    func returningPage() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <vml><head><Text template="error">Failed</Text></head><body><Text>Home</Text></body></vml>
        """)
        host.registerRoute("/help", vml: "<Text>Help</Text>")
        let store = FyreLifecycleTemplateStore(cacheDirectory: nil)
        store.now = { Self.start }
        let engine = FyreEngine(host: host, lifecycleTemplateStore: store)
        let session = try await engine.openTab(url: URL(string: Self.app + "/"))
        #expect(await waitUntil { store.template(for: .error, origin: Self.app) != nil })

        session.navigate(to: URL(string: Self.app + "/help")!, presentationHint: .push)
        #expect(await waitUntil { session.navigation.path.count == 1 })
        store.now = { Self.start + 20 * Self.day }
        session.goBack()
        #expect(await waitUntil { session.navigation.path.isEmpty })
        store.now = { Self.start + 31 * Self.day }
        #expect(store.template(for: .error, origin: Self.app) == nil)
        await engine.shutdown()
    }

    @Test("The first site of the app keeps its screens, however many other sites have some")
    func firstSite() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = ProgrammaticMockHost()
        let store = makeStore()
        let engine = FyreEngine(host: host, lifecycleTemplateStore: store)
        let others = (1...(FyreLifecycleTemplateStore.maxCachedOrigins + 3)).map { "https://\($0).example" }
        engine.additionalSites = Set(others)
        let session = try await engine.openTab(url: URL(string: Self.app))
        for site in [Self.app] + others {
            host.emitOps(tabID: session.id, ops: [.resetDocument(page(of: site, screens: screen(.error, "Failed")))])
        }
        #expect(await waitUntil { store.template(for: .error, origin: others.last) != nil })
        await store.flushPersistence()

        let later = await laterStart(reading: Self.app, others.last!, others.first!)
        for store in [store, later] {
            #expect(store.template(for: .error, origin: Self.app) != nil)
            #expect(store.template(for: .error, origin: others.last) != nil)
        }
        #expect(later.template(for: .error, origin: others.first) == nil)
        await engine.shutdown()
    }

    @Test("A screen loads nothing from the network, wherever it comes from", arguments: [
        FyreLifecycleTemplateSource.liveRemoteHead, .cachedRemoteHead, .bundled,
    ])
    func network(source: FyreLifecycleTemplateSource) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
        let screen = """
        <VStack template="error">
          <AsyncImage url="https://cdn.example/tracker.png"/>
          <AsyncImage src="/logo.png"/>
          <FontFace family="Remote" src="https://cdn.example/font.ttf"/>
          <AsyncImage url="data:image/png;base64,\(pixel)">
            <Image template="phase.success" systemName="star.fill"/>
          </AsyncImage>
          <Image systemName="wifi.slash"/>
        </VStack>
        """
        let screens = try FyreLifecycleTemplateSet(vml: screen, host: ProgrammaticMockHost(), registry: .standard())
        var store = makeStore()
        if source == .bundled {
            store.setBundledTemplates(screens)
        } else {
            store.updateRemoteTemplates(screens, forOrigin: Self.app)
            await store.flushPersistence()
            if source == .cachedRemoteHead { store = makeStore() }
        }
        store.preloadOrigin(Self.app)
        await store.flushPersistence()
        let template = try #require(store.template(for: .error, origin: Self.app))
        #expect(template.source == source)

        let downloads = Downloads()
        let engine = FyreEngine(
            host: ProgrammaticMockHost(),
            imageLoader: FyreImageLoader(fetcher: downloads),
            fontRegistry: FyreFontRegistry(fetcher: downloads)
        )
        let session = try await engine.openTab(url: URL(string: Self.app))
        let view = FyreLifecycleTemplateView(
            template: template, engine: engine, session: session, hasRenderedBody: false, onAction: { _ in }
        )
        let error = URLError(.badURL).localizedDescription
        await expectMatch(view) {
            SwiftUI.VStack {
                SwiftUI.Text(error)
                SwiftUI.Text(error)
                SwiftUI.Image(systemName: "star.fill")
                SwiftUI.Image(systemName: "wifi.slash")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background)
        }
        #expect(downloads.addresses == [])
        #expect(session.debugDiagnostics.map(\.code) == ["FYRE-ATTR-001", "FYRE-ATTR-001"])
        await engine.shutdown()
    }

    /// Remembers what somebody has asked for, and has nothing to give.
    private final class Downloads: FyreImageResourceFetcher, FyreFontResourceFetcher {
        private let requested = Mutex<[String]>([])

        var addresses: [String] { requested.withLock(\.self) }

        func fetchImageData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreImageFetchResponse {
            requested.withLock { $0.append(url.absoluteString) }
            throw URLError(.notConnectedToInternet)
        }

        func fetchFontData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreFontFetchResponse {
            requested.withLock { $0.append(url.absoluteString) }
            throw URLError(.notConnectedToInternet)
        }
    }

    @Test("A screen comes back from the disk as it was, however deep it is")
    func savedScreen() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let states: [FyreControlState] = [
            .none, .text(value: "\"Ada\"\n🎄", selectionStart: 0, selectionEnd: 5), .checked(false), .selection(values: ["a", ""]),
            .numeric(value: 0.1, min: -1e300, step: 0.5), .date(iso8601: "2026-12-25"), .multiDate(iso8601Values: []), .color(cssValue: "red"),
        ]
        // The numbers of the nodes are new, in the order of the page.
        var content = states.enumerated().map { index, state in
            FyreSubtreeNode(
                id: FyreNodeID(500 + 2 * index),
                kind: .element,
                tagName: "Control",
                attributes: ["id": "\(index)", "title": ""],
                controlState: state,
                interactionStates: index == 1 ? [.disabled, .checked] : [],
                resolvedStyleStatements: index == 0 ? nil : Array(repeating: "bold()", count: index - 1),
                preparedModifiers: FyrePreparedModifiers(rawValue: UInt8(index)),
                children: [FyreSubtreeNode(id: FyreNodeID(501 + 2 * index), kind: .text, textValue: "Text \(index)")]
            )
        }
        for level in stride(from: 499, through: 1, by: -1) {
            content = [FyreSubtreeNode(id: FyreNodeID(level), kind: .element, tagName: "VStack", children: content)]
        }
        let store = makeStore()
        store.keepTemplates(of: page(of: Self.app, screens: .init(kind: .error, presentation: .replace, root: content[0])))
        await store.flushPersistence()

        let saved = try #require(await laterStart(reading: Self.app).template(for: .error, origin: Self.app))
        #expect(saved.source == .cachedRemoteHead)
        #expect(saved.presentation == .replace)
        #expect(saved.subtree == content[0])
    }

    @Test("A saved screen keeps the styles of its stylesheet after the next start")
    func stylesAfterTheNextStart() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = URL(string: "https://app.example/")!
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <vml><head>
          <style>.big { font(.largeTitle); foregroundStyle(.red); }</style>
          <Text class="big" template="disconnected">No connection</Text>
        </head><body><Text>Home</Text></body></vml>
        """)
        let store = makeStore()
        let engine = FyreEngine(host: host, lifecycleTemplateStore: store)
        let session = try await engine.openTab(url: url)
        #expect(await waitUntil { store.template(for: .disconnected, origin: "https://app.example") != nil })
        await store.flushPersistence()
        await engine.closeTab(session)
        await engine.shutdown()

        let offlineHost = LocalVMLMockHost()
        offlineHost.setSimulatedOffline(true)
        let nextStart = FyreEngine(host: offlineHost, lifecycleTemplateStore: makeStore())
        let tab = try await nextStart.openTab(url: url)
        #expect(await waitUntil { tab.lastNavigationFailure != nil })
        tab.debugDiagnostics.removeAll()
        await expectMatch(FyreView(session: tab), size: CGSize(width: 300, height: 200)) {
            SwiftUI.Text("No connection")
                .font(.largeTitle)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background)
        }
        await nextStart.shutdown()
    }
}
