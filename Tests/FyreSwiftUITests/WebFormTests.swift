#if os(macOS)
import AppKit
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// The engine does the work of a form. These tests show that it hears what the user does, and that the client does what it
/// asks for. `FormDataTests` has every kind of control.
@MainActor
@Suite("Forms that send something", .oneAtATime)
struct WebFormTests {
    // MARK: Sending

    @Test("Return in a field works as a tap on the first submit button", arguments: ["TextField", "SecureField"])
    func returnKey(control: String) async throws {
        let page = try await FormPage("""
        <WebForm action="/send" method="post">
            <\(control) id="field" name="name" />
            <Button name="way" value="none">Help</Button>
            <Button type="submit" name="way" value="first">Send</Button>
            <Button type="submit" name="way" value="second">Send and Print</Button>
        </WebForm>
        """)
        try await page.type("Ada", into: "field")
        page.window.press(.return)
        #expect(await page.sent(1) == ["name=Ada&way=first"])
        await page.close()
    }

    @Test("A <HelpLink> in a form is a plain button, and never sends it")
    func helpLink() async throws {
        let page = try await FormPage("""
        <WebForm action="/send" method="post">
            <TextField name="name" value="Ada" />
            <HelpLink id="help" type="submit" name="way" value="help" />
            <Button id="send" type="submit" name="way" value="send">Send</Button>
        </WebForm>
        """)
        try await page.press("help")
        try await page.settle(with: "help")
        try await page.press("send")
        #expect(await page.sent(1) == ["name=Ada&way=send"])
        await page.close()
    }

    @Test("If Return also presses the submit button, the form is sent once", arguments: [
        """
        <WebForm action="/send" method="post">
            <TextField name="name" value="Ada" />
            <Button type="submit" name="way" value="first">Send</Button>
            <Button type="submit" name="way" value="default" style="keyboardShortcut(.defaultAction)">Send and Print</Button>
        </WebForm>
        """,
        """
        <VStack open="true" style="alert('Name?', isPresented: attr(open), actions: :content)">
            <Text>Page</Text>
            <WebForm template="content" action="/send" method="post">
                <TextField name="name" value="Ada" /><Button type="submit" name="way" value="default">OK</Button>
            </WebForm>
        </VStack>
        """,
    ])
    func returnKeyAndDefaultButton(vml: String) async throws {
        let page = try await FormPage(vml)
        if vml.contains("alert") {
            #expect(await waitUntil { page.isOpen })
            await page.finishAnimation()
        }
        let window = page.openedWindow ?? page.window.window
        let field = try #require(page.views(NSTextField.self, in: window).first { $0.isEditable })
        #expect(window.makeFirstResponder(field))
        page.window.send(.keyDown, typing: "\r", keyCode: 36, to: window)
        #expect(await page.sent(1) == ["name=Ada&way=default"])
        // A second one would come before this page.
        page.session.navigate(to: page.address("/last"))
        #expect(await waitUntil { page.texts == ["Last"] })
        #expect(page.requests.count == 1)
        await page.close()
    }

    /// The first page can be in the same native stack as the one in front of it, or alone behind it.
    @Test("Return does not press the default button of a page behind the form", arguments: ["NavigationStack", "TabView"])
    func defaultButtonBehindForm(container: String) async throws {
        let button = "<Button id='behind' style='keyboardShortcut(.defaultAction)'>Behind</Button>"
        let page = try await FormPage(
            container == "TabView"
                ? "<TabView><Tab title='A' value='a'><NavigationStack>\(button)</NavigationStack></Tab></TabView>"
                : "<NavigationStack>\(button)</NavigationStack>",
            next: "<NavigationStack>\(Self.form)</NavigationStack>"
        )
        page.session.navigate(to: page.address("/next"), presentationHint: .push)
        #expect(await waitUntil { page.hasNode("field") })
        try await page.type("Ada", into: "field")
        page.window.send(.keyDown, typing: "\r", keyCode: 36)
        #expect(await page.sent(1) == ["name=Ada"])
        await page.close()
    }

