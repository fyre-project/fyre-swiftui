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
    /// The picture of a view of SwiftUI. It comes before the one of the client, see ``renderedDrawing(of:scale:timeout:maximumAttempts:)``.
    private func drawing(of view: some View) async throws -> Drawing {
        try #require(await renderedDrawing(of: framed(view)))
    }

    /// The first picture of a view with a style of the client.
    private func styledDrawing(of view: some View) throws -> Drawing { try #require(drawingAtOnce(of: framed(view))) }

    private func framed(_ view: some View) -> some View { view.frame(width: 120, height: 80).padding(10).background(.white) }

    /// The shape around it has round corners, which `.concentric` follows.
    @Test func corners() async throws {
        func inCard(_ view: some View) -> some View { view.padding(8).background(.yellow).containerShape(.rect(cornerRadius: 30)) }
        let shapes: [(String, ConcentricRectangle)] = [
            ("corners: .concentric", .rect(corners: .concentric)), ("corners: .fixed(20)", .rect(corners: .fixed(20))),
            ("corners: .concentric(minimum: 25), isUniform: true", .rect(corners: .concentric(minimum: 25), isUniform: true)),
            (
                "topLeadingCorner: .fixed(30), topTrailingCorner: .concentric, bottomLeadingCorner: .fixed(0), bottomTrailingCorner: .fixed(5)",
                .rect(topLeadingCorner: .fixed(30), topTrailingCorner: .concentric, bottomLeadingCorner: .fixed(0), bottomTrailingCorner: .fixed(5))
            ),
            ("uniformTopCorners: .fixed(20), uniformBottomCorners: .concentric", .rect(uniformTopCorners: .fixed(20), uniformBottomCorners: .concentric)),
            ("uniformLeadingCorners: .fixed(20), uniformTrailingCorners: .fixed(0)", .rect(uniformLeadingCorners: .fixed(20), uniformTrailingCorners: .fixed(0))),
            (
                "uniformTopCorners: .fixed(20), bottomLeadingCorner: .fixed(0), bottomTrailingCorner: .fixed(9)",
                .rect(uniformTopCorners: .fixed(20), bottomLeadingCorner: .fixed(0), bottomTrailingCorner: .fixed(9))
            ),
            (
                "uniformBottomCorners: .fixed(20), topLeadingCorner: .fixed(0), topTrailingCorner: .fixed(9)",
                .rect(uniformBottomCorners: .fixed(20), topLeadingCorner: .fixed(0), topTrailingCorner: .fixed(9))
            ),
            (
                "uniformLeadingCorners: .fixed(20), topTrailingCorner: .fixed(0), bottomTrailingCorner: .fixed(9)",
                .rect(uniformLeadingCorners: .fixed(20), topTrailingCorner: .fixed(0), bottomTrailingCorner: .fixed(9))
            ),
            (
                "uniformTrailingCorners: .fixed(20), topLeadingCorner: .fixed(0), bottomLeadingCorner: .fixed(9)",
                .rect(uniformTrailingCorners: .fixed(20), topLeadingCorner: .fixed(0), bottomLeadingCorner: .fixed(9))
            ),
        ]
        let square = try await drawing(of: inCard(Color.red.clipShape(.rect)))
        for (text, shape) in shapes {
            let expected = try await drawing(of: inCard(Color.red.clipShape(shape)))
            #expect(!expected.looksLike(square), "\(text)")
            #expect(try styledDrawing(of: inCard(Color.red.styled("clipShape(.rect(\(text)))"))).looksLike(expected), "\(text)")
        }
    }

    @Test func shapeStyles() async throws {
        let star = Image(systemName: "star.fill"), rect = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        let styles: [(String, AnyShapeStyle)] = [
            (".image(Image(systemName: 'star.fill'), scale: 2)", AnyShapeStyle(.image(star, scale: 2))),
            (
                ".image(Image(systemName: 'star.fill'), sourceRect: CGRect(x: 0, y: 0, width: 0.5, height: 1))",
                AnyShapeStyle(.image(star, sourceRect: rect))
            ),
            ("Material.thick", AnyShapeStyle(Material.thick)), (".red.exposureAdjust(-2)", AnyShapeStyle(Color.red.exposureAdjust(-2))),
        ]
        for (text, style) in styles + [
            (".opacity(0.4)", AnyShapeStyle(.opacity(0.4))), (".shadow(.drop(radius: 4))", AnyShapeStyle(.shadow(.drop(radius: 4)))),
            (".red.headroom(0.5)", AnyShapeStyle(Color.red.headroom(0.5))),
        ] {
            let expected = try await drawing(of: Rectangle().foregroundStyle(style))
            #expect(try styledDrawing(of: Rectangle().styled("foregroundStyle(\(text))")).looksLike(expected), "\(text)")
        }
        #expect(try await !drawing(of: Rectangle().foregroundStyle(styles[0].1)).looksLike(drawing(of: Rectangle().foregroundStyle(styles[1].1))))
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

    #if !os(visionOS)
    @Test func glassButtons() async throws {
        try await expectMatch("<Button style=\"buttonStyle(.glass(.regular.tint(.green)))\">Save</Button>") {
            Button("Save") {}.buttonStyle(.glass(.regular.tint(.green)))
        }
    }
    #endif

    #if os(macOS)
    @Test func backgroundOfTheWindow() async throws {
        try await expectMatch("<VStack style=\"containerBackground(.green, for: .window)\"><Text>Hills</Text></VStack>") {
            VStack { Text("Hills") }.containerBackground(.green, for: .window)
        }
    }
    #endif
}
