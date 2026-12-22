import SwiftUI
import Testing
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

@MainActor
@Suite("Gradients", .oneAtATime)
struct GradientTests {
    private let size = CGSize(width: 100, height: 50)
    private let colors = [Color.red, .blue]
    private let stops = [Gradient.Stop(color: .red, location: 0.2), .init(color: .blue, location: 0.6)]

    @Test func linear() async throws {
        try await expectMatch(#"<LinearGradient colors="[.red, .blue]" startPoint=".top" endPoint=".bottom" />"#, size: size) {
            LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
        }
        try await expectMatch(#"<LinearGradient colors="[.red, .blue]" startPoint="top" endPoint="bottom" />"#, size: size) {
            LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
        }
        try await expectMatch("""
        <LinearGradient stops="[.init(color: .red, location: 0.2), .init(color: .blue, location: 0.6)]"
                        startPoint="UnitPoint(x: 0.1, y: 0)" endPoint=".bottomTrailing" />
        """, size: size) {
            LinearGradient(stops: stops, startPoint: UnitPoint(x: 0.1, y: 0), endPoint: .bottomTrailing)
        }
        try await expectMatch(#"<LinearGradient gradient="Gradient(colors: [.red, .blue])" />"#, size: size) {
            LinearGradient(gradient: Gradient(colors: colors), startPoint: .leading, endPoint: .trailing)
        }
    }

    @Test func radial() async throws {
        try await expectMatch("""
        <RadialGradient colors="[.red, .blue]" center=".leading" startRadius="10" endRadius="60" />
        """, size: size) {
            RadialGradient(colors: colors, center: .leading, startRadius: 10, endRadius: 60)
        }
        try await expectMatch("""
        <RadialGradient gradient=".init(stops: [.init(color: .red, location: 0.2), .init(color: .blue, location: 0.6)])" />
        """, size: size) {
            RadialGradient(gradient: Gradient(stops: stops), center: .center, startRadius: 0, endRadius: 100)
        }
    }

    @Test func angular() async throws {
        try await expectMatch(#"<AngularGradient colors="[.red, .blue]" center=".center" />"#, size: size) {
            AngularGradient(colors: colors, center: .center)
        }
        try await expectMatch(#"<AngularGradient colors="[.red, .blue]" center=".top" angle=".degrees(45)" />"#, size: size) {
            AngularGradient(colors: colors, center: .top, angle: .degrees(45))
        }
        try await expectMatch("""
        <AngularGradient stops="[.init(color: .red, location: 0.2), .init(color: .blue, location: 0.6)]"
                         center=".center" startAngle=".degrees(30)" endAngle=".radians(3)" />
        """, size: size) {
            AngularGradient(stops: stops, center: .center, startAngle: .degrees(30), endAngle: .radians(3))
        }
    }

    @Test func elliptical() async throws {
        try await expectMatch(#"<EllipticalGradient colors="[.red, .blue]" />"#, size: size) {
            EllipticalGradient(colors: colors)
        }
        try await expectMatch("""
        <EllipticalGradient colors="[.red, .blue]" center=".top" startRadiusFraction="0.1" endRadiusFraction="0.9" />
        """, size: size) {
            EllipticalGradient(colors: colors, center: .top, startRadiusFraction: 0.1, endRadiusFraction: 0.9)
        }
    }

    @Test func mesh() async throws {
        let colors: [Color] = [.red, .green, .blue, .yellow, .purple, .orange]
        try await expectMatch("""
        <MeshGradient width="3" height="2" points="[[0, 0], [0.7, 0], [1, 0], [0, 1], [0.3, 1], [1, 1]]"
                      colors="[.red, .green, .blue, .yellow, .purple, .orange]" />
        """, size: size) {
            MeshGradient(width: 3, height: 2, points: [[0, 0], [0.7, 0], [1, 0], [0, 1], [0.3, 1], [1, 1]], colors: colors)
        }
        try await expectMatch("""
        <MeshGradient width="3" height="2" points="[[0.2, 0], [0.7, 0], [1, 0], [0, 1], [0.3, 1], [1, 0.8]]"
                      colors="[.red, .green, .blue, .yellow, .purple, .orange]"
                      background=".gray" smoothsColors="false" colorSpace=".perceptual" />
        """, size: size) {
            MeshGradient(
                width: 3,
                height: 2,
                points: [[0.2, 0], [0.7, 0], [1, 0], [0, 1], [0.3, 1], [1, 0.8]],
                colors: colors,
                background: .gray,
                smoothsColors: false,
                colorSpace: .perceptual
            )
        }
    }