    @Test("A form has everything in it: what is hidden or closed, in a toolbar, elsewhere on the page, or of the app itself")
    func controlsOfForm() async throws {
        let page = try await FormPage("""
        <NavigationStack>
            <WebForm id="order" action="/send" style="toolbar(content: :actions)">
                <VStack>
                    <TextField name="token" value="b7Q" hidden="true" />
                    <TextField name="name" value="Ada" />
                    <DisclosureGroup name="group" isExpanded="false">
                        <Text template="label">More</Text>
                        <TextField name="note" value="Soon" />
                    </DisclosureGroup>
                    <Stars id="stars" name="stars" value="4" />
                    <VStack disabled="true"><TextField name="old" value="1" /></VStack>
                </VStack>
                <ToolbarItem template="actions" placement="primaryAction"><Button type="submit">Save</Button></ToolbarItem>
            </WebForm>
            <TextField name="outside" value="2" form="order" />
            <TextField name="other" value="3" />
        </NavigationStack>
        """)
        page.session.editControl(try page.node("stars").id, state: .numeric(value: 5, min: nil, max: nil, step: nil))
        #expect(await waitUntil { page.window.toolbarAccessibilityElements.flatMap(\.all).contains { $0.label == "Save" } })
        let button = page.window.toolbarAccessibilityElements.flatMap(\.all).first { $0.label == "Save" }
        #expect(try #require(button).press())
        #expect(await page.sent(1) == ["token=b7Q&name=Ada&note=Soon&stars=5&outside=2"])
        await page.close()
    }

    @Test("A form around the stack of its page also has the controls in a view that a link opens")
    func formAroundStack() async throws {
        let page = try await FormPage("""
        <WebForm action="/send" method="post" style="toolbar(content: :actions)">
            <NavigationStack><VStack>
                <TextField id="name" name="name" value="Ada" />
                <NavigationLink id="link">
                    <Text>Address</Text>
                    <VStack template="destination">
                        <TextField id="city" name="city" value="London" /><Button id="reset" type="reset">Undo</Button>
                    </VStack>
                </NavigationLink>
            </VStack></NavigationStack>
            <ToolbarItem template="actions"><Button type="submit" name="way" value="save">Save</Button></ToolbarItem>
        </WebForm>
        """)
        try await page.type("Grace", into: "name")
        try await page.press("link")
        #expect(await waitUntil { page.session.hasMountedDestination })
        try await page.type("Paris", into: "city")
        #expect(await waitUntil { page.texts(of: ["name", "city"]) == ["Grace", "Paris"] })
        try await page.press("reset")
        #expect(await waitUntil { page.texts(of: ["name", "city"]) == ["Ada", "London"] })
        try await page.type("Paris", into: "city")
        page.window.press(.return)
        #expect(await page.sent(1) == ["name=Ada&city=Paris&way=save"])
        await page.close()
    }

    @Test("A page that says with 422 what is wrong shows as any other page")
    func wrongValue() async throws {
        let page = try await FormPage(Self.form) { request in
            request.formData.first?.value == "Ada" ? .redirect(to: "/last") : .vml("<VStack><Text>Who?</Text>\(Self.form)</VStack>", status: 422)
        }
        try await page.press("send")
        #expect(await waitUntil { page.texts.first == "Who?" })
        #expect(page.session.lastNavigationError == nil && page.session.debugDiagnostics.isEmpty)
        try await page.type("Ada", into: "field")
        try await page.press("send")
        #expect(await waitUntil { page.texts == ["Last"] })
        await page.close()
    }

    /// A form that asks for a name.
    private nonisolated static let form = """
    <WebForm action="/send" method="post"><VStack>
        <TextField id="field" name="name" /><Button id="send" type="submit">Send</Button>
    </VStack></WebForm>
    """

    // MARK: Sending again

    @Test("Before a form is sent a second time, the user is asked in their own language", arguments: [
        ("en", "Send the form again?", "Send", "Cancel"), ("de", "Formular noch einmal senden?", "Senden", "Abbrechen"),
    ])
    func sendsAgain(language: String, question: String, yes: String, no: String) async throws {
        let page = try await FormPage(Self.form, locale: language) {
            .vml("<Text>Thanks, \($0.formData[0].value ?? "")</Text>")
        }
        try await page.type("Ada", into: "field")
        try await page.press("send")
        #expect(await waitUntil { page.texts == ["Thanks, Ada"] })

        page.session.reload()
        #expect(await waitUntil { page.hasButton(yes) })
        #expect(page.textsOfDialog.contains(question), "\(page.textsOfDialog)")
        page.pressInDialog(no)
        #expect(await waitUntil { page.session.activeDialog == nil && !page.hasButton(yes) })

        page.session.retry()
        #expect(await waitUntil { page.hasButton(yes) })
        #expect(page.requests.count == 1)
        page.pressInDialog(yes)
        #expect(await page.sent(2) == ["name=Ada", "name=Ada"])
        #expect(await waitUntil { page.texts == ["Thanks, Ada"] })
        await page.close()
    }

