import SwiftUI
import Synchronization
import Testing
import FyreCraneMock
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Changes the controls of the system as a user does. The server then has to get exactly what they show.
@MainActor
@Suite("The data of a form", .oneAtATime)
struct FormDataTests {
    /// The user of these tests writes numbers and dates as in Germany.
    private static let locale = Locale(identifier: "de_DE")
    private static let timeZone = TimeZone(identifier: "Europe/Berlin")!

    @Test("The server gets what the user has seen in each control")
    func everyControl() async throws {
        let page = try await FormPage()
        let expected = try await page.changeEverything()
        let data = await page.send().map(\.description)
        #expect(data == expected)
        await page.close()
    }

    @Test("Without a change, the server gets what the page has written, in the form that each control has")
    func nothingChanged() async throws {
        let page = try await FormPage()
        let data = await page.send().map(\.description)
        #expect(data == FormPage.unchanged)
        await page.close()
    }

    @Test("After `reset`, each control has the value of the page again, also the field in which the user is typing")
    func reset() async throws {
        let page = try await FormPage()
        let shown = { (0...3).map { page.window.text(in: $0) } }
        let before = shown()
        _ = try await page.changeEverything()
        page.window.write("Grace", in: 0, andStay: true)
        page.press("reset")
        #expect(await waitUntil { shown() == before }, "\(shown())")
        let data = await page.send().map(\.description)
        #expect(data == FormPage.unchanged)
        await page.close()
    }

    /// `WebFormTests` has forms with a submit button. On an Apple TV, Return does not press it, because it is the way out of
    /// each field.
    @Test("The Return key sends a form with one field, also on an on-screen keyboard")
    func returnKey() async throws {
        let page = try await FormPage("""
        <WebForm action="/send" method="post"><TextField name="name" value="Ada">Name</TextField></WebForm>
        """)
        page.window.pressReturn(in: 0)
        let data = await page.waitForData().map(\.description)
        #expect(data == ["name=Ada"])
        await page.close()
    }

    #if !os(tvOS)
    /// In a browser, the button takes the focus from the field. In SwiftUI, the user stays in it. On an Apple TV, they have already left
    /// the text when they come to a button.
    ///
    /// The press comes so soon that SwiftUI may not have said yet that the user is in the field.
    @Test("The page hears that the user has changed a field before it hears of the button", arguments: ["TextField", "SecureField"])
    func buttonAfterTyping(control: String) async throws {
        let page = try await FormPage("""
        <WebForm action="/send" method="post"><VStack>
            <\(control) name="name">Name</\(control)><Button id="send" type="submit">Send</Button>
        </VStack></WebForm>
        """)
        page.window.write("Ada", in: 0, andStay: true)
        let data = await page.send().map(\.description)
        #expect(data == ["name=Ada"])
        #expect(page.events == ["Ada", "activate"])
        await page.close()
    }
    #endif

    #if os(iOS) || os(visionOS)
    /// There the key goes to the next field, or the system presses a button. With a `submit` of the field, a form would be sent
    /// too early, or twice.
    @Test("In an alert, the Return key does not send the form by itself")
    func returnKeyInAlert() async throws {
        let page = try await FormPage("""
        <VStack open="true" style="alert('Sign in', isPresented: attr(open), actions: :content)">
            <Text>Page</Text>
            <WebForm template="content" action="/send" method="post" style="onSubmit(action: entered)">
                <TextField name="name" value="Ada" /><Button type="submit">OK</Button>
            </WebForm>
        </VStack>
        """)
        page.window.pressReturn(in: try await page.fieldOfAlert())
        // The system has pressed the button.
        let data = await page.waitForData().map(\.description)
        #expect(data == ["name=Ada"])
        #expect(page.events == ["entered", "activate"])
        await page.close()
    }

    /// On iOS 26, SwiftUI leaves out a field that is connected with the focus of VoiceOver (#264).
    @Test("The user can write in an alert, and the page has the text when its button is pressed", arguments: [
        #"<TextField prompt="Name" />"#,
        #"<SecureField prompt="Password" />"#,
        #"<TextField prompt="Name" spoken="false" style="accessibilityFocused(attr(spoken))" />"#,
    ])
    func fieldInAlert(field: String) async throws {
        let page = try await FormPage("""
        <VStack open="true" style="alert('New Folder', isPresented: attr(open), actions: :content)">
            <Text>Files</Text>
            <Group template="content">\(field)<Button>Create</Button></Group>
        </VStack>
        """)
        let field = try await page.fieldOfAlert()
        page.window.write("Photos", in: field, andStay: true)
        page.window.pressReturn(in: field)
        #expect(await waitUntil { page.events == ["Photos", "activate"] }, "\(page.events)")
        await page.close()
    }
    #endif

