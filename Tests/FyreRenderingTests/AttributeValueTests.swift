import enum FyreSwiftUI.FyreDiagnostics
import SwiftUI
import Testing
#if canImport(FyreTestSupport)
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

    @Test func toggles() async throws {
        let cases = [
            ("", false), (#"isOn="1""#, true), (#"isOn="0""#, false), (#"isOn="""#, false), (#"isOn="yes""#, false),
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
        let interval = #"timerIntervalStart="1970-01-01T00:00:00Z" timerIntervalEnd="1970-01-01T00:01:00Z""#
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

    private func page(_ elements: [String]) -> String {
        "<VStack>\(elements.joined())</VStack>"
    }
}
