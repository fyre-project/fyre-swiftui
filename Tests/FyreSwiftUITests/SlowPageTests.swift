#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// While a page has not answered yet, its attributes still have the old values. It hears of every change nevertheless.
@MainActor
@Suite("Slow pages", .oneAtATime)
struct SlowPageTests {
    @Test("The page hears that the user goes back to the field that has the focus in its attributes", arguments: [true, false])
    func focus(isOneValue: Bool) async throws {
        let page = try await Page(isOneValue ? """
        <VStack>
            <TextField focus="name" style="focused(attr(focus), equals: 'name')"/>
            <TextField focus="name" style="focused(attr(focus), equals: 'mail')"/>
        </VStack>
        """ : """
        <VStack>
            <TextField focus="true" style="focused(attr(focus))"/>
            <TextField focus="false" style="focused(attr(focus))"/>
        </VStack>
        """)
        let ids = page.elements("TextField").map(\.id)
        #expect(await waitUntil { page.session.pendingFocusNodeID == ids[0] })

        var expected: [String] = []
        for index in [1, 0, 1, 0] {
            page.window.window.makeFirstResponder(page.fields[index])
            let lost = "\(ids[1 - index]) change " + (isOneValue ? "null" : "false")
            let gained = "\(ids[index]) change " + (isOneValue ? ["\"name\"", "\"mail\""][index] : "true")
            expected += [lost, gained]
            // A page with one value for both fields has to hear last who has the focus.
            let isHeard = await waitUntil { isOneValue ? page.events == expected : page.events.sorted() == expected.sorted() }
            #expect(isHeard, "\(page.events)")
        }
        await page.settle()
        #expect(page.events.count == expected.count)
        await page.close()
    }

    @Test("The page hears that the user closes a sidebar and opens it again, and its late answers do not close it")
    func columns() async throws {
        let page = try await Page("""
        <NavigationSplitView columnVisibility="all">
            <Text template="sidebar">Side</Text><Text template="detail">Main</Text>
        </NavigationSplitView>
        """, size: CGSize(width: 800, height: 400))
        let node = try #require(page.elements("NavigationSplitView").first)
        #expect(await waitUntil { page.sidebar?.isCollapsed == false })
        for isCollapsed in [true, false] {
            page.splitViewController?.toggleSidebar(nil)
            #expect(await waitUntil { page.sidebar?.isCollapsed == isCollapsed })
        }
        #expect(await waitUntil { page.events.count == 2 })
        await page.settle()
        #expect(page.events == [#""detailOnly""#, #""all""#].map { "\(node.id) change \($0)" })

        for answer in ["detailOnly", "all"] { await page.set("columnVisibility", of: node, to: answer) }
        #expect(await waitUntil { page.sidebar?.isCollapsed == false })
        await page.settle()
        #expect(page.sidebar?.isCollapsed == false)
        // It has only done what the page wanted.
        #expect(page.events.count == 2)
        await page.close()
    }