    @Test("When the network returns, no form is sent again and nobody is asked")
    func networkReturns() async throws {
        let page = try await FormPage(Self.form)
        page.host.setSimulatedOffline(true)
        try await page.press("send")
        #expect(await waitUntil { page.session.lastNavigationError != nil })
        page.host.setSimulatedOffline(false)
        FyreReconnectPolicy.handleReconnect(session: page.session, autoReloadOnReconnect: true)
        // The question would come before this page.
        page.session.navigate(to: page.address("/last"))
        #expect(await waitUntil { page.texts == ["Last"] })
        #expect(page.requests.isEmpty && page.session.activeDialog == nil)
        await page.close()
    }

    // MARK: Going back to the start

    @Test("`reset` also changes the field in which the user is typing")
    func reset() async throws {
        let page = try await FormPage("""
        <WebForm action="/send">
            <TextField id="field" name="name" value="Ada" />
            <TextEditor id="note" name="note" value="Hello" />
            <Toggle id="news" name="news" isOn="true">News</Toggle>
            <TextField id="amount" name="amount" type="number" value="1.5" />
            <Button id="reset" type="reset">Undo</Button>
        </WebForm>
        """)
        try await page.press("news")
        #expect(await waitUntil { (try? page.node("news").controlState) == .checked(false) })
        try await page.type("2.", into: "amount")
        try await page.type("Goodbye", into: "note")
        try await page.type("Grace", into: "field")
        #expect(await waitUntil { page.texts(of: ["field", "note", "amount"]) == ["Grace", "Goodbye", "2"] })
        let editor = try #require(page.window.window.firstResponder as? NSTextView)
        #expect(editor.string == "Grace")

        try await page.press("reset")
        #expect(await waitUntil { editor.string == "Ada" }, "\(editor.string)")
        #expect(page.window.window.firstResponder === editor)
        #expect(page.texts(of: ["field", "note", "amount"]) == ["Ada", "Hello", "1.5"])
        #expect(try page.node("news").controlState == .checked(true))
        // Typing goes on in the text of the page.
        editor.insertText("!", replacementRange: NSRange(location: 3, length: 0))
        #expect(await waitUntil { (try? page.node("field").typedText) == "Ada!" })
        await page.close()
    }

    // MARK: Closing what is around a form

    @Test("A form with `method=\"dialog\"` closes what is around it, and the page hears the value of the button", arguments: [
        "sheet(isPresented: attr(open), content: :content)",
        "popover(isPresented: attr(open), content: :content)",
        "inspector(isPresented: attr(open), content: :content)",
        "alert('Name?', isPresented: attr(open), actions: :content)",
        "confirmationDialog('Name?', isPresented: attr(open), actions: :content)",
    ])
    func dialog(style: String) async throws {
        let page = try await FormPage("""
        <VStack id="opener" open="false" style="\(style)">
            <Text>Page</Text>
            <WebForm template="content" method="dialog" style="interactiveDismissDisabled()">
                <Button id="ok" type="submit" value="yes &amp; no">OK</Button>
            </WebForm>
        </VStack>
        """)
        let ok = try page.node("ok")
        for round in 1...2 {
            page.set("opener", "open", "true")
            #expect(await waitUntil { page.isOpen })
            await page.finishAnimation()

            // A script can also send the form. An alert would close by itself after a tap.
            page.session.activate(ok.id)
            #expect(await waitUntil { page.dismissals.count == round })
            #expect(await waitUntil { !page.isOpen })
            await page.finishAnimation()
            let opener = try page.node("opener").id
            let detail = #"{"attribute":"open","value":false,"returnValue":"yes & no"}"#
            #expect(page.dismissals.last == .customEvent(nodeID: opener, name: "dismiss", detailJSON: detail, isFromUser: false))
            page.set("opener", "open", "false")
        }
        #expect(page.requests.isEmpty)
        await page.close()
    }

