import SwiftUI
import Testing
#if canImport(FyreTestSupport)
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

    @Test(arguments: [
        (#"cornerRadius="5""#, RoundedRectangle(cornerRadius: 5)),
        (#"cornerRadius="20""#, RoundedRectangle(cornerRadius: 20)),
        (#"cornerWidth="5" cornerHeight="10""#, RoundedRectangle(cornerSize: CGSize(width: 5, height: 10))),
        (#"cornerWidth="5" cornerRadius="15""#, RoundedRectangle(cornerSize: CGSize(width: 5, height: 15))),
        (#"cornerHeight="5" cornerRadius="15""#, RoundedRectangle(cornerSize: CGSize(width: 15, height: 5))),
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

    @Test func fillStrokeAndTrim() async throws {
        try await expectMatch(
            #"<Circle style="trim(from: 0, to: 0.72).stroke(.blue, lineWidth: 8).padding(10)" />"#,
            size: CGSize(width: 100, height: 100)
        ) {
            Circle().trim(from: 0, to: 0.72).stroke(.blue, lineWidth: 8).padding(10)
        }
    }

    @Test(arguments: [
        (#"name="system-red""#, Color.red),
        (#"name="system-red" opacity="0.5""#, Color.red.opacity(0.5)),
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
