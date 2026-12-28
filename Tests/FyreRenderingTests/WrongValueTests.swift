import SwiftUI
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// The engine says which controls of a form have a wrong value, and the client shows it (client-spec 4.5,
/// "Wrong Values").
@MainActor
@Suite("Wrong values of a form", .oneAtATime)
struct WrongValueTests {
    // MARK: The control and its message

    @Test("The first wrong field gets the focus, once, and shows what is wrong")
    func firstWrongControl() async throws {
        let page = try await Page("""
        <WebForm action="/send" method="post"><VStack>
            <TextField id="name" name="name" value="Ada" required="true" />
            <TextField id="mail" name="mail" required="true" />
            <TextField id="city" name="city" required="true" />
            <Button id="send" type="submit">Send</Button>
        </VStack></WebForm>
        """)
        page.send()
        #expect(await page.shows("mail", Page.text("valueMissing")))
        #expect(page.message("city") == nil)
        #expect(await waitUntil { page.focusCount("mail") > 0 })
        #if os(tvOS)
        // After the alert, the field has the focus again.
        page.session.respondToDialog(.accepted(text: nil))
        #expect(await waitUntil { page.window.isFocused(in: 1) })
        #endif
        await page.settle()
        #expect(page.focusCount("mail") == 1)
        #expect(!page.inputs.contains(.focus(nodeID: nil)))
        #expect(page.formDiagnostics.isEmpty)
        await page.close()
    }

