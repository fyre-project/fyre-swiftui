import SwiftUI
import Testing
import FyreCraneMock
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

@MainActor
@Suite("Shapes and colors", .oneAtATime)
struct ShapeTests {
    private let size = CGSize(width: 100, height: 50)

    @Test func rectangle() async throws {
        try await expectMatch(#"<Rectangle style="padding(10)" />"#, size: size) {
            Rectangle().padding(10)
        }
    }

    @Test("A shadow without a color has the one that SwiftUI gives it", arguments: [
        ("inner(radius: 12)", ShadowStyle.inner(radius: 12)), ("drop(radius: 6)", .drop(radius: 6)),
        ("inner(radius: 8, x: 4, y: 4)", .inner(radius: 8, x: 4, y: 4)),
    ])
    func shadowWithoutAColor(text: String, shadow: ShadowStyle) async throws {
        try await expectMatch("<Circle style=\"fill(.orange.shadow(.\(text))).padding(20)\" />") {
            Circle().fill(.orange.shadow(shadow)).padding(20)
        }
    }

    @Test(arguments: [
        (#"cornerRadius="5""#, RoundedRectangle(cornerRadius: 5)),
        (#"cornerRadius="20""#, RoundedRectangle(cornerRadius: 20)),
        ("cornerSize='5,&#10; 10'", RoundedRectangle(cornerSize: CGSize(width: 5, height: 10))),
        (#"cornerSize="5,10" cornerRadius="15""#, RoundedRectangle(cornerSize: CGSize(width: 5, height: 10))),
        (#"cornerRadius="20" cornerStyle="continuous""#, RoundedRectangle(cornerRadius: 20, style: .continuous)),
        (#"cornerRadius="20" cornerStyle="circular""#, RoundedRectangle(cornerRadius: 20, style: .circular)),
    ])
    func roundedRectangle(attributes: String, expected: RoundedRectangle) async throws {
        try await expectMatch("<RoundedRectangle \(attributes) />", size: size) {
            expected
        }
    }

    @Test(arguments: [
        (".circle", "Circle()", AnyShape(Circle())),
        (".ellipse", "Ellipse()", AnyShape(Ellipse())),
        (".capsule", "Capsule()", AnyShape(Capsule())),
        (".capsule(style: .circular)", "Capsule(style: .circular)", AnyShape(Capsule(style: .circular))),
        (".rect", "Rectangle()", AnyShape(Rectangle())),
        (".rect(cornerRadius: 20)", "RoundedRectangle(cornerRadius: 20)", AnyShape(RoundedRectangle(cornerRadius: 20))),
        (
            ".rect(cornerSize: CGSize(width: 25, height: 15), style: .circular)",
            "RoundedRectangle(cornerSize: CGSize(width: 25, height: 15), style: .circular)",
            AnyShape(RoundedRectangle(cornerSize: CGSize(width: 25, height: 15), style: .circular))
        ),
        (
            ".rect(topLeadingRadius: 20, bottomTrailingRadius: 30)",
            "UnevenRoundedRectangle(topLeadingRadius: 20, bottomTrailingRadius: 30)",
            AnyShape(UnevenRoundedRectangle(topLeadingRadius: 20, bottomTrailingRadius: 30))
        ),
        (".containerRelative", "ContainerRelativeShape()", AnyShape(ContainerRelativeShape())),
    ])
    func shapeInAStyle(shortForm: String, type: String, expected: AnyShape) async throws {
        try await expectMatch("""
        <HStack style="containerShape(.rect(cornerRadius: 20))">
            <Color name="blue" style="clipShape(\(shortForm))" />
            <Color name="blue" style="clipShape(\(type))" />
            <Color name="clear" style="background(.blue, in: \(type))" />
        </HStack>
        """, size: CGSize(width: 320, height: 60)) {
            HStack {
                Color.blue.clipShape(expected)
                Color.blue.clipShape(expected)
                Color.clear.background(.blue, in: expected)
            }
            .containerShape(.rect(cornerRadius: 20))
        }
    }

    @Test func roundedCornersOfOtherModifiers() async throws {
        try await expectMatch(#"<Color name="clear" style="background(.blue, in: .rect(cornerRadius: 20))" />"#, size: size) {
            Color.clear.background(.blue, in: .rect(cornerRadius: 20))
        }
        try await expectMatch(#"<Color name="blue" style="cornerRadius(20)" />"#, size: size) {
            Color.blue.cornerRadius(20)
        }
    }

    @Test func circle() async throws {
        try await expectMatch("<Circle />", size: size) {
            Circle()
        }
    }

    @Test func ellipse() async throws {
        try await expectMatch("<Ellipse />", size: size) {
            Ellipse()
        }
    }

    @Test func capsule() async throws {
        try await expectMatch("<Capsule />", size: size) {
            Capsule()
        }
        try await expectMatch("<Capsule />", size: CGSize(width: 50, height: 100)) {
            Capsule()
        }
        try await expectMatch(#"<Capsule cornerStyle="continuous" />"#, size: size) {
            Capsule(style: .continuous)
        }
        try await expectMatch(#"<Capsule cornerStyle="circular" />"#, size: size) {
            Capsule(style: .circular)
        }
    }

    @Test func containerRelativeShape() async throws {
        try await expectMatch("""
        <ZStack style="containerShape(.rect(cornerRadius: 20))">
            <ContainerRelativeShape style="fill(.blue)" />
            <ContainerRelativeShape style="strokeBorder(.red, lineWidth: 4).padding(8)" />
        </ZStack>
        """, size: size) {
            ZStack {
                ContainerRelativeShape().fill(.blue)
                ContainerRelativeShape().strokeBorder(.red, lineWidth: 4).padding(8)
            }
            .containerShape(.rect(cornerRadius: 20))
        }
    }

    @Test(arguments: [
        "10 10 m 90 10 l 50 40 l h",
        "0 0 m 50 50 100 0 q",
        "10 10 m 40 0 60 50 90 40 c",
        "10 10 80 30 re",
    ])
    func path(string: String) async throws {
        try await expectMatch(#"<Path string="\#(string)" />"#, size: size) {
            Path(string)!
        }
    }

    @Test func pathWithShapeModifiers() async throws {
        let string = "10 5 m 90 5 l 50 45 l h"
        try await expectMatch("""
        <HStack>
            <Path string="\(string)" style="fill(.blue)" />
            <Path string="\(string)" style="stroke(.red, lineWidth: 4)" />
            <Path string="\(string)" style="trim(from: 0, to: 0.5).stroke(.green, lineWidth: 4).padding(2)" />
        </HStack>
        """, size: CGSize(width: 320, height: 60)) {
            HStack {
                Path(string)!.fill(.blue)
                Path(string)!.stroke(.red, lineWidth: 4)
                Path(string)!.trim(from: 0, to: 0.5).stroke(.green, lineWidth: 4).padding(2)
            }
        }
    }

    /// As `Path(_:)` of SwiftUI, a path takes the operator after its numbers.
    @Test(arguments: ["M 10 10 L 90 40", "0 m", "0 0 m nan 10 l"])
    func noPath(string: String) async throws {
        try await expectReport(#"<VStack><Path string="\#(string)" /><Text>After</Text></VStack>"#) {
            VStack {
                Path()
                Text("After")
            }
        }
    }

    @Test("A <ButtonBorderShape> takes the shape that `buttonBorderShape` says, as `.automatic` does")
    func buttonBorderShape() async throws {
        try await expectMatch("""
        <HStack>
            <ButtonBorderShape />
            <ButtonBorderShape style="fill(.red).buttonBorderShape(.roundedRectangle(radius: 4))" />
            <ButtonBorderShape style="stroke(.blue, lineWidth: 4).buttonBorderShape(.circle)" />
        </HStack>
        """, size: CGSize(width: 320, height: 60)) {
            HStack {
                ButtonBorderShape.automatic
                ButtonBorderShape.automatic.fill(.red).buttonBorderShape(.roundedRectangle(radius: 4))
                ButtonBorderShape.automatic.stroke(.blue, lineWidth: 4).buttonBorderShape(.circle)
            }
        }
    }

    @available(iOS 27, macOS 27, tvOS 27, watchOS 27, visionOS 27, *)
    @Test("A <TextInputBorderShape> takes the shape that `textInputBorderShape` says, as `.automatic` does")
    func textInputBorderShape() async throws {
        try await expectMatch("""
        <HStack>
            <TextInputBorderShape />
            <TextInputBorderShape style="fill(.red).textInputBorderShape(.capsule)" />
        </HStack>
        """, size: CGSize(width: 320, height: 60)) {
            HStack {
                TextInputBorderShape.automatic
                TextInputBorderShape.automatic.fill(.red).textInputBorderShape(.capsule)
            }
        }
    }

    @Test(arguments: [
        ("", ConcentricRectangle()),
        (#"corners="8""#, ConcentricRectangle(corners: 8)),
        (#"corners="concentric" corners:minimum="12" isUniform="true""#, ConcentricRectangle(corners: .concentric(minimum: 12), isUniform: true)),
        (#"topLeadingCorner="2" bottomTrailingCorner="16""#, ConcentricRectangle(topLeadingCorner: 2, bottomTrailingCorner: .fixed(16))),
        (#"uniformTopCorners="4""#, ConcentricRectangle(uniformTopCorners: 4)),
        (#"uniformLeadingCorners="4" uniformTrailingCorners="18""#, ConcentricRectangle(uniformLeadingCorners: 4, uniformTrailingCorners: 18)),
        (#"uniformBottomCorners="concentric" uniformBottomCorners:minimum="4" topLeadingCorner="2""#, ConcentricRectangle(uniformBottomCorners: .concentric(minimum: 4), topLeadingCorner: 2)),
        (#"uniformTrailingCorners="14" bottomLeadingCorner="2""#, ConcentricRectangle(uniformTrailingCorners: 14, bottomLeadingCorner: 2)),
    ])
    func concentricRectangle(attributes: String, expected: ConcentricRectangle) async throws {
        try await expectMatch("""
        <ZStack style="frame(width: 90, height: 40).containerShape(.rect(cornerRadius: 20))">
            <ConcentricRectangle \(attributes) style="padding(4)" />
        </ZStack>
        """, size: size) {
            ZStack { expected.padding(4) }
                .frame(width: 90, height: 40)
                .containerShape(.rect(cornerRadius: 20))
        }
    }

    /// Initializers of SwiftUI don't take these together, so the corners stay concentric.
    @Test(arguments: [
        #"corners="round""#,
        #"corners=".concentric""#,
        #"corners="concentric(minimum: 12)""#,
        #"isUniform="true""#,
        #"uniformTopCorners="4" topLeadingCorner="2""#,
        #"corners="4" topLeadingCorner="2""#,
    ])
    func noConcentricRectangle(attributes: String) async throws {
        try await expectReport(#"<ZStack style="containerShape(.rect(cornerRadius: 20))"><ConcentricRectangle \#(attributes) /></ZStack>"#) {
            ZStack { ConcentricRectangle() }.containerShape(.rect(cornerRadius: 20))
        }
    }

    #if os(macOS)
    @Test("VoiceOver reads nothing for a shape or an <EmptyView>, as in SwiftUI")
    func voiceOver() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <VStack>
            <Text>Before</Text>
            <Path string="0 0 m 40 0 l 20 20 l h" />
            <ButtonBorderShape />
            <ConcentricRectangle />
            <TextInputBorderShape />
            <EmptyView />
            <Text>After</Text>
        </VStack>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 200, height: 400))
        let words = { window.accessibilityElements.flatMap(\.all).flatMap { [$0.label, $0.value].compactMap(\.self) } }
        let isRead = await waitUntil { words() == ["Before", "After"] }
        #expect(isRead, "\(words())")
        window.close()
        await engine.shutdown()
    }
    #endif

    /// Checks that `vml` looks like `expected` and reports an attribute.
    private func expectReport(_ vml: String, @ViewBuilder expected: () -> some View) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: vml)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/"))
        let hasLoaded = await waitUntil { session.hasRenderedBody }
        #expect(hasLoaded)
        await expectMatch(session.pageAlone, size: size, expected: expected)
        #expect(await waitUntil { session.reports.map { $0.prefix(13) } == ["FYRE-ATTR-001"] })
        await engine.shutdown()
    }

    @Test func fillStrokeAndTrim() async throws {
        try await expectMatch(
            #"<Circle style="trim(from: 0, to: 0.72).stroke(.blue, lineWidth: 8).padding(10)" />"#,
            size: CGSize(width: 100, height: 100)
        ) {
            Circle().trim(from: 0, to: 0.72).stroke(.blue, lineWidth: 8).padding(10)
        }
    }

    @Test(arguments: [
        (#"name="red""#, Color.red),
        (#"name="red" opacity="0.5""#, Color.red.opacity(0.5)),
        (#"red="1" green="0.5" blue="0.25""#, Color(red: 1, green: 0.5, blue: 0.25)),
        (#"red="1" green="0.5" blue="0.25" opacity="0.5""#, Color(red: 1, green: 0.5, blue: 0.25, opacity: 0.5)),
        (#"red="1" green="0.5" blue="0.25" colorSpace="sRGB""#, Color(.sRGB, red: 1, green: 0.5, blue: 0.25)),
        (#"red="1" green="0.5" blue="0.25" colorSpace="sRGBLinear""#, Color(.sRGBLinear, red: 1, green: 0.5, blue: 0.25)),
        (#"red="1" green="0.5" blue="0.25" colorSpace="displayP3""#, Color(.displayP3, red: 1, green: 0.5, blue: 0.25)),
    ])
    func color(attributes: String, color: Color) async throws {
        try await expectMatch(#"<Color \#(attributes) style="padding(10)" />"#, size: size) {
            color.padding(10)
        }
    }
}
