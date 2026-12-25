import SwiftUI
import Testing
import FyreBridge
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

@MainActor
@Suite("Text fields and value inputs", .oneAtATime)
struct InputTests {
    @Test func textField() async throws {
        try await expectMatch("<TextField>Type here</TextField>") {
            TextField("Type here", text: .constant(""))
        }
        try await expectMatch(#"<TextField prompt="Prompt">Placeholder</TextField>"#) {
            TextField("Placeholder", text: .constant(""), prompt: Text("Prompt"))
        }
        try await expectMatch(#"<TextField value="Ada Lovelace">Name</TextField>"#) {
            TextField("Name", text: .constant("Ada Lovelace"))
        }
    }

    /// Only the text of a page is tidied up, never what somebody typed.
    @Test func spacesInATextField() async throws {
        try await expectMatch(#"<TextField value="  Ada   Lovelace">Name</TextField>"#) {
            TextField("Name", text: .constant("  Ada   Lovelace"))
        }
    }

    @Test func secureField() async throws {
        try await expectMatch("<SecureField>Password</SecureField>") {
            SecureField("Password", text: .constant(""))
        }
        try await expectMatch(#"<SecureField prompt="Prompt">Placeholder</SecureField>"#) {
            SecureField("Placeholder", text: .constant(""), prompt: Text("Prompt"))
        }
        #if !os(iOS)
        // An iPhone leaves passwords out of pictures of the screen.
        try await expectMatch(#"<SecureField value="secret">Password</SecureField>"#) {
            SecureField("Password", text: .constant("secret"))
        }
        #endif
    }

    @Test(arguments: [true, false])
    func toggle(isOn: Bool) async throws {
        try await expectMatch(#"<Toggle isOn="\#(isOn)">Switch</Toggle>"#) {
            Toggle("Switch", isOn: .constant(isOn))
        }
    }

    #if !os(tvOS)
    @Test func textEditor() async throws {
        try await expectMatch(#"<TextEditor value="Some notes" />"#) {
            TextEditor(text: .constant("Some notes"))
        }
        try await expectMatch(#"<TextEditor value="  Some&#10;&#10;   notes" />"#) {
            TextEditor(text: .constant("  Some\n\n   notes"))
        }
    }

    /// In a row on iOS, SwiftUI makes an editor smaller than its text, and lets the text scroll.
    @Test(arguments: ["VStack", "List", "Form"], [false, true])
    func heightOfATextEditor(container: String, isRich: Bool) async throws {
        let editors = NotesEditors.texts.flatMap { text in
            ["frame()", "frame(minHeight: 84)", "frame(height: 84)"].map { NotesEditors.vml(text, isRich: isRich, style: $0) }
        }.joined()
        try await expectMatch("<\(container)>\(editors)</\(container)>", size: CGSize(width: 320, height: 800)) {
            switch container {
            case "List": List { NotesEditors(isRich: isRich) }
            case "Form": Form { NotesEditors(isRich: isRich) }
            default: VStack { NotesEditors(isRich: isRich) }
            }
        }
    }

    /// Whenever an editor updates, SwiftUI measures it again, and then its row gets higher. When another page covers an editor,
    /// SwiftUI often does that by itself. So the row may only get as high as that of SwiftUI's own editor on the same page.
    @Test(arguments: [false, true])
    func heightOfATextEditorAfterAnotherPage(isRich: Bool) async throws {
        // Before version 26, SwiftUI also measures it again when a page comes back.
        guard #available(iOS 26, macOS 26, visionOS 26, *) else { return }
        let text = NotesEditors.texts[1]
        let registry = FyreElementRegistry.standard()
        registry.registerView("StockEditor") { _ in NotesEditors.editor(text, isRich: isRich) }
        let host = LocalVMLMockHost()
        let editors = NotesEditors.vml(text, isRich: isRich) + "<StockEditor />"
        host.registerRoute("/notes", vml: "<NavigationStack><Form>\(editors)</Form></NavigationStack>")
        host.registerRoute("/next", vml: "<NavigationStack><Text>Next</Text></NavigationStack>")
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/notes"))
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 600))
        defer { window.close() }
        /// How high both rows are, that of the page first.
        func heights() -> [Double]? {
            window.layout()
            var nodes = [session.store.root].compactMap(\.self)
            var heights: [String: Double] = [:]
            while let node = nodes.popLast() {
                heights[node.tagName] = session.geometry.clientRects(for: node.id).first?.height
                nodes += node.children
            }
            guard let own = heights["TextEditor"], let stock = heights["StockEditor"] else { return nil }
            return [own, stock]
        }
        let before = try #require(await waitUntilStill(heights))
        session.navigate(to: try #require(URL(string: "https://fyre.local/next")))
        #expect(await waitUntil { session.hasMountedDestination && heights() == nil })
        session.goBack()
        #expect(await waitUntil { !session.hasMountedDestination && heights() != nil })
        let after = try #require(await waitUntilStill(heights))
        #expect(after[0] == before[0] || after[0] <= after[1], "\(before), \(after)")
        await engine.shutdown()
    }

    @Test func slider() async throws {
        try await expectMatch("<Slider />") {
            Slider(value: .constant(0))
        }
        try await expectMatch(#"<Slider value="25" lowerBound="0" upperBound="100" />"#) {
            Slider(value: .constant(25), in: 0...100)
        }
    }

    @Test func sliderWithLabels() async throws {
        try await expectMatch("""
        <Slider>
            <Text template="label">Label</Text>
            <Text template="minimumValueLabel">Min</Text>
            <Text template="maximumValueLabel">Max</Text>
        </Slider>
        """) {
            Slider(value: .constant(0)) {
                Text("Label")
            } minimumValueLabel: {
                Text("Min")
            } maximumValueLabel: {
                Text("Max")
            }
        }
    }

    @Test func stepper() async throws {
        try await expectMatch("<Stepper>Stepper Label</Stepper>") {
            Stepper("Stepper Label", value: .constant(0))
        }
    }

    /// At each end of its range, one of its buttons is disabled.
    @Test(arguments: [1, 5, 10])
    func stepperWithARange(value: Int) async throws {
        try await expectMatch(#"<Stepper value="\#(value)" in="1...10">Stepper Label</Stepper>"#) {
            Stepper("Stepper Label", value: .constant(value), in: 1...10)
        }
    }
    #endif
}

#if !os(tvOS)
private struct NotesEditors: View {
    static let texts = ["One line", (1...8).map { "Line \($0)" }.joined(separator: "\n")]

    let isRich: Bool

    static func vml(_ text: String, isRich: Bool, style: String = "") -> String {
        #"<TextEditor value="\#(text.replacing("\n", with: "&#10;"))" rich="\#(isRich)" style="\#(style)" />"#
    }

    var body: some View {
        ForEach(Self.texts, id: \.self) { text in
            Self.editor(text, isRich: isRich)
            Self.editor(text, isRich: isRich).frame(minHeight: 84)
            Self.editor(text, isRich: isRich).frame(height: 84)
        }
    }

    @ViewBuilder
    static func editor(_ text: String, isRich: Bool) -> some View {
        if isRich, #available(iOS 26, macOS 26, visionOS 26, *) {
            TextEditor(text: .constant(AttributedString(text)))
        } else {
            TextEditor(text: .constant(text))
        }
    }
}
#endif
