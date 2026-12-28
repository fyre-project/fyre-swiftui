import FyreSwiftUI
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Values of styles whose effect a picture shows.
@MainActor
@Suite("Values of styles in pictures", .oneAtATime)
struct ValueTests {
    private func drawing(of view: some View) throws -> Drawing {
        let renderer = ImageRenderer(content: view.frame(width: 120, height: 80).padding(10).background(.white))
        return try #require(renderer.cgImage.flatMap { Drawing($0, scale: 1) })
    }

    @Test("A symbol that comes or goes", arguments: ["disappear", "drawOff.byLayer", "appear", "drawOn"])
    func symbol(effect: String) async throws {
        let page = "<VStack><Text>Wi-Fi</Text><Image systemName='wifi' style=\"font(.largeTitle).symbolEffect(.\(effect))\" /></VStack>"
        func stack(_ symbol: some View) -> some View {
            VStack {
                Text("Wi-Fi")
                symbol.font(.largeTitle)
            }
        }
        let symbol = Image(systemName: "wifi")
        switch effect {
        case "disappear": try await expectMatch(page, patience: .seconds(1)) { stack(symbol.symbolEffect(.disappear)) }
        case "drawOff.byLayer": try await expectMatch(page, patience: .seconds(1)) { stack(symbol.symbolEffect(.drawOff.byLayer)) }
        case "appear": try await expectMatch(page, patience: .seconds(1)) { stack(symbol.symbolEffect(.appear)) }
        default: try await expectMatch(page, patience: .seconds(1)) { stack(symbol.symbolEffect(.drawOn)) }
        }
}
