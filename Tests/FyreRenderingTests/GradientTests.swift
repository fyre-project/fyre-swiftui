import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

@MainActor
@Suite("Gradients", .oneAtATime)
struct GradientTests {
    private let size = CGSize(width: 100, height: 50)
    private let colors = [Color.red, .blue]
    private let stops = [Gradient.Stop(color: .red, location: 0.2), .init(color: .blue, location: 0.6)]

    @Test func linear() async throws {
        try await expectMatch(#"<LinearGradient colors="red,blue" startPoint="top" endPoint="bottom" />"#, size: size) {
            LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
        }
        try await expectMatch("""
        <LinearGradient stops='[{"color": "red", "location": 0.2}, {"color": "blue", "location": 0.6}]'
                        startPoint="0.1,0" endPoint="bottomTrailing" />
        """, size: size) {
            LinearGradient(stops: stops, startPoint: UnitPoint(x: 0.1, y: 0), endPoint: .bottomTrailing)
        }
        try await expectMatch(#"<LinearGradient colors="red, blue" />"#, size: size) {
            LinearGradient(gradient: Gradient(colors: colors), startPoint: .leading, endPoint: .trailing)
        }
    }

    @Test func radial() async throws {
        try await expectMatch("""
        <RadialGradient colors="red,blue" center="leading" startRadius="10" endRadius="60" />
        """, size: size) {
            RadialGradient(colors: colors, center: .leading, startRadius: 10, endRadius: 60)
        }
        try await expectMatch("""
        <RadialGradient stops='[{"color": "red", "location": 0.2}, {"color": "blue", "location": 0.6}]' />
        """, size: size) {
            RadialGradient(gradient: Gradient(stops: stops), center: .center, startRadius: 0, endRadius: 100)
        }
    }

    @Test func angular() async throws {
        try await expectMatch(#"<AngularGradient colors="red,blue" center="center" />"#, size: size) {
            AngularGradient(colors: colors, center: .center)
        }
        try await expectMatch(#"<AngularGradient colors="red,blue" center="top" angle="45" />"#, size: size) {
            AngularGradient(colors: colors, center: .top, angle: .degrees(45))
        }
        try await expectMatch("""
        <AngularGradient stops='[{"color": "red", "location": 0.2}, {"color": "blue", "location": 0.6}]'
                         center="center" startAngle="30" endAngle="172.5" />
        """, size: size) {
            AngularGradient(stops: stops, center: .center, startAngle: .degrees(30), endAngle: .degrees(172.5))
        }
    }

    @Test func elliptical() async throws {
        try await expectMatch(#"<EllipticalGradient colors="red,blue" />"#, size: size) {
            EllipticalGradient(colors: colors)
        }
        try await expectMatch("""
        <EllipticalGradient colors="red,blue" center="top" startRadiusFraction="0.1" endRadiusFraction="0.9" />
        """, size: size) {
            EllipticalGradient(colors: colors, center: .top, startRadiusFraction: 0.1, endRadiusFraction: 0.9)
        }
    }

