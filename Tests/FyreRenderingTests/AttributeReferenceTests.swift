#if os(macOS) || os(iOS)
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import SwiftUI
import Synchronization
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Sheets, alerts, searches and the focus follow an attribute that an engine sends, and only the page changes it.
@MainActor
@Suite("Modifiers that read an attribute by themselves", .oneAtATime)
struct AttributeReferenceTests {
    enum Source: CaseIterable {
        case styleAttribute, stylesheet
    }

    #if os(macOS)
    enum Layer: String, CaseIterable {
        case sheet, popover, inspector, alert, confirmationDialog, navigationDestination, findNavigator

        var content: String {
            self == .findNavigator ? #"<TextEditor value="Text" />"# : Page.defaultContent
        }

        func style(isPresented: String) -> String {
            switch self {
            case .findNavigator: "findNavigator(isPresented: \(isPresented))"
            case .sheet, .popover, .inspector: "\(rawValue)(isPresented: \(isPresented), content: :inside)"
            case .alert, .confirmationDialog: "\(rawValue)('Title', isPresented: \(isPresented), actions: :inside)"
            case .navigationDestination: "\(rawValue)(isPresented: \(isPresented), destination: :inside)"
            }
        }
    }

    @Test("The page opens it, the user closes it, and it stays closed until the page opens it again", arguments: Layer.allCases, [
        (Source.styleAttribute, "attr(open)"), (.stylesheet, "attr(open type(boolean), false)"),
    ])
    func opensAndCloses(layer: Layer, form: (source: Source, value: String)) async throws {
        let page = try await Page(
            #"open="0""#, style: layer.style(isPresented: form.value), in: form.source, content: layer.content
        )
        await page.settle()
        #expect(!page.isOpen(layer))

        page.set("open", to: "true")
        #expect(await waitUntil { page.isOpen(layer) })
        await page.finishAnimation(of: layer)
        try page.close(layer)
        let dismissal = [#"dismiss {"attribute":"open","value":false} user"#]
        #expect(await waitUntil { page.events == dismissal }, "\(page.events)")
        #expect(await waitUntil { !page.isOpen(layer) })
        #expect(page.attribute("open") == "true")
        page.set("other", to: "new")
        await page.settle()
        await page.finishAnimation(of: layer)
        #expect(!page.isOpen(layer))

        page.set("open", to: "false")
        await page.settle()
        page.set("open", to: "1")
        #expect(await waitUntil { page.isOpen(layer) })
        await page.finishAnimation(of: layer)
        page.set("open", to: nil)
        #expect(await waitUntil { !page.isOpen(layer) })
        await page.settle()
        #expect(page.events == dismissal, "\(page.events)")
        await page.close()
    }

    /// SwiftUI says when an inspector is fully open, also if an app has closed it in the meantime.
    @Test("An inspector does not stay open if the page closes it while it opens, and the page hears of nothing")
    func closesAnOpeningInspector() async throws {
        let page = try await Page("", style: Layer.inspector.style(isPresented: "attr(open)"), in: .styleAttribute)
        await page.settle()
        for _ in 0..<2 {
            page.set("open", to: "true")
            #expect(await waitUntil { page.isOpen(.inspector) })
            page.set("open", to: nil)
            #expect(await waitUntil { !page.isOpen(.inspector) })
            await page.finishAnimation(of: .inspector)
            #expect(!page.isOpen(.inspector))
        }
        #expect(page.events.isEmpty, "\(page.events)")
        await page.close()
    }

    @Test("The value, the type and the fallback say whether it is open", arguments: Source.allCases, [
        ("open", "attr(open)", true), (#"open="open""#, "attr(open)", false), (#"open="open""#, "attr(open type(boolean))", true),
        (#"open="0""#, "attr(open type(boolean), true)", false), (#"open="maybe""#, "attr(open, true)", true),
        ("", "attr(open)", false), ("", "attr(open, true)", true),
    ])
    func value(source: Source, form: (attribute: String, value: String, isOpen: Bool)) async throws {
        let page = try await Page(form.attribute, style: Layer.sheet.style(isPresented: form.value), in: source)
        await page.settle()
        if form.isOpen {
            #expect(await waitUntil { page.isOpen(.sheet) })
        } else {
            #expect(!page.isOpen(.sheet))
        }
        await page.close()
    }

    @Test("A search shows the text of the page, which hears what the user types", arguments: Source.allCases)
    func search(source: Source) async throws {
        let page = try await Page("", style: "searchable(text: attr(query, 'milk'))", in: source)
        #expect(await waitUntil { page.searchField?.stringValue == "milk" })
        page.set("query", to: "tea")
        #expect(await waitUntil { page.searchField?.stringValue == "tea" })

        page.window.window.makeFirstResponder(page.searchField)
        page.searchField?.currentEditor()?.selectedRange = NSRange(location: 3, length: 0)
        page.window.press("s")
        #expect(await waitUntil { page.events == [#"input {"attribute":"query","value":"teas"} user"#] }, "\(page.events)")
        #expect(page.attribute("query") == "tea")
        page.leaveField()
        #expect(await waitUntil { page.searchField?.stringValue == "tea" })
        await page.close()
    }

    @Test("The page moves the focus, and hears when the user leaves", arguments: Source.allCases, [
        ("focused(attr(focus))", "true", "false"), ("focused(attr(focus), equals: 'name')", "name", "null"),
        ("searchFocused(attr(focus))", "true", "false"), ("searchFocused(attr(focus), equals: 'name')", "name", "null"),
    ])
    func focus(source: Source, form: (style: String, value: String, left: String)) async throws {
        let isSearch = form.style.hasPrefix("search")
        let page = try await Page(
            #"focus="\#(form.left)" value="""#,
            style: (isSearch ? "searchable(text: attr(query)); " : "") + form.style,
            in: source,
            tag: isSearch ? "VStack" : "TextField"
        )
        await page.settle()
        #expect(!page.isInField(search: isSearch))
        for _ in 0..<2 {
            page.set("focus", to: form.value)
            guard await page.getsFocus(search: isSearch) else { break }
            await page.settle()
            page.forgetEvents()
            page.leaveField()
            let change = "change focus=\(form.left)"
            #expect(await waitUntil { page.changes == [change] }, "\(page.events)")
            #expect(page.attribute("focus") == form.value)
            await page.settle()
            #expect(!page.isInField(search: isSearch))
            page.set("focus", to: form.left)
            await page.settle()
        }
        await page.close()
    }

    @Test("Without the attribute, the fallback says where the focus is", arguments: [
        "focused(attr(focus, true))", "focused(attr(focus, 'name'), equals: 'name')",
    ])
    func focusFallback(style: String) async throws {
        let page = try await Page(#"value="""#, style: style, in: .stylesheet, tag: "TextField")
        _ = await page.getsFocus()
        await page.close()
    }

    @Test("The default focus moves the focus to the field with that value, and the attribute does, too")
    func defaultFocus() async throws {
        let page = try await Page(
            #"focus="""#, style: "defaultFocus(attr(focus), 'name')", in: .styleAttribute,
            content: """
            <TextField value="" focus="" style="focused(attr(focus), equals: 'mail')" />
            <TextField value="" focus="" style="focused(attr(focus), equals: 'name')" />
            """
        )
        await page.settle()
        page.set("focus", to: "name")
        guard await page.getsFocus() else { return await page.close() }
        await page.settle()
        #expect(page.events.isEmpty)
        page.leaveField()
        #expect(await waitUntil { page.changes == ["change focus=null"] }, "\(page.events)")
        #expect(page.attribute("focus") == "name")
        await page.settle()
        #expect(!page.isInField(search: false))

        // SwiftUI only looks for the default focus when the focus comes in. No test can make its window the key window,
        // so the attribute brings it in here. SwiftUI then prefers the default.
        page.forgetEvents()
        page.set("focus", to: "mail")
        guard await page.getsFocus() else { return await page.close() }
        #expect(await waitUntil { page.changes == ["change focus=name"] }, "\(page.events)")
        await page.close()
    }

    @Test("The page scrolls to a row by its id")
    func scrollPosition() async throws {
        let rows = (0..<50).map { #"<Text id="row-\#($0)" style="frame(height: 40)">Row \#($0)</Text>"# }.joined()
        let page = try await Page(
            #"row="row-0""#, style: "scrollPosition(id: attr(row), anchor: .top)", in: .styleAttribute,
            content: #"<LazyVStack style="scrollTargetLayout()">\#(rows)</LazyVStack>"#, tag: "ScrollView"
        )
        await page.settle()
        page.set("row", to: "row-30")
        #expect(await waitUntil { page.scrollOffset > 1000 })
        await page.close()
    }
    #else
    @Test("The page opens and closes a sheet and a cover", arguments: ["sheet", "fullScreenCover"], [
        (Source.styleAttribute, "attr(open)"), (.stylesheet, "attr(open type(boolean), false)"),
    ])
    func opensAndCloses(layer: String, form: (source: Source, value: String)) async throws {
        let page = try await Page(
            #"open="0""#, style: "\(layer)(isPresented: \(form.value), content: :inside)", in: form.source
        )
        await page.settle()
        let presented = { page.window.window.rootViewController?.presentedViewController }
        #expect(presented() == nil)
        for value in ["true", "1"] {
            page.set("open", to: value)
            #expect(await waitUntil { presented().map { !$0.isBeingPresented } ?? false })
            page.set("open", to: "false")
            #expect(await waitUntil { presented() == nil })
        }
        await page.settle()
        #expect(page.events.isEmpty)
        await page.close()
    }

    /// Regression test for #516: on iPadOS 26, a closure-backed presentation Binding passed to
    /// `.inspector(isPresented:)` around a selectable `<Table>` inside a `<NavigationStack>` or
    /// sidebar-adaptable `<TabView>` causes an infinite 100% CPU `FocusedValue` / `setRootView` loop.
    @Test("A selectable table inside an inspector settles without looping", arguments: [false, true])
    func selectableTableInsideInspector(inTabView: Bool) async throws {
        let host = LocalVMLMockHost()
        let table = """
        <Table id="tbl" selection="r1">
            <TableColumn title="ID" />
            <TableColumn title="Name" />
            <TableRow tag="r1"><Text>r1</Text><Text>Alpha</Text></TableRow>
            <TableRow tag="r2"><Text>r2</Text><Text>Beta</Text></TableRow>
        </Table>
        """
        let body: String = if inTabView {
            """
            <TabView selection="desk" style="tabViewStyle(.sidebarAdaptable)">
                <Tab title="Desk" systemImage="film" value="desk">
                    <VStack id="it" open="false" style="inspector(isPresented: attr(open), content: :inside)">
                        <NavigationStack>\(table)</NavigationStack>
                        <Text id="insp-text" template="inside">Inspector Body</Text>
                    </VStack>
                </Tab>
            </TabView>
            """
        } else {
            """
            <NavigationStack>
                <VStack id="it" open="false" style="inspector(isPresented: attr(open), content: :inside)">
                    \(table)
                    <Text id="insp-text" template="inside">Inspector Body</Text>
                </VStack>
            </NavigationStack>
            """
        }
        host.registerRoute("/", vml: "<!doctype swiftui+vml><vml><body>\(body)</body></vml>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/")!)
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        #expect(await waitUntil { session.hasRenderedBody })
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 1024, height: 768))
        defer { window.close() }
        let tableNode = try #require(session.store.root?.descendant(withID: "tbl"))
        #expect(await waitUntil {
            guard window.hasAppeared, let box = session.geometry.layoutBox(for: tableNode.id) else { return false }
            return box.width > 0 && box.height > 0
        })
        #expect(await waitUntilStill { session.geometry.layoutBox(for: tableNode.id) } != nil)

        // Toggling the attribute must still open and close the inspector cleanly via the stable binding.
        func findInspectorColumn(in controller: UIViewController?) -> UIViewController? {
            guard let controller else { return nil }
            if let split = controller as? UISplitViewController,
               let inspector = split.viewController(for: .inspector)
            {
                return inspector
            }
            return controller.children.lazy.compactMap(findInspectorColumn(in:)).first
                ?? findInspectorColumn(in: controller.presentedViewController)
        }
        func inspectorIsOpen() -> Bool {
            if let inspector = findInspectorColumn(in: window.window.rootViewController) {
                return inspector.viewIfLoaded?.window != nil
            }
            return window.window.rootViewController?.presentedViewController != nil
        }

        let opener = try #require(session.store.root?.descendant(withID: "it"))
        #expect(!inspectorIsOpen())
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: opener.id, name: "open", value: "true")])
        #expect(await waitUntil { inspectorIsOpen() })
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: opener.id, name: "open", value: "false")])
        #expect(await waitUntil { !inspectorIsOpen() })
        #expect(session.debugDiagnostics.isEmpty, "\(session.debugDiagnostics.map(\.message))")
        await engine.shutdown()
    }
    #endif
}