    @Test("Only the innermost sheet closes, and none that is closed already")
    func innermostDialog() async throws {
        let sheet = "sheet(isPresented: attr(open), content: :content)"
        let page = try await FormPage("""
        <VStack id="outer" open="true" style="\(sheet)">
            <Text>Page</Text>
            <VStack template="content">
                <VStack id="inner" open="true" style="\(sheet)">
                    <Text>Sheet</Text>
                    <WebForm id="form" template="content" method="dialog"><Button id="ok" type="submit">OK</Button></WebForm>
                </VStack>
            </VStack>
        </VStack>
        """)
        let sheets = { page.window.window.attachedSheet?.attachedSheet }
        #expect(await waitUntil { sheets() != nil })
        for _ in 1...2 { page.session.activate(try page.node("ok").id) }
        #expect(await waitUntil { sheets() == nil })
        try await page.settle(with: "outer")
        let inner = try page.node("inner").id
        #expect(page.dismissals == [
            .customEvent(nodeID: inner, name: "dismiss", detailJSON: #"{"attribute":"open","value":false}"#, isFromUser: false),
        ])
        #expect(page.window.window.attachedSheet != nil)
        page.set("outer", "open", "false")
        #expect(await waitUntil { page.window.window.attachedSheet == nil })
        await page.close()
    }

    @Test("In a sheet that a navigation has opened, a form goes back in the history", arguments: [
        FyrePresentationHint.sheet, .fullScreenCover,
    ])
    func dialogOfNavigation(hint: FyrePresentationHint) async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        for (index, hint) in [nil, hint].enumerated() {
            let url = try #require(URL(string: "https://app.example/\(index)"))
            host.emitNavigation(FyreNavigationEvent(
                tabID: session.id, kind: .committed, url: url, entryIndex: index, entryKey: "\(index)", presentationHint: hint
            ))
            host.emitOps(tabID: session.id, ops: [.resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [
                FyreSubtreeNode(id: 2, kind: .element, tagName: "WebForm", attributes: ["method": "dialog"]),
            ]))])
        }
        #expect(await waitUntil { (session.navigation.activeSheet ?? session.navigation.activeFullScreenCover) != nil })
        host.emitDismissal(FyreDismissal(tabID: session.id, nodeID: 2, returnValue: "ok"))
        #expect(await waitUntil { !host.recordedNavigations.isEmpty })
        let below = try #require(URL(string: "https://app.example/0"))
        #expect(host.recordedNavigations.map(\.action) == [.returnToEntry(key: "0", url: below, left: ["1"])])
        #expect(session.navigation.activeSheet == nil && session.navigation.activeFullScreenCover == nil)
        // On the page itself, there is nothing to close.
        host.emitDismissal(FyreDismissal(tabID: session.id, nodeID: 2, returnValue: "ok"))
        session.reload()
        #expect(await waitUntil { host.recordedNavigations.count == 2 })
        #expect(host.recordedNavigations.last?.action == .reload)
        #expect(host.recordedInputs.isEmpty)
        await engine.shutdown()
    }
}

/// A page with a form, the server that gets it, and the window that shows it.
@MainActor
private final class FormPage {
    private final class Server: Sendable {
        let requests = Mutex<[FyreRouteRequest]>([])
        let inputs = Mutex<[FyreInputEvent]>([])
    }

    let host = LocalVMLMockHost()
    let session: FyreTabSession
    let window: HostedWindow<AnyView>
    private let engine: FyreEngine
    private let server = Server()

    init(
        _ vml: String, next: String = "", locale: String = "en",
        answer: @escaping @Sendable (FyreRouteRequest) -> FyreRouteResponse = { _ in .vml("<Text>Thanks</Text>") }
    ) async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView("Stars", descriptor: FyreElementDescriptor(
            formRole: .control, controlStateSchema: .numeric, valueAttributes: ["value"]
        )) { _ in SwiftUI.Text("Stars") }
        host.registerRoute("/", vml: vml)
        host.registerRoute("/next", vml: next)
        host.registerRoute("/last", vml: "<Text>Last</Text>")
        host.registerDynamicRoute("/send") { [server] request in
            server.requests.withLock { $0.append(request) }
            return answer(request)
        }
        host.onInput { [server] _, _, event in server.inputs.withLock { $0.append(event) } }
        engine = FyreEngine(host: host, registry: registry)
        session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let session = session
        #expect(await waitUntil { session.hasRenderedBody })
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        window = HostedWindow(
            AnyView(FyreView(session: session).environment(\.locale, Locale(identifier: locale))),
            // An inspector needs room next to the page.
            size: CGSize(width: 900, height: 500)
        )
        let window = window
        #expect(await waitUntil { window.hasAppeared })
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    func address(_ path: String) -> URL { URL(string: "https://app.example\(path)")! }