    @Test func mesh() async throws {
        let colors: [Color] = [.red, .green, .blue, .yellow, .purple, .orange]
        try await expectMatch("""
        <MeshGradient width="3" height="2" points="[[0, 0], [0.7, 0], [1, 0], [0, 1], [0.3, 1], [1, 1]]"
                      colors="red,green,blue,yellow,purple,orange" />
        """, size: size) {
            MeshGradient(width: 3, height: 2, points: [[0, 0], [0.7, 0], [1, 0], [0, 1], [0.3, 1], [1, 1]], colors: colors)
        }
        try await expectMatch("""
        <MeshGradient width="3" height="2" points="[[0.2, 0], [0.7, 0], [1, 0], [0, 1], [0.3, 1], [1, 0.8]]"
                      colors="red,green,blue,yellow,purple,orange"
                      background="gray" smoothsColors="false" colorSpace="perceptual" />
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
            {"position": [\(x), \(y)], "leadingControlPoint": [\(x - 0.3), \(y + 0.2)], "topControlPoint": [\(x), \(y - 0.3)],
             "trailingControlPoint": [\(x + 0.3), \(y + 0.2)], "bottomControlPoint": [\(x), \(y + 0.3)]}
            """
        }
        try await expectMatch("""
        <MeshGradient width="2" height="2" bezierPoints='[\(vml(0, 0)), \(vml(1, 0)), \(vml(0, 1)), \(vml(1, 1))]'
                      colors="red,green,blue,yellow" />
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

    @Test func gradientTypesInFill() async throws {
        let gradient = Gradient(colors: colors)
        let stopSyntax = "[.init(color: .red, location: 0.2), Gradient.Stop(color: .blue, location: 0.6)]"
        let wide = CGSize(width: 320, height: 60)

        try await expectMatch("""
        <HStack>
            <Rectangle style="fill(LinearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom))" />
            <Rectangle style="fill(LinearGradient(stops: \(stopSyntax), startPoint: .leading, endPoint: .trailing))" />
            <Rectangle style="fill(LinearGradient(gradient: Gradient(colors: [.red, .blue]), startPoint: .topLeading, endPoint: .bottomTrailing))" />
        </HStack>
        """, size: wide) {
            HStack {
                Rectangle().fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                Rectangle().fill(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
                Rectangle().fill(LinearGradient(gradient: gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }

        try await expectMatch("""
        <HStack>
            <Rectangle style="fill(RadialGradient(colors: [.red, .blue], center: .leading, startRadius: 5, endRadius: 55))" />
            <Rectangle style="fill(RadialGradient(stops: \(stopSyntax), center: .center, startRadius: 0, endRadius: 45))" />
            <Rectangle style="fill(RadialGradient(gradient: .init(colors: [.red, .blue]), center: .top, startRadius: 4, endRadius: 50))" />
        </HStack>
        """, size: wide) {
            HStack {
                Rectangle().fill(RadialGradient(colors: colors, center: .leading, startRadius: 5, endRadius: 55))
                Rectangle().fill(RadialGradient(stops: stops, center: .center, startRadius: 0, endRadius: 45))
                Rectangle().fill(RadialGradient(gradient: gradient, center: .top, startRadius: 4, endRadius: 50))
            }
        }

        try await expectMatch("""
        <HStack>
            <Rectangle style="fill(AngularGradient(colors: [.red, .blue], center: .center, startAngle: .degrees(30), endAngle: .degrees(200)))" />
            <Rectangle style="fill(AngularGradient(stops: \(stopSyntax), center: .center, angle: .degrees(45)))" />
            <Rectangle style="fill(AngularGradient(gradient: Gradient(colors: [.red, .blue]), center: .top, angle: .degrees(90)))" />
            <Rectangle style="fill(AngularGradient(colors: [.red, .blue], center: .center))" />
        </HStack>
        """, size: wide) {
            HStack {
                Rectangle().fill(AngularGradient(colors: colors, center: .center, startAngle: .degrees(30), endAngle: .degrees(200)))
                Rectangle().fill(AngularGradient(stops: stops, center: .center, angle: .degrees(45)))
                Rectangle().fill(AngularGradient(gradient: gradient, center: .top, angle: .degrees(90)))
                Rectangle().fill(AngularGradient(colors: colors, center: .center))
            }
        }

        try await expectMatch("""
        <HStack>
            <Rectangle style="fill(EllipticalGradient(colors: [.red, .blue]))" />
            <Rectangle style="fill(EllipticalGradient(stops: \(stopSyntax), center: .top, startRadiusFraction: 0.1, endRadiusFraction: 0.9))" />
            <Rectangle style="fill(EllipticalGradient(gradient: Gradient(colors: [.red, .blue]), center: .leading, startRadiusFraction: 0.05, endRadiusFraction: 0.7))" />
        </HStack>
        """, size: wide) {
            HStack {
                Rectangle().fill(EllipticalGradient(colors: colors))
                Rectangle().fill(EllipticalGradient(stops: stops, center: .top, startRadiusFraction: 0.1, endRadiusFraction: 0.9))
                Rectangle().fill(EllipticalGradient(gradient: gradient, center: .leading, startRadiusFraction: 0.05, endRadiusFraction: 0.7))
            }
        }

        let meshColors: [Color] = [.red, .green, .blue, .yellow]
        func bezierCorner(_ x: Float, _ y: Float) -> MeshGradient.BezierPoint {
            .init(
                position: [x, y],
                leadingControlPoint: [x - 0.25, y + 0.25],
                topControlPoint: [x, y - 0.25],
                trailingControlPoint: [x + 0.25, y + 0.25],
                bottomControlPoint: [x, y + 0.25]
            )
        }
        func bezierSyntax(_ x: Double, _ y: Double) -> String {
            """
            .init(position: [\(x), \(y)], leadingControlPoint: [\(x - 0.25), \(y + 0.25)], topControlPoint: [\(x), \(y - 0.25)], trailingControlPoint: [\(x + 0.25), \(y + 0.25)], bottomControlPoint: [\(x), \(y + 0.25)])
            """
        }
        let bezierList = "[\(bezierSyntax(0, 0)), \(bezierSyntax(1, 0)), \(bezierSyntax(0, 1)), \(bezierSyntax(1, 1))]"
        try await expectMatch("""
        <HStack>
            <Rectangle style="fill(MeshGradient(width: 2, height: 2, points: [[0, 0], [1, 0], [0, 1], [1, 1]], colors: [.red, .green, .blue, .yellow]))" />
            <Rectangle style="fill(MeshGradient(width: 2, height: 2, locations: .points([[0.2, 0], [1, 0], [0, 1], [1, 0.8]]), colors: .colors([.red, .green, .blue, .yellow]), background: .gray, smoothsColors: false, colorSpace: .perceptual))" />
            <Rectangle style="fill(MeshGradient(width: 2, height: 2, bezierPoints: \(bezierList), colors: [.red, .green, .blue, .yellow]))" />
            <Rectangle style="fill(Gradient(colors: [.red, .blue]).colorSpace(.perceptual))" />
        </HStack>
        """, size: wide) {
            HStack {
                Rectangle().fill(MeshGradient(width: 2, height: 2, points: [[0, 0], [1, 0], [0, 1], [1, 1]], colors: meshColors))
                Rectangle().fill(
                    MeshGradient(
                        width: 2,
                        height: 2,
                        locations: .points([[0.2, 0], [1, 0], [0, 1], [1, 0.8]]),
                        colors: .colors(meshColors),
                        background: .gray,
                        smoothsColors: false,
                        colorSpace: .perceptual
                    )
                )
                Rectangle().fill(
                    MeshGradient(
                        width: 2,
                        height: 2,
                        bezierPoints: [bezierCorner(0, 0), bezierCorner(1, 0), bezierCorner(0, 1), bezierCorner(1, 1)],
                        colors: meshColors
                    )
                )
                Rectangle().fill(Gradient(colors: colors).colorSpace(.perceptual))
            }
        }
    }

    @Test func gradientTypesInModifiers() async throws {
        let linear = LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
        let radial = RadialGradient(stops: stops, center: .center, startRadius: 4, endRadius: 45)
        let angular = AngularGradient(gradient: Gradient(colors: colors), center: .center, startAngle: .zero, endAngle: .degrees(240))
        let elliptical = EllipticalGradient(colors: colors, center: .center, startRadiusFraction: 0.1, endRadiusFraction: 0.8)
        let stopSyntax = "[.init(color: .red, location: 0.2), .init(color: .blue, location: 0.6)]"
        let wide = CGSize(width: 320, height: 80)

        try await expectMatch("""
        <HStack spacing="8">
            <Circle style="stroke(LinearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom), lineWidth: 8).padding(6)" />
            <Circle style="stroke(RadialGradient(stops: \(stopSyntax), center: .center, startRadius: 4, endRadius: 45), lineWidth: 8).padding(6)" />
            <Circle style="stroke(AngularGradient(gradient: Gradient(colors: [.red, .blue]), center: .center, startAngle: .zero, endAngle: .degrees(240)), lineWidth: 8).padding(6)" />
            <Circle style="stroke(EllipticalGradient(colors: [.red, .blue], center: .center, startRadiusFraction: 0.1, endRadiusFraction: 0.8), lineWidth: 8).padding(6)" />
        </HStack>
        """, size: wide) {
            HStack(spacing: 8) {
                Circle().stroke(linear, lineWidth: 8).padding(6)
                Circle().stroke(radial, lineWidth: 8).padding(6)
                Circle().stroke(angular, lineWidth: 8).padding(6)
                Circle().stroke(elliptical, lineWidth: 8).padding(6)
            }
        }

        try await expectMatch("""
        <HStack spacing="8">
            <Text style="padding(10).background(LinearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom))">A</Text>
            <Text style="padding(10).background(RadialGradient(stops: \(stopSyntax), center: .center, startRadius: 4, endRadius: 45), in: .rect(cornerRadius: 10))">B</Text>
            <Text style="font(.title).bold().foregroundStyle(AngularGradient(gradient: Gradient(colors: [.red, .blue]), center: .center, startAngle: .zero, endAngle: .degrees(240)))">Fyre</Text>
            <Text style="padding(10).border(EllipticalGradient(colors: [.red, .blue], center: .center, startRadiusFraction: 0.1, endRadiusFraction: 0.8), width: 4)">C</Text>
        </HStack>
        """, size: wide) {
            HStack(spacing: 8) {
                Text("A").padding(10).background(linear)
                Text("B").padding(10).background(radial, in: .rect(cornerRadius: 10))
                Text("Fyre").font(.title).bold().foregroundStyle(angular)
                Text("C").padding(10).border(elliptical, width: 4)
            }
        }

        // Two of the same gradient view side by side, and gradient borders on stacks and shapes.
        try await expectMatch("""
        <HStack spacing="8">
            <Rectangle style="fill(LinearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom)).border(AngularGradient(colors: [.yellow, .green], center: .center, angle: .degrees(45)), width: 4)" />
            <Rectangle style="fill(LinearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom)).border(AngularGradient(colors: [.yellow, .green], center: .center, angle: .degrees(45)), width: 4)" />
        </HStack>
        """, size: wide) {
            let borderStyle = AngularGradient(colors: [.yellow, .green], center: .center, angle: .degrees(45))
            HStack(spacing: 8) {
                Rectangle().fill(linear).border(borderStyle, width: 4)
                Rectangle().fill(linear).border(borderStyle, width: 4)
            }
        }
    }

    @Test func gradientTypesWithShadowAndOpacity() async throws {
        let linear = LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
        let radial = RadialGradient(stops: stops, center: .center, startRadius: 4, endRadius: 40)
        let angular = AngularGradient(gradient: Gradient(colors: colors), center: .center, startAngle: .zero, endAngle: .degrees(240))
        let elliptical = EllipticalGradient(colors: colors)
        let stopSyntax = "[.init(color: .red, location: 0.2), .init(color: .blue, location: 0.6)]"
        let wide = CGSize(width: 320, height: 80)

        try await expectMatch("""
        <HStack spacing="8">
            <RoundedRectangle cornerRadius="10" style="fill(LinearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom).shadow(.drop(radius: 4)).opacity(0.6)).padding(8)" />
            <RoundedRectangle cornerRadius="10" style="fill(RadialGradient(stops: \(stopSyntax), center: .center, startRadius: 4, endRadius: 40).opacity(0.7).shadow(.inner(color: .black, radius: 4, x: 1, y: 2))).padding(8)" />
            <Circle style="stroke(AngularGradient(gradient: Gradient(colors: [.red, .blue]), center: .center, startAngle: .zero, endAngle: .degrees(240)).shadow(.drop(radius: 3)).opacity(0.8), lineWidth: 6).padding(8)" />
            <Text style="padding(10).background(EllipticalGradient(colors: [.red, .blue]).shadow(.drop(radius: 4)).opacity(0.7)).border(LinearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom).opacity(0.5), width: 3)">D</Text>
        </HStack>
        """, size: wide) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 10).fill(AnyShapeStyle(linear).shadow(.drop(radius: 4)).opacity(0.6)).padding(8)
                RoundedRectangle(cornerRadius: 10)
                    .fill(AnyShapeStyle(radial).opacity(0.7).shadow(.inner(color: .black, radius: 4, x: 1, y: 2)))
                    .padding(8)
                Circle().stroke(AnyShapeStyle(angular).shadow(.drop(radius: 3)).opacity(0.8), lineWidth: 6).padding(8)
                Text("D")
                    .padding(10)
                    .background(AnyShapeStyle(elliptical).shadow(.drop(radius: 4)).opacity(0.7))
                    .border(AnyShapeStyle(linear).opacity(0.5), width: 3)
            }
        }

        // Foreground gradient with shadow and opacity on Text, plus MeshGradient with opacity.
        // Use height 120 so tvOS .title text fits inside the test viewport without overflowing HStack height.
        let mesh = MeshGradient(width: 2, height: 2, points: [[0, 0], [1, 0], [0, 1], [1, 1]], colors: [.red, .green, .blue, .yellow])
        try await expectMatch("""
        <HStack spacing="12">
            <Text style="font(.title).bold().foregroundStyle(LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing).shadow(.drop(color: .black, radius: 2, x: 1, y: 1)).opacity(0.8))">Fyre</Text>
            <Rectangle style="fill(MeshGradient(width: 2, height: 2, points: [[0, 0], [1, 0], [0, 1], [1, 1]], colors: [.red, .green, .blue, .yellow]).shadow(.drop(radius: 3)).opacity(0.7)).padding(8)" />
        </HStack>
        """, size: CGSize(width: 320, height: 120)) {
            HStack(spacing: 12) {
                Text("Fyre")
                    .font(.title)
                    .bold()
                    .foregroundStyle(
                        AnyShapeStyle(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                            .shadow(.drop(color: .black, radius: 2, x: 1, y: 1))
                            .opacity(0.8)
                    )
                Rectangle().fill(AnyShapeStyle(mesh).shadow(.drop(radius: 3)).opacity(0.7)).padding(8)
            }
        }
    }

    @Test func gradientTypesInContainers() async throws {
        let linear = LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
        let elliptical = EllipticalGradient(colors: colors)
        try await expectMatch("""
        <VStack spacing="8" style="padding(8).background(EllipticalGradient(colors: [.red, .blue]).opacity(0.4)).border(LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing), width: 2)">
            <Group style="foregroundStyle(LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing))">
                <Text>Group</Text>
            </Group>
            <Section style="foregroundStyle(LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing))">
                <Text>Section</Text>
            </Section>
            <WebForm style="foregroundStyle(LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing))">
                <TextField text="Ada">Name</TextField>
            </WebForm>
        </VStack>
        """, size: CGSize(width: 260, height: 180)) {
            VStack(spacing: 8) {
                Group {
                    Text("Group")
                }
                .foregroundStyle(linear)
                Section {
                    Text("Section")
                }
                .foregroundStyle(linear)
                Group {
                    TextField("Name", text: .constant("Ada"))
                }
                .foregroundStyle(linear)
            }
            .padding(8)
            .background(AnyShapeStyle(elliptical).opacity(0.4))
            .border(linear, width: 2)
        }
    }

    @Test func modifiersAndBackground() async throws {
        try await expectMatch("""
        <Text style="padding(20).background(content: :sky)">
            Hello
            <LinearGradient template="sky" colors="red,blue" style="opacity(0.5).clipShape(.capsule)" />
        </Text>
        """) {
            Text("Hello").padding(20).background {
                LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing).opacity(0.5).clipShape(.capsule)
            }
        }
    }
}
