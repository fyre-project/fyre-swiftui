import SwiftUI
import Testing
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

#if !os(watchOS)
@MainActor
@Suite("Line heights and symbols", .oneAtATime)
struct LineAndSymbolTests {
    @Test func lineHeights() async throws {
        guard #available(iOS 26, macOS 26, tvOS 26, visionOS 26, *) else { return }
        try await expectMatch("""
        <VStack spacing="8">
            <Text style="frame(width: 120).lineHeight(.tight)">A text that takes two lines</Text>
            <Text style="frame(width: 120).lineHeight(.multiple(factor: 2))">A text that takes two lines</Text>
            <Text style="frame(width: 120).lineHeight(.exact(points: 30))">A text that takes two lines</Text>
        </VStack>
        """) {
            LineHeights()
        }
    }

    /// As in SwiftUI, these keep an image an image too. The symbol has several colors in `.multicolor`.
    @Test func renderingModeAndRangeBeforeResizing() async throws {
        try await expectMatch("""
        <HStack spacing="8">
            <Image systemName="cloud.sun.rain.fill" style="symbolRenderingMode(.multicolor).resizable().scaledToFit().frame(width: 80)"/>
            <Image systemName="heart.fill" style="allowedDynamicRange(.high).resizable().scaledToFit().frame(width: 80)"/>
        </HStack>
        """) {
            HStack(spacing: 8) {
                Image(systemName: "cloud.sun.rain.fill")
                    .symbolRenderingMode(.multicolor).resizable().scaledToFit().frame(width: 80)
                Image(systemName: "heart.fill").allowedDynamicRange(.high).resizable().scaledToFit().frame(width: 80)
            }
        }
    }

    /// As in SwiftUI, these keep an image an image, so that it can still be resized.
    @Test func symbolsBeforeResizing() async throws {
        guard #available(iOS 26, macOS 26, tvOS 26, visionOS 26, *) else { return }
        try await expectMatch("""
        <HStack spacing="8">
            <Image systemName="heart.circle.fill" style="symbolColorRenderingMode(.gradient).resizable().frame(width: 80, height: 80)"/>
            <Image systemName="wifi" variableValue="0.5" style="symbolVariableValueMode(.draw).resizable().frame(width: 80, height: 60)"/>
        </HStack>
        """) {
            Symbols()
        }
    }
}

@available(iOS 26, macOS 26, tvOS 26, visionOS 26, *)
private struct LineHeights: View {
    var body: some View {
        VStack(spacing: 8) {
            Text("A text that takes two lines").frame(width: 120).lineHeight(.tight)
            Text("A text that takes two lines").frame(width: 120).lineHeight(.multiple(factor: 2))
            Text("A text that takes two lines").frame(width: 120).lineHeight(.exact(points: 30))
        }
    }
}

@available(iOS 26, macOS 26, tvOS 26, visionOS 26, *)
private struct Symbols: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "heart.circle.fill")
                .symbolColorRenderingMode(.gradient).resizable().frame(width: 80, height: 80)
            Image(systemName: "wifi", variableValue: 0.5)
                .symbolVariableValueMode(.draw).resizable().frame(width: 80, height: 60)
        }
    }
}
#endif