    @Test("Each kind of control shows its message, and loses it when the user corrects it", arguments: Kind.here)
    func eachKind(kind: Kind) async throws {
        let page = try await Page("""
        <WebForm action="/send" method="post"><VStack>
            \(kind.vml)
            <Button id="send" type="submit">Send</Button>
        </VStack></WebForm>
        """)
        let text: String
        if let key = kind.mistake {
            text = Page.text(key)
            page.send()
        } else {
            // Only a script can make these wrong.
            text = "Not like this."
            page.report([("wrong", text)])
        }
        #expect(await page.shows("wrong", text))
        if kind.isField { #expect(await waitUntil { page.focusCount("wrong") == 1 }, "\(page.inputs)") }
        if !kind.canHaveFocus {
            await page.settle()
            #expect(page.focusCount("wrong") == 0)
        }
        try await kind.correct(page)
        #expect(await page.isGone("wrong"))
        #expect(page.focusCount("wrong") <= 1)
        await page.close()
    }

    @Test("The message goes with the control, when the user leaves it, and with the next report")
    func gone() async throws {
        let page = try await Page("""
        <WebForm action="/send" method="post"><VStack>
            <TextField id="name" name="name" value="Ada" />
            <TextField id="mail" name="mail" />
            <TextField id="city" name="city" />
        </VStack></WebForm>
        """)
        page.report([("mail", "No mail")])
        #expect(await page.shows("mail", "No mail"))
        #expect(await waitUntil { page.focusCount("mail") == 1 }, "\(page.inputs)")
        #if !os(tvOS)
        // The user leaves the field.
        page.window.focus(in: 0)
        #expect(await page.isGone("mail"))
        page.report([("mail", "No mail")])
        #expect(await page.shows("mail", "No mail"))
        #endif
        // The next report moves it, or takes it away.
        page.report([("city", "No city"), ("name", "No name")])
        #expect(await page.shows("city", "No city"))
        #expect(page.message("mail") == nil)
        #expect(page.message("name") == nil)
        page.report([])
        #expect(await page.isGone("city"))

        page.report([("city", "No city")])
        #expect(await page.shows("city", "No city"))
        let wrong = page.node("city")?.wrongValue
        page.host.emitOps(tabID: page.session.id, ops: [.removeNode(nodeID: try #require(page.node("city")).id)])
        #expect(await waitUntil { page.node("city") == nil && !page.isShowingMessage(wrong) })
        await page.close()
    }

    @Test("A field that already has the keyboard keeps it, and the page does not hear the focus again")
    func returnKey() async throws {
        let page = try await Page("""
        <WebForm action="/send" method="post"><TextField id="mail" name="mail" type="email" value="ada" /></WebForm>
        """)
        page.window.pressReturn(in: 0)
        #expect(await page.shows("mail", Page.text("typeMismatch.email")))
        await page.settle()
        #expect(page.focusCount("mail") <= 1)
        await page.close()
    }

    #if os(tvOS)
    /// On an Apple TV, a picker has segments, and the first one is chosen as soon as they have the focus.
    @Test("A wrong picker chooses nothing by itself, and its message stays until the user closes it")
    func pickerWithSegments() async throws {
        let page = try await Page("""
        <WebForm action="/send" method="post"><VStack>
            <TextField id="name" name="name" value="Ada" />
            <Picker id="size" name="size" selection="" required="true">
                <Text tag="s">Small</Text><Text tag="l">Large</Text>
            </Picker>
            <Button id="send" type="submit">Send</Button>
        </VStack></WebForm>
        """)
        // The user has not been at the picker.
        #expect(await waitUntil { page.window.isFocused(in: 0) })
        page.send()
        let message = Page.text("valueMissing.selection")
        #expect(await page.shows("size", message))
        // The alert takes the focus from the field, and gives it back.
        #expect(await waitUntil { !page.window.isFocused(in: 0) })
        #expect(await page.shows("size", message))
        page.session.respondToDialog(.accepted(text: nil))
        #expect(await waitUntil { page.window.isFocused(in: 0) })
        #expect(page.edits.isEmpty, "\(page.edits)")
        #expect(page.focusCount("size") == 0)
        await page.close()
    }
    #endif

    // MARK: What the client cannot show

    @Test("A control that nobody can see is reported, and the next one shows its message", arguments: Unseen.here)
    func unseen(place: Unseen) async throws {
        let page = try await Page("""
        <WebForm action="/send" method="post"><VStack>
            <Button id="send" type="submit">Send</Button>
            \(place.vml)
        </VStack></WebForm>
        """)
        page.send()
        #expect(await page.shows("seen", Page.text("valueMissing")))
        #expect(page.message("unseen") == nil)
        #expect(page.formDiagnostics.count == 1, "\(page.formDiagnostics)")
        let report = page.formDiagnostics.first ?? ""
        #expect(report.contains("secret"), "\(report)")
        #expect(report.contains(Page.text("valueMissing")), "\(report)")
        // Only the page opens and closes.
        #expect(page.session.debugDiagnostics.allSatisfy { $0.code != "FYRE-EVT-001" })
        #expect(page.edits.isEmpty, "\(page.edits)")
        await page.close()
    }

    @Test("Without a control that it can show, the client only reports them")
    func nothingToShow() async throws {
        let page = try await Page("""
        <WebForm action="/send" method="post"><VStack>
            <Button id="send" type="submit">Send</Button>
            <TextField id="token" name="token" hidden="true" required="true" />
            <Button style="sheet(isPresented: attr(open), content: :content)" open="false">Open
                <TextField template="content" id="note" name="note" required="true" />
            </Button>
        </VStack></WebForm>
        """)
        page.send()
        // The hidden one is not checked at all.
        #expect(await waitUntil { page.formDiagnostics.count == 1 })
        #expect(page.formDiagnostics.first?.contains("note") == true)
        #expect(page.message("note") == nil && page.message("token") == nil)
        await page.close()
    }

    // MARK: Long lists

    @Test("A field far down in a long list is built, scrolled to and focused")
    func longList() async throws {
        let rows = (0..<10_000).map { row in
            row == 9000 ? #"<TextField id="wrong" name="name" required="true" />"# : "<Text>Row \(row)</Text>"
        }
        let page = try await Page("""
        <WebForm action="/send" method="post"><VStack>
            <Button id="send" type="submit">Send</Button>
            <List>\(rows.joined())</List>
        </VStack></WebForm>
        """)
        // Looking for an element among so many takes a while, so the test keeps this one.
        let wrong = try #require(page.node("wrong"))
        let list = try #require(wrong.outermostScrollContainer)
        page.send()
        #expect(await waitUntil { page.isShowingMessage(wrong.wrongValue) })
        #expect(await waitUntil { page.inputs.contains(.focus(nodeID: wrong.id)) })
        #if os(iOS)
        // The keyboard, if the device shows one, covers a part of the list. Then the client scrolls to the field once more.
        _ = await waitUntil(timeout: .seconds(3), minimumChecks: 0) {
            (list.lastReportedFrame.map { $0.y + $0.height } ?? 0) < page.height - 100
        }
        #endif
        await page.session.measure()
        #expect(await waitUntil {
            guard let frame = wrong.lastReportedFrame, let area = list.lastReportedFrame else { return false }
            return frame.y >= area.y && frame.y + frame.height <= area.y + area.height
        }, "\(String(describing: wrong.lastReportedFrame)) \(String(describing: list.lastReportedFrame))")
        await page.close()
    }

    #if os(iOS)
    @Test("The message is right at its field, and takes no tap from another control")
    func bubble() async throws {
        let page = try await Page("""
        <WebForm action="/send" method="post"><VStack spacing="80">
            <TextField id="mail" name="mail" required="true" />
            <Toggle id="news" name="news">News</Toggle>
            <Button id="send" type="submit">Send</Button>
        </VStack></WebForm>
        """)
        page.send()
        #expect(await page.shows("mail", Page.text("valueMissing")))
        let wrongValue = try #require(page.node("mail")?.wrongValue)
        // The keyboard comes and moves the page. Then both are measured at the same moment.
        _ = await waitUntilStill { wrongValue.messageFrame }
        let message = try #require(wrongValue.messageFrame)
        let field = try #require(page.window.frame(of: UITextField.self))
        // Right below or above the field, and not under its text.
        let gap = max(message.minY - field.maxY, field.minY - message.maxY)
        #expect(gap > -2 && gap < 30, "\(field) \(message)")
        #expect(message.minX < field.midX && field.midX < message.maxX, "\(field) \(message)")
        #expect(page.window.reaches(UISwitch.self))
        await page.close()
    }

    @Test("The message comes to rest wherever its field is")
    func bubbleRests() async throws {
        let page = try await Page("""
        <WebForm action="/send" method="post"><VStack id="space" pad="200" style="padding(.top, attr(pad))">
            <TextField id="mail" name="mail" required="true" />
            <Button id="send" type="submit">Send</Button>
        </VStack></WebForm>
        """)
        page.send()
        #expect(await page.shows("mail", Page.text("valueMissing")))
        let wrongValue = try #require(page.node("mail")?.wrongValue)
        let space = try #require(page.node("space"))
        // The field moves by about a pixel at a time. At some places, a bubble that takes its size from where it stands
        // never stops moving, and the app does nothing else.
        for step in 1...60 {
            let before = await waitUntilStill { wrongValue.messageFrame }
            let pad = "\(200 + Double(step) * 2 / 3)"
            page.host.emitOps(tabID: page.session.id, ops: [.setAttribute(nodeID: space.id, name: "pad", value: pad)])
            #expect(await waitUntil { wrongValue.messageFrame != before }, "step \(step)")
            let rests = await waitUntilStill(timeout: .seconds(5)) { wrongValue.messageFrame } != nil
            #expect(rests, "step \(step)")
            // A window that stays with such a bubble would slow down every test after this one.
            if !rests { break }
        }
        await page.close()
    }
    #endif

    // MARK: VoiceOver

    #if os(macOS)
    @Test("VoiceOver hears that the control has invalid data, and what is wrong")
    func voiceOver() async throws {
        let page = try await Page("""
        <WebForm action="/send" method="post"><VStack>
            <TextField id="mail" name="mail" required="true">Mail</TextField>
            <Toggle id="terms" name="terms" required="true">Terms</Toggle>
        </VStack></WebForm>
        """)
        for (id, key) in [("mail", "valueMissing"), ("terms", "valueMissing.checked")] {
            page.report([(id, Page.text(key))])
            #expect(await page.shows(id, Page.text(key)))
            let expected = "\(String(localized: .ofClient("Invalid data"))): \(Page.text(key))"
            #expect(await waitUntil {
                page.window.accessibilityElements.flatMap(\.all).contains { $0.customContent.contains(expected) }
            })
        }
        await page.close()
    }

