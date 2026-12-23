import SwiftUI
import Testing
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

/// What only a text, an image or a shape can do comes before everything else, with and without a stylesheet.
@MainActor
@Suite("The order of modifiers", .oneAtATime)
struct StyleOrderTests {
    @Test(arguments: [true, false])
    func text(hasStylesheet: Bool) async throws {
        try await expectMatch(page(#"<Text style="padding(8).bold().background(.yellow).kerning(3)">Hello</Text>"#, hasStylesheet: hasStylesheet)) {
            Text("Hello").bold().kerning(3).padding(8).background(.yellow)
        }
    }

    @Test(arguments: [true, false])
    func image(hasStylesheet: Bool) async throws {
        try await expectMatch(page(#"<Image systemName="star" style="frame(width: 40, height: 80).resizable()" />"#, hasStylesheet: hasStylesheet)) {
            Image(systemName: "star").resizable().frame(width: 40, height: 80)
        }
    }

    @Test(arguments: [true, false])
    func shape(hasStylesheet: Bool) async throws {
        let style = "frame(width: 60, height: 60).trim(from: 0, to: 0.5).padding(10).stroke(.red, lineWidth: 4).background(.yellow)"
        try await expectMatch(page(#"<Circle style="\#(style)" />"#, hasStylesheet: hasStylesheet)) {
            Circle().trim(from: 0, to: 0.5).stroke(.red, lineWidth: 4)
                .frame(width: 60, height: 60).padding(10).background(.yellow)
        }
    }

    /// Every view has `offset`, not only a shape. So it stays where it is written.
    @Test(arguments: [true, false])
    func offsetOfAShape(hasStylesheet: Bool) async throws {
        let style = "fill(.red).frame(width: 60, height: 60).clipped().offset(x: 30)"
        try await expectMatch(page(#"<Rectangle style="\#(style)" />"#, hasStylesheet: hasStylesheet)) {
            Rectangle().fill(.red).frame(width: 60, height: 60).clipped().offset(x: 30)
        }
        try await expectMatch(page(#"<Rectangle style="frame(width: 60, height: 60).clipped().offset(x: 30)" />"#, hasStylesheet: hasStylesheet)) {
            Rectangle().frame(width: 60, height: 60).clipped().offset(x: 30)
        }
    }

    private func page(_ body: String, hasStylesheet: Bool) -> String {
        let head = hasStylesheet ? #"<style type="text/swiftui+vss">.other { opacity(0.5); }</style>"# : ""
        return "<!doctype swiftui+vml><vml><head>\(head)</head><body>\(body)</body></vml>"
    }
}