/// A page of the engine, in a window. The element with the id "it" has the style.
@MainActor
private final class Page {
    nonisolated static let defaultContent = #"<Text>Page</Text><Button template="inside">Inside</Button>"#

    let window: HostedWindow<FyreView>
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let nodeID: FyreNodeID
    private let marker: FyreSubtreeNode
    private let heard = HeardEvents()
    private var changeCount = 0

    init(
        _ attributes: String,
        style: String,
        in source: AttributeReferenceTests.Source,
        content: String = defaultContent,
        tag: String = "VStack"
    ) async throws {
        let isInStylesheet = source == .stylesheet
        host.registerRoute("/", vml: """
        <!doctype swiftui+vml>
        <vml>
            <head>\(isInStylesheet ? "<style type=\"text/swiftui+vss\">#it { \(style); }</style>" : "")</head>
            <body>
                <\(tag) id="it" \(attributes) \(isInStylesheet ? "" : "style=\"\(style)\"")>\(content)</\(tag)>
                <Text id="marker">0</Text>
            </body>
        </vml>
        """)
        host.onInput { [heard] _, _, event in heard.add(event) }
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: URL(string: "https://fyre.local/"))
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        let session = session
        #expect(await waitUntil { session.hasRenderedBody })
        let root = try #require(host.currentRoot(for: session.id))
        nodeID = try #require(Self.element("it", in: root)).id
        marker = try #require(Self.element("marker", in: root))
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 900, height: 500))
        let window = window
        #expect(await waitUntil { window.hasAppeared })
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    // MARK: The page

    func set(_ name: String, to value: String?) {
        host.emitOps(tabID: session.id, ops: [
            value.map { .setAttribute(nodeID: nodeID, name: name, value: $0) } ?? .removeAttribute(nodeID: nodeID, name: name),
        ])
    }

    /// What the attribute is for the engine.
    func attribute(_ name: String) -> String? {
        host.currentRoot(for: session.id).flatMap { Self.element("it", in: $0) }?.attributes[name]
    }

    /// What the element hears, with the details and "user" if it is from the user.
    var events: [String] { heard.events(of: nodeID) }

    /// The new values in the `change` events. Their JSON has no fixed order.
    var changes: [String] {
        events.compactMap { event in
            guard event.hasPrefix("change "), let end = event.lastIndex(of: "}") else { return nil }
            let detail = try? JSONSerialization.jsonObject(with: Data(event[...end].dropFirst("change ".count).utf8))
            guard let detail = detail as? [String: Any], let name = detail["attribute"], let value = detail["value"] else { return nil }
            return "change \(name)=\(value is NSNull ? "null" : value as? Bool == false ? "false" : "\(value)")"
        }
    }

    func forgetEvents() { heard.forget() }

    /// Waits until everything that has happened so far shows, and the engine has heard of it.
    func settle() async {
        for _ in 0..<2 {
            changeCount += 1
            let text = "\(changeCount)"
            host.emitOps(tabID: session.id, ops: [.setText(nodeID: marker.children[0].id, text: text)])
            let isShown = await waitUntil { self.session.geometry.renderedText(for: self.marker.id) == text }
            #expect(isShown)
            session.dispatchCustomEvent(marker.id, name: "settled", detailJSON: text)
            let isHeard = await waitUntil { self.heard.settledText == text }
            #expect(isHeard)
        }
    }

    private static func element(_ id: String, in root: FyreSubtreeNode) -> FyreSubtreeNode? {
        root.attributes["id"] == id ? root : root.children.lazy.compactMap { element(id, in: $0) }.first
    }

    #if os(macOS)
    // MARK: What is on the screen

    func isOpen(_ layer: AttributeReferenceTests.Layer) -> Bool {
        switch layer {
        case .inspector: inspector?.isCollapsed == false
        case .navigationDestination: backButton != nil
        case .findNavigator: editor?.isFindBarVisible == true
        default: layerWindow != nil
        }
    }

    /// Waits until nothing moves any more. SwiftUI does not close what is still opening.
    func finishAnimation(of layer: AttributeReferenceTests.Layer) async {
        _ = await waitUntilStill { () -> CGRect? in
            guard layer == .inspector, let inspector = self.inspector, !inspector.isCollapsed else {
                return self.layerWindow?.frame ?? .zero
            }
            // An inspector slides in from outside the window.
            let view = inspector.viewController.view
            let frame = view.convert(view.bounds, to: nil)
            return frame.maxX > self.window.hosting.bounds.width ? nil : frame
        }
        await settle()
    }

    /// Closes the layer as the user does.
    func close(_ layer: AttributeReferenceTests.Layer) throws {
        switch layer {
        case .sheet, .popover: layerWindow?.cancelOperation(nil)
        case .alert, .confirmationDialog: try #require(button(in: layerWindow)).performClick(nil)
        case .inspector: inspector?.isCollapsed = true
        case .navigationDestination: _ = try #require(backButton).press()
        case .findNavigator:
            let item = NSMenuItem()
            item.tag = NSTextFinder.Action.hideFindInterface.rawValue
            (editor?.documentView as? NSTextView)?.performTextFinderAction(item)
        }
    }

    /// The window of a sheet, a popover or an alert.
    private var layerWindow: NSWindow? {
        let main = window.window
        return NSApp.windows.first { $0.isVisible && ($0.sheetParent === main || $0.parent === main) }
    }

    private var inspector: NSSplitViewItem? {
        views(NSSplitView.self).lazy.compactMap { $0.delegate as? NSSplitViewController }
            .flatMap(\.splitViewItems).first { $0.behavior == .inspector }
    }

    private var editor: NSScrollView? { views(NSScrollView.self).first { $0.documentView is NSTextView } }

    private var backButton: AccessibilityElement? {
        window.toolbarAccessibilityElements.flatMap(\.all).first { $0.label == "Back" }
    }

    private func button(in window: NSWindow?) -> NSButton? {
        views(NSButton.self, in: window?.contentView).first { $0.title == "Inside" }
    }

    var searchField: NSSearchField? { views(NSSearchField.self).first }

    var scrollOffset: CGFloat { views(NSScrollView.self).first?.contentView.bounds.minY ?? 0 }

    /// Whether the page can move the focus into its field.
    func getsFocus(search: Bool = false) async -> Bool {
        let hasFocus = await waitUntil { self.isInField(search: search) }
        #expect(hasFocus)
        return hasFocus
    }

    /// Whether the keyboard writes into the search field, or into the last field, which has the style `focused`.
    func isInField(search: Bool) -> Bool {
        guard let field = (window.window.firstResponder as? NSTextView)?.delegate as? NSTextField else { return false }
        return search ? field is NSSearchField : field === views(NSTextField.self).filter(\.isEditable).last
    }

    func leaveField() {
        window.window.makeFirstResponder(nil)
    }

    /// The views of a type, from top to bottom.
    private func views<View: NSView>(_ type: View.Type, in root: NSView? = nil) -> [View] {
        var rest = [root ?? window.window.contentView?.superview].compactMap(\.self)
        var found: [View] = []
        while let view = rest.popLast() {
            if let view = view as? View { found.append(view) }
            rest += view.subviews
        }
        return found.sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
    }
    #endif
}

private final class HeardEvents: Sendable {
    private let state = Mutex<(events: [(nodeID: FyreNodeID, text: String)], settledText: String?)>(([], nil))

    func events(of nodeID: FyreNodeID) -> [String] {
        state.withLock { $0.events.filter { $0.nodeID == nodeID }.map(\.text) }
    }
    var settledText: String? { state.withLock(\.settledText) }

    func add(_ event: FyreInputEvent) {
        guard case let .customEvent(nodeID, name, detail, isFromUser) = event else { return }
        state.withLock {
            if name == "settled" {
                $0.settledText = detail
            } else {
                $0.events.append((nodeID, "\(name) \(detail ?? "")" + (isFromUser ? " user" : "")))
            }
        }
    }

    func forget() { state.withLock { $0.events = [] } }
}
#endif