    @Test("A control shows no more than `maxlength` allows, and nothing new with `readonly`")
    func limits() async throws {
        let page = try await FormPage("""
        <WebForm action="/send" method="post"><VStack>
            <TextField name="name" maxlength="3" value="a">Name</TextField>
            <SecureField name="pin" maxlength="4">PIN</SecureField>
            <TextField name="member" readonly="true" value="7">Member</TextField>
            \(Self.hasEditor ? #"<TextEditor name="note" maxlength="5" value="Hello" />"# : "")
            <Button id="send" type="submit">Send</Button>
        </VStack></WebForm>
        """)
        let window = page.window
        window.write("Ada Lovelace", in: 0)
        window.write("123456", in: 1)
        window.write("8", in: 2)
        let shown = { (0...2).map { window.text(in: $0) } }
        #expect(await waitUntil { shown() == ["Ada", "1234", "7"] }, "\(shown())")
        #if !os(tvOS)
        window.writeInEditor("Dear Ada")
        #expect(await waitUntil { window.textInEditor == "Dear " }, "\(window.textInEditor)")
        #endif
        let expected = ["name=Ada", "pin=1234", "member=7"] + (Self.hasEditor ? ["note=Dear "] : [])
        let data = await page.send().map(\.description)
        #expect(data == expected)
        await page.close()
    }

    /// By the "rules for parsing non-negative integers" of the HTML standard. Without a number, there is no limit.
    @Test("The client reads `maxlength` as a browser does", arguments: [
        ("-1", 12), (" 10", 10), ("+10", 10), ("10px", 10), ("10.9", 10), ("1e1", 1), ("-0", 0), ("", 12), ("none", 12),
    ])
    func length(written: String, length: Int) async throws {
        let page = try await FormPage("""
        <WebForm action="/send" method="post"><VStack>
            <TextField name="name" maxlength="\(written)">Name</TextField>
            <Button id="send" type="submit">Send</Button>
        </VStack></WebForm>
        """)
        page.window.write("Ada Lovelace", in: 0)
        let expected = String("Ada Lovelace".prefix(length))
        #expect(await waitUntil { page.window.text(in: 0) == expected }, "\(page.window.text(in: 0))")
        let data = await page.send().map(\.description)
        #expect(data == ["name=\(expected)"])
        await page.close()
    }

    #if os(tvOS)
    private static let hasEditor = false
    #else
    private static let hasEditor = true
    #endif

    /// A page with a form, and the server that gets it.
    @MainActor
    private final class FormPage {
        private final class Server: Sendable {
            let data = Mutex<[URLQueryItem]?>(nil)
            let events = Mutex<[String]>([])
        }

        let window: HostedWindow<AnyView>
        private let session: FyreTabSession
        private let engine: FyreEngine
        private let server = Server()

        init(_ vml: String = FormPage.everyControl) async throws {
            let host = LocalVMLMockHost()
            host.registerRoute("/", vml: vml)
            host.registerDynamicRoute("/send") { [server] request in
                server.data.withLock { $0 = request.formData }
                return .vml("<Text>Thanks</Text>")
            }
            host.onInput { [server] _, _, event in
                let entry: String? = switch event {
                case .activate: "activate"
                case .editControl(_, .text(let text, _, _), _, isFinal: true, _): text
                case .customEvent(_, let name, _, _): name
                default: nil
                }
                if let entry { server.events.withLock { $0.append(entry) } }
            }
            engine = FyreEngine(host: host)
            engine.setClientProfile(.currentSystemDefault(timeZone: FormDataTests.timeZone))
            session = try await engine.openTab(url: URL(string: "https://app.example/"))
            let session = session
            #expect(await waitUntil { session.hasRenderedBody })
            window = HostedWindow(
                AnyView(
                    FyreView(session: session)
                        .environment(\.locale, FormDataTests.locale)
                        .environment(\.timeZone, FormDataTests.timeZone)
                ),
                size: CGSize(width: 600, height: 1300)
            )
            let window = window
            #expect(await waitUntil { window.hasAppeared })
            window.layout()
        }

