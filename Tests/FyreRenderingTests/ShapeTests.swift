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
        (#"cornerRadius="5""#, CGSize(width: 5, height: 5), RoundedCornerStyle.circular),
        (#"cornerWidth="5" cornerHeight="10""#, CGSize(width: 5, height: 10), .circular),
        (#"cornerWidth="5" cornerRadius="15""#, CGSize(width: 5, height: 15), .circular),
        (#"cornerHeight="5" cornerRadius="15""#, CGSize(width: 15, height: 5), .circular),
        (#"cornerRadius="10" cornerStyle="continuous""#, CGSize(width: 10, height: 10), .continuous),
    ])
    func roundedRectangle(attributes: String, cornerSize: CGSize, style: RoundedCornerStyle) async throws {
        try await expectMatch("<RoundedRectangle \(attributes) />", size: size) {
            RoundedRectangle(cornerSize: cornerSize, style: style)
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
            Capsule(style: .circular)
        }
        try await expectMatch("<Capsule />", size: CGSize(width: 50, height: 100)) {
            Capsule(style: .circular)
        }
        try await expectMatch(#"<Capsule cornerStyle="continuous" />"#, size: size) {
            Capsule(style: .continuous)
        }
    }

    @Test func containerRelativeShape() async throws {
        try await expectMatch("""
        <ZStack style="containerShape(.rect(cornerRadius: 20, style: .continuous))">
            <ContainerRelativeShape style="fill(.blue)" />
            <ContainerRelativeShape style="strokeBorder(.red, lineWidth: 4).padding(8)" />
        </ZStack>
        """, size: size) {
            ZStack {
                ContainerRelativeShape().fill(.blue)
                ContainerRelativeShape().strokeBorder(.red, lineWidth: 4).padding(8)
            }
            .containerShape(.rect(cornerRadius: 20, style: .continuous))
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
