import Foundation
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Some attributes of an element only work on some systems, or only in their newer versions. `CoverageTests` checks which ones.
@MainActor
@Suite("Attributes that this system does not have", .oneAtATime)
struct MissingAttributeTests {
    /// A page that has loaded in a tab without a window, and what its author reads.
    @MainActor
    private struct Page {
        let host = LocalVMLMockHost()
        let engine: FyreEngine
        let session: FyreTabSession

        init(_ vml: String, registry: FyreElementRegistry) async throws {
            host.registerRoute("/page", vml: vml)
            engine = FyreEngine(host: host, registry: registry)
            session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
            #expect(await waitUntil { session.store.root != nil })
        }

        func messages() async -> [String] {
            _ = await waitUntilStill { session.debugDiagnostics.count }
            return session.debugDiagnostics.filter { $0.code == "FYRE-ATTR-001" }.map(\.message)
        }
    }

    /// A registry of a system that has none of the attributes that some systems do not have.
    private func registryWithoutThem() -> FyreElementRegistry {
        let registry = FyreElementRegistry.standard()
        registry.missingAttributes = FyreElementRegistry.attributesOfSomeSystems.filter { registry.elementDescriptor(for: $0.key) != nil }
        return registry
    }

    @Test("The author reads once for each attribute of an element that this system does not have it")
    func message() async throws {
        let page = try await Page("""
        <TabView id="tabs">
            <Tab title="Orders" badge="3" disabled data-note="new" color="red"><Text badge="3">Body</Text></Tab>
        </TabView>
        """, registry: registryWithoutThem())
        var messages = await page.messages()
        #expect(messages.count == 2, "\(messages)")
        let system = FyreTargetPlatform.runningSystem
        for text in [#"badge="3""#, #"disabled="""#] {
            #expect(messages.contains { $0.contains("Ignored \(text), because <Tab> has no such attribute on \(system).") }, "\(messages)")
        }

        let tab = try #require(page.session.store.root?.descendant { $0.tagName == "Tab" })
        page.host.emitOps(tabID: page.session.id, ops: [.setAttribute(nodeID: tab.id, name: "badge", value: "4")])
        #expect(await waitUntil { tab.attributes["badge"] == "4" })
        messages = await page.messages()
        #expect(messages.count == 2, "\(messages)")
        await page.engine.shutdown()
    }

    @Test("An attribute that a script adds later gives the same message")
    func laterAttribute() async throws {
        let page = try await Page(#"<TabView><Tab title="Orders"><Text>Body</Text></Tab></TabView>"#, registry: registryWithoutThem())
        #expect(await page.messages().isEmpty)
        let tab = try #require(page.session.store.root?.descendant { $0.tagName == "Tab" })
        page.host.emitOps(tabID: page.session.id, ops: [.setAttribute(nodeID: tab.id, name: "badge", value: "4")])
        #expect(await waitUntil { tab.attributes["badge"] == "4" })
        let messages = await page.messages()
        #expect(messages.count == 1 && messages[0].contains(#"Ignored badge="4""#), "\(messages)")
        await page.engine.shutdown()
    }

    @Test("An attribute that asks for nothing gives no message, and neither does the element of an app with the same name", arguments: [false, true])
    func silence(isOfApp: Bool) async throws {
        let registry = registryWithoutThem()
        if isOfApp { registry.registerView("Tab") { _ in SwiftUI.Text("Tab") } }
        let vml = isOfApp ? #"<Tab badge="3" disabled="true"/>"# : #"<TabView><Tab title="A" badge="" disabled="false"><Text>A</Text></Tab></TabView>"#
        let page = try await Page(vml, registry: registry)
        let messages = await page.messages()
        #expect(messages.isEmpty, "\(messages)")
        await page.engine.shutdown()
    }

    @Test("Here, only the attributes that this system does not have give a message")
    func onThisSystem() async throws {
        let registry = FyreElementRegistry.standard()
        for (tag, names) in FyreElementRegistry.attributesOfSomeSystems where registry.elementDescriptor(for: tag) != nil {
            let page = try await Page("<\(tag) \(names.map { "\($0)=\"true\"" }.joined(separator: " "))>A</\(tag)>", registry: .standard())
            let told = await page.messages().filter { $0.contains("has no such attribute on") }
            #expect(told.count == registry.missingAttributes[tag, default: []].count, "\(tag): \(told)")
            await page.engine.shutdown()
        }
    }
}

private extension FyreNode {
    /// The first element in this one that `isIt` finds.
    func descendant(where isIt: (FyreNode) -> Bool) -> FyreNode? {
        for child in children {
            if isIt(child) { return child }
            if let found = child.descendant(where: isIt) { return found }
        }
        return nil
    }
}
