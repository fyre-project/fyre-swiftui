import Foundation
import SwiftUI
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

@Suite("Whose offline screen is kept, and how it looks after the next start", .oneAtATime)
@MainActor
struct OfflineScreenTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "fyre-screens-\(UUID().uuidString)")

    private func makeStore() -> FyreLifecycleTemplateStore {
        FyreLifecycleTemplateStore(cacheDirectory: folder)
    }

    @Test("A screen belongs to the site of its page, not to the site before")
    func screenOfTheNextSite() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = ProgrammaticMockHost()
        let store = makeStore()
        let engine = FyreEngine(host: host, lifecycleTemplateStore: store)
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
        #expect(makeStore().template(for: .disconnected, origin: "https://bank.example") == nil)
        await engine.shutdown()
    }

    @Test("A page can clear the screens of its site, and only those")
    func clearedScreens() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = ProgrammaticMockHost()
        let store = makeStore()
        let engine = FyreEngine(host: host, lifecycleTemplateStore: store)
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
        let nextStart = makeStore()
        #expect(nextStart.template(for: .disconnected, origin: "https://app.example") == nil)
        #expect(nextStart.template(for: .disconnected, origin: "https://other.example") != nil)
        await engine.shutdown()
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
