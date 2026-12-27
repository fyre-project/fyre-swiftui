import enum FyreSwiftUI.FyreDiagnostics
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Each test draws all its cases on one page. Some of them give a warning, which would cover a part of the page.
@MainActor
@Suite("Values of attributes", .oneAtATime)
struct AttributeValueTests {
    private let size = CGSize(width: 320, height: 640)

    init() {
        FyreDiagnostics.minimumSeverity = .error
    }

    // MARK: - True and False

    @Test func toggles() async throws {
        let cases = [
            ("", false), (#"isOn="1""#, true), (#"isOn="0""#, false), ("isOn", true), (#"isOn="""#, true), (#"isOn="yes""#, false),
            (#"checked="""#, true), (#"checked="checked""#, true), (#"checked="0""#, false), (#"checked="yes""#, false),
        ]
        try await expectMatch(page(cases.map { "<Toggle \($0.0)>Switch</Toggle>" }), size: size) {
            VStack {
                ForEach(cases, id: \.0) { Toggle("Switch", isOn: .constant($0.1)) }
            }
        }
    }

    @Test func disabledButtons() async throws {
        let cases = [
            ("", false), (#"disabled="0""#, false), (#"disabled="no""#, false),
            (#"disabled="1""#, true), (#"disabled="""#, true), (#"disabled="disabled""#, true),
        ]
        try await expectMatch(page(cases.map { "<Button \($0.0)>Buy</Button>" }), size: size) {
            VStack {
                ForEach(cases, id: \.0) { Button("Buy") {}.disabled($0.1) }
            }
        }
    }

    /// Without `countsDown`, SwiftUI counts down.
    @Test func countdowns() async throws {
        let cases = [("", true), (#"countsDown="1""#, true), (#"countsDown="0""#, false), (#"countsDown="no""#, true)]
        let interval = #"timerInterval:start="1970-01-01T00:00:00Z" timerInterval:end="1970-01-01T00:01:00Z""#
        try await expectMatch(page(cases.map { "<ProgressView \(interval) \($0.0) />" }), size: size) {
            VStack {
                ForEach(cases, id: \.0) {
                    ProgressView(
                        timerInterval: Date(timeIntervalSince1970: 0)...Date(timeIntervalSince1970: 60),
                        countsDown: $0.1
                    )
                }
            }
        }
    }

    // MARK: - attr() in a Style

    /// What `padding(attr(…))` adds to a text. It adds nothing if it is skipped.
    @Test func paddings() async throws {
        let cases: [(attribute: String, argument: String, padding: CGFloat)] = [
            (#"pad="20""#, "attr(pad)", 20),
            (#"pad="20""#, "attr(pad, 14)", 20),
            (#"pad="20""#, "attr(pad type(length), 14)", 20),
            (#"pad="20px""#, "attr(pad type(length), 14)", 20),
            ("", "attr(pad, 14)", 14),
            ("", "attr(pad type(number), 14)", 14),
            ("", "attr(pad)", 0),
            (#"pad="wide""#, "attr(pad type(number), 14)", 14),
            (#"pad="wide""#, "attr(pad type(number))", 0),
            // Without a type every value fits, so nothing takes the fallback.
            (#"pad="wide""#, "attr(pad, 14)", 0),
        ]
        let texts = cases.map { #"<Text \#($0.attribute) style="padding(\#($0.argument)).background(.yellow)">A</Text>"# }
        try await expectMatch(page(texts), size: size) {
            VStack {
                ForEach(cases.indices, id: \.self) { Text("A").padding(cases[$0].padding).background(.yellow) }
            }
        }
    }

    @Test func disabledByAttr() async throws {
        let cases = [
            ("1", "attr(on)", true), ("0", "attr(on)", false), ("true", "attr(on)", true), ("yes", "attr(on)", false),
            ("", "attr(on type(boolean))", true), ("on", "attr(on type(boolean))", true),
            ("yes", "attr(on type(boolean), 1)", true),
        ]
        let buttons = cases.map { #"<Button on="\#($0.0)" style="disabled(\#($0.1))">Buy</Button>"# }
        try await expectMatch(page(buttons), size: size) {
            VStack {
                ForEach(cases.indices, id: \.self) { Button("Buy") {}.disabled(cases[$0].2) }
            }
        }
    }

    #if os(iOS) || os(macOS) || os(visionOS)
    /// A number, `true` and `false` are drawn as they are written.
    @Test func texts() async throws {
        let cases = [
            ("Orders", "attr(count)"), ("1.50", "attr(count)"), ("-3.0", "attr(count)"), ("true", "attr(count)"),
            ("2026", "attr(count type(string))"), ("true", "attr(count type(string))"),
        ]
        let rows = cases.map { #"<Text count="\#($0.0)" style="badge(\#($0.1))">Mail</Text>"# }
        try await expectMatch("<List>\(rows.joined())</List>", size: size) {
            List {
                ForEach(cases.indices, id: \.self) { Text("Mail").badge(cases[$0].0) }
            }
        }
    }
    #endif

    private func page(_ elements: [String]) -> String {
        "<VStack>\(elements.joined())</VStack>"
    }
}