        /// The controls in one stack, so that all of them are on the screen.
        private static let everyControl = """
        <WebForm action="/send" method="post"><VStack>
            <TextField name="text" value="Ada">Text</TextField>
            <TextField name="number" type="number" value="1.5">Number</TextField>
            <TextField name="share" format="percent" value="0.25">Share</TextField>
            <SecureField name="password">Password</SecureField>
            <TextEditor name="note" value="Hello" style="frame(height: 60)" />
            <Toggle id="news" name="news" value="weekly">News</Toggle>
            <Picker name="plan" style="pickerStyle(.segmented)"><Text tag="1">Free</Text><Text>Team</Text></Picker>
            <Slider name="size" min="0" max="10" step="1">Size</Slider>
            <Stepper name="guests" value="3">Guests</Stepper>
            <DatePicker name="party" value="2026-12-24T17:30:00Z">Party</DatePicker>
            <DatePicker name="birthday" displayedComponents="date" value="2026-12-24">Birthday</DatePicker>
            <DatePicker name="alarm" displayedComponents="hourAndMinute" value="18:30">Alarm</DatePicker>
            <ColorPicker name="color" selection="rebeccapurple">Color</ColorPicker>
            <MultiDatePicker name="days" selection="2026-12-24" min="2026-12-01" max="2026-12-31">Days</MultiDatePicker>
            <List id="rows" name="row" selection="" style="frame(height: 120)"><Text id="a">A</Text><Text id="b">B</Text></List>
            <Button id="send" type="submit">Send</Button>
            <Button id="reset" type="reset">Undo</Button>
        </VStack></WebForm>
        """

        func close() async {
            window.close()
            await engine.shutdown()
        }

        /// What the form sends if nobody has changed anything.
        static let unchanged: [String] = {
            let texts = ["text=Ada", "number=1.5", "share=0.25", "password="]
            #if os(tvOS)
            return texts
            #else
            let others = [
                "note=Hello", "size=0", "guests=3", "party=2026-12-24T18:30", "birthday=2026-12-24", "alarm=18:30", "color=#663399",
            ]
            #if os(macOS)
            return texts + others
            #else
            return texts + others + ["days=2026-12-24"]
            #endif
            #endif
        }()

        /// Uses every control as a user does, and returns what the form has to send then.
        func changeEverything() async throws -> [String] {
            window.write("Ada Lovelace", in: 0)
            window.write("2,5", in: 1)
            window.write("50 %", in: 2)
            window.write("swordfish", in: 3)
            var expected = ["text=Ada Lovelace", "number=2.5", "share=0.5", "password=swordfish"]
            #if !os(tvOS)
            window.writeInEditor("Dear Ada,\nhello")
            // A form always has these two signs between two lines, as in a browser.
            expected.append("note=Dear Ada,\r\nhello")
            #endif
            await switchToggle()
            window.choose(1)
            expected += ["news=weekly", "plan=Team"]
            #if !os(tvOS)
            await window.slide(to: 7, of: 10)
            await window.step(to: 4)
            for (index, date) in ["2026-12-25T06:45:00Z", "2026-10-25T22:30:00Z", "2001-01-01T06:05:00Z"].enumerated() {
                window.pick(try Date(date, strategy: .iso8601), in: index)
            }
            window.pick(CGColor(srgbRed: 26 / 255, green: 43 / 255, blue: 60 / 255, alpha: 1))
            expected += [
                "size=7", "guests=4", "party=2026-12-25T07:45", "birthday=2026-10-25", "alarm=07:05", "color=#1a2b3c",
            ]
            #if os(iOS) || os(visionOS)
            // The last day of the range belongs to it.
            window.pickLastDay()
            expected += ["days=2026-12-24", "days=2026-12-31"]
            #endif
            window.selectRow(1)
            expected.append("row=b")
            // An iPad says it only a moment later.
            #expect(await waitUntil { self.node("rows")?.controlState == .selection(values: ["b"]) })
            #endif
            return expected
        }

        /// What the page has heard: the names of events, presses of a button, and each text that the user has finished. When a
        /// selection moves or an alert closes, that is not part of it.
        var events: [String] { server.events.withLock { $0 }.filter { !["selectionchange", "dismiss"].contains($0) } }

        #if os(iOS) || os(visionOS)
        /// The text field of the alert, once that is open.
        func fieldOfAlert() async throws -> UITextField {
            _ = await waitUntil { !self.window.fieldsOfAlert.isEmpty }
            return try #require(window.fieldsOfAlert.first, "The alert has no text field")
        }
        #endif

        func press(_ id: String) {
            if let button = node(id) { session.activate(button.id) }
        }

        /// Presses the submit button, and returns what the server gets.
        func send() async -> [URLQueryItem] {
            press("send")
            return await waitForData()
        }

        func waitForData() async -> [URLQueryItem] {
            #expect(await waitUntil { self.server.data.withLock { $0 != nil } })
            return server.data.withLock { $0 } ?? []
        }

        /// On an Apple TV, SwiftUI draws the switch itself.
        private func switchToggle() async {
            #if !os(tvOS)
            await window.switchToggle()
            #else
            if let toggle = node("news") { session.editControl(toggle.id, state: .checked(true), isFinal: true) }
            #endif
        }

        private func node(_ id: String) -> FyreNode? {
            var nodes = [session.store.root].compactMap(\.self)
            while let node = nodes.popLast() {
                if node.explicitID == id { return node }
                nodes += node.children
            }
            return nil
        }
    }
}