    // MARK: The page

    func node(_ id: String) throws -> FyreNode {
        try #require(session.store.root?.all { $0.explicitID == id }.first)
    }

    func hasNode(_ id: String) -> Bool { session.store.root?.all { $0.explicitID == id }.isEmpty == false }

    func set(_ id: String, _ name: String, _ value: String) {
        guard let node = try? node(id) else { return }
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: name, value: value)])
    }

    /// What the page knows as the texts of these controls.
    func texts(of ids: [String]) -> [String?] { ids.map { try? node($0).typedText } }

    /// The first text of each `<Text>` on the page.
    var texts: [String] {
        session.store.root?.all { $0.tagName == "Text" }.compactMap { $0.children.first?.textValue } ?? []
    }

    // MARK: The user

    /// Puts the cursor into a text control, and replaces what is in it.
    func type(_ text: String, into id: String) async throws {
        let control = try node(id)
        if control.tagName == "TextEditor" {
            // It does not take the click of a test, also in an app.
            window.window.makeFirstResponder(views(NSTextView.self, in: window.window).first { !$0.isFieldEditor })
        } else {
            try await press(id)
        }
        #expect(await waitUntil { self.session.focusedTextControlID == control.id })
        let editor = try #require(window.window.firstResponder as? NSTextView)
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    }

    func press(_ id: String) async throws {
        #expect(await window.click(try node(id).id, in: session))
    }

    // MARK: Dialogs

    /// The window of the sheet, the popover or the alert that the page has opened.
    var openedWindow: NSWindow? {
        let main = window.window
        return NSApp.windows.first { $0.isVisible && ($0.sheetParent === main || $0.parent === main) }
    }

    private var inspector: NSSplitViewItem? {
        let split = window.view(NSSplitView.self)?.delegate as? NSSplitViewController
        return split?.splitViewItems.first { $0.behavior == .inspector }
    }

    var isOpen: Bool { openedWindow != nil || inspector?.isCollapsed == false }

    /// SwiftUI does not close what is still opening, and does not open what is still closing.
    func finishAnimation() async {
        _ = await waitUntilStill { () -> CGRect? in
            guard let inspector = self.inspector else { return self.openedWindow?.frame ?? .zero }
            // It slides in from outside the window, and out again.
            let view = inspector.viewController.view
            let frame = view.convert(view.bounds, to: nil)
            let isInside = !view.isHiddenOrHasHiddenAncestor && frame.minX < self.window.hosting.bounds.width
            return isInside == inspector.isCollapsed ? nil : frame
        }
    }

    func views<Found: NSView>(_ type: Found.Type, in window: NSWindow?) -> [Found] {
        var found: [Found] = []
        var views = [window?.contentView].compactMap(\.self)
        while let view = views.popLast() {
            if let view = view as? Found { found.append(view) }
            views += view.subviews.reversed()
        }
        return found
    }

    var textsOfDialog: [String] {
        views(NSTextField.self, in: openedWindow).map(\.stringValue).filter { !$0.isEmpty }
    }

    func hasButton(_ title: String) -> Bool {
        views(NSButton.self, in: openedWindow).contains { $0.title == title }
    }

    func pressInDialog(_ title: String) {
        views(NSButton.self, in: openedWindow).first { $0.title == title }?.performClick(nil)
    }

    // MARK: The server and the engine

    var requests: [FyreRouteRequest] { server.requests.withLock { $0 } }

    /// The data of the first `count` requests.
    func sent(_ count: Int) async -> [String] {
        #expect(await waitUntil { self.requests.count >= count })
        return requests.map { request in
            request.formData.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
        }
    }

    /// What the page hears when something has closed.
    var dismissals: [FyreInputEvent] {
        heard.filter { if case .customEvent(_, "dismiss", _, _) = $0 { true } else { false } }
    }

    /// Waits until the client and the engine have done all that follows from what the user has done.
    func settle(with id: String) async throws {
        let node = try node(id).id
        for name in ["first", "second"] {
            session.dispatchCustomEvent(node, name: name)
            #expect(await waitUntil { self.heard.contains { if case .customEvent(_, name, _, _) = $0 { true } else { false } } })
            host.emitConsole(tabID: session.id, level: .error, message: name)
            #expect(await waitUntil { self.session.debugDiagnostics.last?.message == name })
        }
    }

    private var heard: [FyreInputEvent] { server.inputs.withLock { $0 } }
}
#endif