    @Test func meshOfCurves() async throws {
        func corner(_ x: Float, _ y: Float) -> MeshGradient.BezierPoint {
            .init(
                position: [x, y],
                leadingControlPoint: [x - 0.3, y + 0.2],
                topControlPoint: [x, y - 0.3],
                trailingControlPoint: [x + 0.3, y + 0.2],
                bottomControlPoint: [x, y + 0.3]
            )
        }
        func vml(_ x: Double, _ y: Double) -> String {
            """
            .init(position: [\(x), \(y)], leadingControlPoint: [\(x - 0.3), \(y + 0.2)], topControlPoint: [\(x), \(y - 0.3)],
                  trailingControlPoint: [\(x + 0.3), \(y + 0.2)], bottomControlPoint: [\(x), \(y + 0.3)])
            """
        }
        try await expectMatch("""
        <MeshGradient width="2" height="2" bezierPoints="[\(vml(0, 0)), \(vml(1, 0)), \(vml(0, 1)), \(vml(1, 1))]"
                      colors="[.red, .green, .blue, .yellow]" />
        """, size: size) {
            MeshGradient(
                width: 2,
                height: 2,
                bezierPoints: [corner(0, 0), corner(1, 0), corner(0, 1), corner(1, 1)],
                colors: [.red, .green, .blue, .yellow]
            )
        }
    }

    /// Each of them fills a `<Rectangle>`.
    @Test func inAStyle() async throws {
        let gradient = Gradient(colors: colors)
        try await expectFill(".linearGradient(Gradient(colors: [.red, .blue]), startPoint: .top, endPoint: .bottom)") {
            .init(.linearGradient(gradient, startPoint: .top, endPoint: .bottom))
        }
        try await expectFill(".radialGradient(Gradient(colors: [.red, .blue]), center: .leading, startRadius: 10, endRadius: 60)") {
            .init(.radialGradient(gradient, center: .leading, startRadius: 10, endRadius: 60))
        }
        try await expectFill("""
        .angularGradient(Gradient(colors: [.red, .blue]), center: .center, startAngle: .degrees(30), endAngle: .degrees(200))
        """) {
            .init(.angularGradient(gradient, center: .center, startAngle: .degrees(30), endAngle: .degrees(200)))
        }
        try await expectFill(".conicGradient(Gradient(colors: [.red, .blue]), center: .top, angle: .degrees(45))") {
            .init(.conicGradient(gradient, center: .top, angle: .degrees(45)))
        }
        try await expectFill("""
        .ellipticalGradient(.init(stops: [.init(color: .red, location: 0.2), .init(color: .blue, location: 0.6)]))
        """) {
            .init(.ellipticalGradient(Gradient(stops: stops)))
        }
    }

    @Test func ofAColorInAStyle() async throws {
        try await expectFill(".red.gradient") {
            .init(.red.gradient)
        }
        try await expectFill(".linearGradient(Color.red.opacity(0.8).gradient, startPoint: .leading, endPoint: .trailing)") {
            .init(.linearGradient(Color.red.opacity(0.8).gradient, startPoint: .leading, endPoint: .trailing))
        }
        try await expectFill(".radialGradient(.red.gradient, center: .leading, startRadius: 10, endRadius: 60)") {
            .init(.radialGradient(Color.red.gradient, center: .leading, startRadius: 10, endRadius: 60))
        }
        try await expectFill(".angularGradient(.red.gradient, startAngle: .degrees(30), endAngle: .degrees(200))") {
            .init(.angularGradient(Color.red.gradient, startAngle: .degrees(30), endAngle: .degrees(200)))
        }
        try await expectFill(".conicGradient(.red.gradient, center: .top)") {
            .init(.conicGradient(Color.red.gradient, center: .top))
        }
        try await expectFill(".ellipticalGradient(AnyGradient(Gradient(colors: [.red, .blue])))") {
            .init(.ellipticalGradient(AnyGradient(Gradient(colors: colors))))
        }
    }

    private func expectFill(
        _ style: String,
        sourceLocation: SourceLocation = #_sourceLocation,
        expected: () -> AnyShapeStyle
    ) async throws {
        try await expectMatch(#"<Rectangle style="fill(\#(style))" />"#, size: size, sourceLocation: sourceLocation) {
            Rectangle().fill(expected())
        }
    }

    @Test func modifiersAndBackground() async throws {
        try await expectMatch("""
        <Text style="padding(20).background(content: :sky)">
            Hello
            <LinearGradient template="sky" colors="[.red, .blue]" style="opacity(0.5).clipShape(.capsule)" />
        </Text>
        """) {
            Text("Hello").padding(20).background {
                LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing).opacity(0.5).clipShape(.capsule)
            }
        }
    }
}