    @Test("The page hears each change of a value that it has not answered yet")
    func values() async throws {
        let page = try await Page(#"<VStack open="false" item="a" focus="a"/>"#)
        let node = try #require(page.elements("VStack").first)
        let session = page.session

        /// Writes the value of the page and another one, as SwiftUI does when the user goes back and forth.
        func check<Value, Attribute>(
            _ name: String, _ binding: (NodeAttributeReference<Attribute>) -> Binding<Value>, other: Value, _ events: [String]
        ) async {
            page.forget()
            let binding = binding(NodeAttributeReference(attributeName: name))
            let first = binding.wrappedValue
            for value in [first, other, first, first, other, other] { binding.wrappedValue = value }
            await page.settle()
            // A page that has not answered may have missed the last one, so it hears that twice.
            let expected = [events[1], events[0], events[1], events[1]].map { "\(node.id) \($0)" }
            #expect(page.events == expected, "\(name): \(page.events)")

            // The page answers, so it knows the value.
            let old = node.attributeValue(for: name) ?? ""
            await page.set(name, of: node, to: "answer")
            await page.set(name, of: node, to: old)
            page.forget()
            binding.wrappedValue = first
            await page.settle()
            #expect(page.events == [], "\(name)")
        }
        await check("open", { (open: NodeAttributeReference<Bool>) in open.changeBinding(node: node, session: session) },
                    other: true, ["change false", "change true"])
        await check("open", { (open: NodeAttributeReference<Bool>) in open.presentationBinding(node: node, session: session) },
                    other: true, ["dismiss false", "change true"])
        await check("item", { (item: NodeAttributeReference<String>) in item.changeBinding(node: node, session: session) },
                    other: "b", [#"change "a""#, #"change "b""#])
        await check("item", { (item: NodeAttributeReference<String?>) in item.changeBinding(node: node, session: session) },
                    other: nil, [#"change "a""#, "change null"])
        await check("focus", { (focus: NodeAttributeReference<String?>) in focus.focusBinding(node: node, session: session) },
                    other: nil, [#"change "a""#, "change null"])
        await check("focus", { (focus: NodeAttributeReference<String?>) in
            focus.focusBinding(equals: "a", node: node, session: session)
        }, other: nil, [#"change "a""#, "change null"])
        await page.close()
    }
}

/// A page in a window, whose engine only answers when a test wants it.
@MainActor
private final class Page {
    let session: FyreTabSession
    let window: HostedWindow<FyreView>
    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private var forgotten = 0
    private var questions = 0

    init(_ vml: String, size: CGSize = CGSize(width: 300, height: 200)) async throws {
        engine = FyreEngine(host: host)
        session = try await engine.openTab()
        var nextID: FyreNodeID = 1
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: try LocalVMLParser.parse(
                "<vml><body>\(vml)</body></vml>", manifest: .standard, startingNodeID: &nextID
            )),
        ])
        window = HostedWindow(FyreView(session: session), size: size)
        #expect(await waitUntil { self.session.hasRenderedBody && self.window.hasAppeared })
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    func elements(_ name: String) -> [FyreNode] {
        var found: [FyreNode] = []
        var nodes = [session.store.root].compactMap(\.self)
        while let node = nodes.popLast() {
            if node.tagName == name { found.append(node) }
            nodes += node.children.reversed()
        }
        return found
    }

    /// The text fields from top to bottom.
    var fields: [NSTextField] {
        all(NSTextField.self).filter(\.isEditable)
            .sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
    }

    var splitViewController: NSSplitViewController? {
        all(NSSplitView.self).lazy.compactMap { $0.delegate as? NSSplitViewController }.first
    }

    var sidebar: NSSplitViewItem? { splitViewController?.splitViewItems.first }

    private func all<V: NSView>(_ type: V.Type) -> [V] {
        var found: [V] = []
        var views = [window.hosting as NSView]
        while let view = views.popLast() {
            if let match = view as? V { found.append(match) }
            views += view.subviews
        }
        return found
    }

    func set(_ attribute: String, of node: FyreNode, to value: String) async {
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: attribute, value: value)])
        #expect(await waitUntil { node.attributeValue(for: attribute) == value })
    }

    /// Everything that the page has heard until now does not count any more.
    func forget() { forgotten = host.recordedInputs.count }

    /// Waits until the page has heard everything that has happened so far.
    func settle() async {
        questions += 1
        let last = "last \(questions)"
        session.dispatchCustomEvent(1, name: last)
        #expect(await waitUntil {
            self.host.recordedInputs.contains { $0.event == .customEvent(nodeID: 1, name: last, detailJSON: nil) }
        })
    }

    /// Which elements have heard of a new value of an attribute, by which event, and what it is.
    var events: [String] {
        host.recordedInputs.dropFirst(forgotten).compactMap { input in
            guard case .customEvent(let nodeID, let name, let detail?, _) = input.event,
                  let value = detail.wholeMatch(of: /\{"attribute":"\w+","value":(.*)\}/)?.1 else { return nil }
            return "\(nodeID) \(name) \(value)"
        }
    }
}
#endif