    @Test("While the message is there, a click on another control works at once")
    func click() async throws {
        let page = try await Page("""
        <WebForm action="/send" method="post"><VStack spacing="80">
            <TextField id="mail" name="mail" required="true" />
            <Button id="help">Help</Button>
            <Button id="send" type="submit">Send</Button>
        </VStack></WebForm>
        """)
        page.send()
        #expect(await page.shows("mail", Page.text("valueMissing")))
        await page.session.measure()
        let help = try #require(page.node("help"))
        let frame = try #require(help.lastReportedFrame)
        page.window.click(global: CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height))
        #expect(await waitUntil { page.inputs.contains(.activate(nodeID: help.id)) })
        // Going somewhere else leaves the control.
        #expect(await page.isGone("mail"))
        await page.close()
    }
    #endif

    // MARK: - Cases

    /// The kinds of controls, and how the user corrects a wrong one.
    enum Kind: String, CaseIterable, Sendable, CustomTestStringConvertible {
        case textField, secureField, textEditor, toggle, picker, list, days, slider, stepper, date, color, file

        var testDescription: String { rawValue }

        static var here: [Kind] {
            #if os(tvOS)
            [.textField, .secureField, .toggle, .picker]
            #elseif os(macOS)
            allCases.filter { $0 != .days }
            #else
            Array(allCases)
            #endif
        }

        var isField: Bool { [.textField, .secureField, .textEditor].contains(self) }

        /// Whether the control can have the keyboard focus here. A switch of an iPad cannot, and a checkbox of a Mac
        /// only with keyboard navigation. A picker of an Apple TV gets none, or it would choose a value by itself.
        @MainActor
        var canHaveFocus: Bool {
            #if os(macOS)
            self != .toggle || NSApplication.shared.isFullKeyboardAccessEnabled
            #elseif os(iOS)
            self != .toggle
            #elseif os(tvOS)
            self != .picker
            #else
            true
            #endif
        }

        /// The key of the text, if the value is wrong without a script.
        var mistake: String? {
            switch self {
            case .textField, .secureField, .textEditor: "valueMissing"
            case .toggle: "valueMissing.checked"
            case .picker, .list, .days: "valueMissing.selection"
            case .slider, .stepper, .date, .color, .file: nil
            }
        }

        var vml: String {
            switch self {
            case .textField: #"<TextField id="wrong" name="a" required="true" />"#
            case .secureField: #"<SecureField id="wrong" name="a" required="true" />"#
            case .textEditor: #"<TextEditor id="wrong" name="a" required="true" style="frame(height: 80)" />"#
            case .toggle: #"<Toggle id="wrong" name="a" required="true">Terms</Toggle>"#
            case .picker:
                #"<Picker id="wrong" name="a" selection="" required="true" style="pickerStyle(\#(Self.pickerStyle))">"#
                    + #"<Text tag="1">One</Text><Text tag="2">Two</Text></Picker>"#
            case .list:
                #"<List id="wrong" name="a" selection="" required="true" style="frame(height: 200)">"#
                    + #"<Text id="x">X</Text><Text id="y">Y</Text></List>"#
            case .days:
                #"<MultiDatePicker id="wrong" name="a" selection="" required="true" min="2026-12-01" max="2026-12-31">"#
                    + "Days</MultiDatePicker>"
            case .slider: #"<Slider id="wrong" name="a" min="0" max="10" step="1">Size</Slider>"#
            case .stepper: #"<Stepper id="wrong" name="a" value="1">Guests</Stepper>"#
            case .date: #"<DatePicker id="wrong" name="a" value="2026-12-24T17:30:00Z">Date</DatePicker>"#
            case .color: #"<ColorPicker id="wrong" name="a" selection="red">Color</ColorPicker>"#
            case .file: #"<Button id="wrong" name="a">Choose a file</Button>"#
            }
        }

        /// An Apple TV puts the focus on the segments when the page opens, and that alone chooses the first one.
        private static var pickerStyle: String {
            #if os(tvOS)
            ".menu"
            #else
            ".segmented"
            #endif
        }

        @MainActor
        fileprivate func correct(_ page: Page) async throws {
            let window = page.window
            switch self {
            case .textField, .secureField: window.write("Ada", in: 0)
            #if os(tvOS)
            // SwiftUI draws the switch and the menu of an Apple TV itself.
            case .toggle, .picker:
                let state = self == .toggle ? FyreControlState.checked(true) : .selection(values: ["2"])
                page.session.editControl(try #require(page.node("wrong")).id, state: state, isFinal: true)
            case .textEditor, .list, .slider, .stepper, .date, .color: break
            #else
            case .toggle: await window.switchToggle()
            case .picker: window.choose(1)
            case .textEditor: window.writeInEditor("Ada")
            case .list: window.selectRow(1)
            case .slider: await window.slide(to: 3, of: 10)
            case .stepper: await window.step(to: 2)
            case .date: window.pick(Date(timeIntervalSinceReferenceDate: 0), in: 0)
            case .color: window.pick(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
            #endif
            #if os(iOS) || os(visionOS)
            case .days: window.pickLastDay()
            #else
            case .days: break
            #endif
            #if os(tvOS)
            // An Apple TV has no files.
            case .file: break
            #else
            case .file:
                let url = URL.temporaryDirectory.appending(path: "fyre-wrong-value-\(UUID()).txt")
                try Data("Ada".utf8).write(to: url)
                defer { try? FileManager.default.removeItem(at: url) }
                let element = FyreTransferElement(node: try #require(page.node("wrong")), session: page.session)
                element.receive([.file(try #require(try FyreUserFile(url)))], as: "chosen")
            #endif
            }
        }
    }

    /// Where a control can be that nobody can see.
    enum Unseen: String, CaseIterable, Sendable, CustomTestStringConvertible {
        case hiddenParent, closedGroup, collapsedSection, otherTab, closedSheet, belowSheet

        var testDescription: String { rawValue }

        static var here: [Unseen] {
            #if os(tvOS)
            [.hiddenParent, .otherTab, .closedSheet, .belowSheet]
            #else
            Array(allCases)
            #endif
        }

        /// The control with the name `secret` cannot be seen. The one with the name `name` can.
        var vml: String {
            let unseen = #"<TextField id="unseen" name="secret" required="true" />"#
            let seen = #"<TextField id="seen" name="name" required="true" />"#
            return switch self {
            case .hiddenParent: #"<VStack hidden="true">\#(unseen)</VStack>\#(seen)"#
            case .closedGroup:
                #"<DisclosureGroup isExpanded="false"><Text template="label">More</Text>\#(unseen)</DisclosureGroup>\#(seen)"#
            case .collapsedSection:
                #"<List style="frame(height: 300)"><Section isExpanded="false"><Text template="header">More</Text>"#
                    + #"\#(unseen)</Section>\#(seen)</List>"#
            case .otherTab:
                #"<TabView selection="first"><Tab value="first" title="A">\#(seen)</Tab>"#
                    + #"<Tab value="second" title="B"><ScrollView>\#(unseen)</ScrollView></Tab></TabView>"#
            case .closedSheet:
                #"<Button style="sheet(isPresented: attr(open), content: :content)" open="false">Open"#
                    + #"<VStack template="content">\#(unseen)</VStack></Button>\#(seen)"#
            case .belowSheet:
                #"<VStack style="sheet(isPresented: attr(open), content: :content)" open="true">\#(unseen)"#
                    + #"<VStack template="content">\#(seen)</VStack></VStack>"#
            }
        }
    }

    // MARK: - The page

    /// A page with a form, and what the engine hears from it.
    @MainActor
    fileprivate final class Page {
        private final class Server: Sendable {
            let inputs = Mutex<[FyreInputEvent]>([])
        }

        let window: HostedWindow<AnyView>
        let session: FyreTabSession
        let host = LocalVMLMockHost()
        let height: CGFloat = 800
        private let engine: FyreEngine
        private let server = Server()

        init(_ vml: String) async throws {
            host.registerRoute("/", vml: vml)
            host.registerRoute("/send", vml: "<Text>Thanks</Text>")
            host.onInput { [server] _, _, event in server.inputs.withLock { $0.append(event) } }
            engine = FyreEngine(host: host)
            engine.registry.registerCapability(FyreFilePickerProvider())
            session = try await engine.openTab(url: URL(string: "https://app.example/"))
            let session = session
            #expect(await waitUntil { session.hasRenderedBody })
            window = HostedWindow(AnyView(FyreView(session: session)), size: CGSize(width: 600, height: height))
            let window = window
            #expect(await waitUntil { window.hasAppeared })
            window.layout()
        }

        func close() async {
            window.close()
            await engine.shutdown()
        }

        /// The text of the client for a key, in the language of this device.
        static func text(_ key: String) -> String {
            FyreValidationMessage.texts(in: .current).first { $0.key == key }?.text ?? key
        }

        func node(_ id: String) -> FyreNode? {
            var nodes = [session.store.root].compactMap(\.self)
            while let node = nodes.popLast() {
                if node.explicitID == id { return node }
                nodes += node.children
            }
            return nil
        }

        /// Presses the submit button.
        func send() {
            if let button = node("send") { session.activate(button.id) }
        }

        /// Sends what the engine would send about these controls.
        func report(_ controls: [(id: String, message: String)]) {
            var encoder = CraneWireEncoder()
            encoder.writeInvalidControls(FyreInvalidControls(tabID: session.id, controls: controls.compactMap { control in
                node(control.id).map { .init(nodeID: $0.id, message: control.message) }
            }))
            // `CRANE_EVENT_INVALID_CONTROLS`
            host.emitEvent(kind: 13, tabID: session.id, payload: Data(encoder.bytes))
        }

        func message(_ id: String) -> String? { node(id)?.wrongValue?.message }

        /// Whether the message at a control is on the screen, or in the alert of a TV.
        func isShowingMessage(_ wrongValue: FyreWrongValue?) -> Bool {
            #if os(tvOS)
            wrongValue.map { session.activeDialog?.kind == .alert(message: $0.message) } ?? false
            #elseif os(macOS)
            // SwiftUI does not always say that the content of a popover has gone. So this also looks at the screen.
            wrongValue?.messageFrame != nil && NSApp.windows.contains { $0.isVisible && $0.className.contains("Popover") }
            #else
            wrongValue?.messageFrame != nil
            #endif
        }

        func shows(_ id: String, _ message: String) async -> Bool {
            await waitUntil { self.message(id) == message && self.isShowingMessage(self.node(id)?.wrongValue) }
        }

        func isGone(_ id: String) async -> Bool {
            await waitUntil { self.node(id)?.wrongValue == nil }
        }

        var inputs: [FyreInputEvent] { server.inputs.withLock { $0 } }

        func focusCount(_ id: String) -> Int {
            guard let nodeID = node(id)?.id else { return 0 }
            return inputs.count { $0 == .focus(nodeID: nodeID) }
        }

        /// What the user has changed, apart from the text of fields.
        var edits: [FyreInputEvent] {
            inputs.filter {
                if case .editControl(_, let state, _, _, _) = $0, case .text = state { return false }
                if case .editControl = $0 { return true }
                return false
            }
        }

        var formDiagnostics: [String] {
            session.debugDiagnostics.filter { $0.code == "FYRE-FORM-001" }.map(\.message)
        }

        /// Returns once the engine has heard all that the page has sent until now.
        func settle() async {
            let marker = "marker\(UUID())"
            if let root = session.store.root { session.dispatchCustomEvent(root.id, name: marker, detailJSON: "{}") }
            #expect(await waitUntil {
                self.inputs.contains { if case .customEvent(_, marker, _, _) = $0 { true } else { false } }
            })
        }
    }
}
