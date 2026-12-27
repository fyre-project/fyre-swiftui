import SwiftUI
import Testing
import FyreCraneMock
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// What SwiftUI sets for all texts in a view.
enum TextStyle: String, CaseIterable, ViewModifier {
    case bold = "bold()"
    case notBold = "bold(false)"
    case italic = "italic()"
    case notItalic = "italic(false)"
    case weight = "fontWeight(.heavy)"
    case width = "fontWidth(.expanded)"
    case design = "fontDesign(.serif)"
    case underline = "underline(true, pattern: .dot, color: .red)"
    case notUnderlined = "underline(false)"
    case strikethrough = "strikethrough()"
    case kerning = "kerning(3)"
    case tracking = "tracking(3)"
    case baseline = "baselineOffset(3)"
    case monospaced = "monospaced()"
    case digits = "monospacedDigit()"
    case letters = "textCase(.uppercase)"
    case scale = "textScale(.secondary)"

    func body(content: Content) -> some View {
        switch self {
        case .bold: content.bold()
        case .notBold: content.bold(false)
        case .italic: content.italic()
        case .notItalic: content.italic(false)
        case .weight: content.fontWeight(.heavy)
        case .width: content.fontWidth(.expanded)
        case .design: content.fontDesign(.serif)
        case .underline: content.underline(true, pattern: .dot, color: .red)
        case .notUnderlined: content.underline(false)
        case .strikethrough: content.strikethrough()
        case .kerning: content.kerning(3)
        case .tracking: content.tracking(3)
        case .baseline: content.baselineOffset(3)
        case .monospaced: content.monospaced()
        case .digits: content.monospacedDigit()
        case .letters: content.textCase(.uppercase)
        case .scale: content.textScale(.secondary)
        }
    }
}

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

    /// The style of a text that is on a field, around it, or on it inside of another one.
    @Test(arguments: TextStyle.allCases)
    func styledTextField(style: TextStyle) async throws {
        try await expectMatch("""
        <VStack>
            <TextField value="Ada 12" style="\(style.rawValue)" />
            <VStack style="\(style.rawValue)"><TextField value="Ada 12" /><Text markdown="**Name** 12" /></VStack>
            <VStack style="bold().italic().fontWidth(.expanded).kerning(2).underline()">
                <TextField value="Ada 12" style="\(style.rawValue)" /><Text>Name 12</Text>
            </VStack>
        </VStack>
        """) {
            VStack {
                TextField("", text: .constant("Ada 12")).modifier(style)
                VStack {
                    TextField("", text: .constant("Ada 12"))
                    Text("**Name** 12")
                }
                .modifier(style)
                VStack {
                    TextField("", text: .constant("Ada 12")).modifier(style)
                    Text("Name 12")
                }
                .bold().italic().fontWidth(.expanded).kerning(2).underline()
            }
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

    /// In a row on iOS, SwiftUI makes an editor smaller than its text, and lets the text scroll. On a busy device, its list measures
    /// all rows once more a moment later, and then they get higher. So SwiftUI's own editor is on the same page.
    @Test(arguments: ["VStack", "List", "Form"], [false, true])
    func heightOfATextEditor(container: String, isRich: Bool) async throws {
        for text in ["One line", EditorPage.longText] {
            for style in ["", "frame(minHeight: 84)", "frame(height: 84)"] {
                let page = try await EditorPage(text, isRich: isRich, style: style, in: container)
                let heights = try #require(await waitUntilStill(page.heights))
                // In a stack, both share the space, and one can get a pixel more.
                #expect(abs(heights[0] - heights[1]) < 1, "\(heights) with \(text.count) letters, \(style)")
                await page.close()
            }
        }
    }

    /// Whenever an editor updates, SwiftUI measures it again, and then its row gets higher. When another page covers an editor,
    /// SwiftUI often does that by itself. So the row may only get as high as that of SwiftUI's own editor on the same page.
    @Test(arguments: [false, true])
    func heightOfATextEditorAfterAnotherPage(isRich: Bool) async throws {
        let page = try await EditorPage(EditorPage.longText, isRich: isRich, in: "Form")
        let before = try #require(await waitUntilStill(page.heights))
        page.session.navigate(to: try #require(URL(string: "https://fyre.local/next")), presentationHint: .push)
        #expect(await waitUntil { page.session.showsNextPage && page.heights() == nil })
        page.session.goBack()
        #expect(await waitUntil { !page.session.showsNextPage && page.heights() != nil })
        let after = try #require(await waitUntilStill(page.heights))
        #expect(after[0] == before[0] || after[0] <= after[1], "\(before), \(after)")
        await page.close()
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

    @Test("A stepper shows its value in the format of the page")
    func stepperWithAFormat() async throws {
        try await expectMatch(#"<Stepper value="1234.5" format="number">Count</Stepper>"#) {
            Stepper("Count", value: .constant(1234.5), format: .number)
        }
        try await expectMatch(#"<Stepper value="0.5" step="0.1" in="0...1" format="percent">Volume</Stepper>"#) {
            Stepper("Volume", value: .constant(0.5), in: 0...1, step: 0.1, format: .percent)
        }
        try await expectMatch(#"<Stepper value="1234.5" format="currency" currencyCode="EUR">Price</Stepper>"#) {
            Stepper("Price", value: .constant(1234.5), format: .currency(code: "EUR"))
        }
    }
    #endif
}

#if !os(tvOS)
/// A page with a text editor, and with one of SwiftUI's own below it that has the same text and the same style.
@MainActor
private final class EditorPage {
    /// Higher than a row.
    static let longText = (1...8).map { "Line \($0)" }.joined(separator: "\n")

    let session: FyreTabSession
    private let engine: FyreEngine
    private let window: HostedWindow<FyreView>

    init(_ text: String, isRich: Bool, style: String = "", in container: String) async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView("StockEditor") { _ in Self.stockEditor(text, isRich: isRich) }
        let host = LocalVMLMockHost()
        let value = text.replacing("\n", with: "&#10;")
        let editors = #"<TextEditor value="\#(value)" rich="\#(isRich)" style="\#(style)" /><StockEditor style="\#(style)" />"#
        host.registerRoute("/notes", vml: "<NavigationStack><\(container)>\(editors)</\(container)></NavigationStack>")
        host.registerRoute("/next", vml: "<NavigationStack><Text>Next</Text></NavigationStack>")
        engine = FyreEngine(host: host, registry: registry)
        session = try await engine.openTab(url: URL(string: "https://fyre.local/notes"))
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 600))
    }

    @ViewBuilder
    private static func stockEditor(_ text: String, isRich: Bool) -> some View {
        if isRich {
            TextEditor(text: .constant(AttributedString(text)))
        } else {
            TextEditor(text: .constant(text))
        }
    }

    /// How high the editor of the page is, and then how high SwiftUI's own is. `nil` while another page covers them.
    func heights() -> [Double]? {
        window.layout()
        var nodes = [session.store.root].compactMap(\.self)
        var heights: [String: Double] = [:]
        while let node = nodes.popLast() {
            heights[node.tagName] = session.places.clientRects(for: node.id).first?.height
            nodes += node.children
        }
        guard let own = heights["TextEditor"], let stock = heights["StockEditor"] else { return nil }
        return [own, stock]
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}
#endif
