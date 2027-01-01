import Foundation
import SwiftUI
import Testing
@testable import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Elements and styles that no other test draws on an Apple Watch. It has no `HostedWindow`, so an `ImageRenderer` draws them.
@MainActor
@Suite("Pictures without a window", .oneAtATime)
struct WindowlessDrawingTests {
    enum Part: String, CaseIterable {
        case shapes, lines, gradients, grid, lazyStacks, fitting, texts, symbols, effects, buttons
    }

    @Test("Without a window, a page looks as in SwiftUI", arguments: Part.allCases)
    func looksTheSame(part: Part) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: Self.page(part))
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        #expect(session.debugDiagnostics.map(\.message) == [])
        let root = try #require(session.store.root)

        for scheme in [ColorScheme.light, .dark] {
            func framed(_ view: some View) -> some View {
                view.frame(width: 180, height: 180).background(scheme == .dark ? .black : .white).environment(\.colorScheme, scheme)
            }
            let expected = try #require(await renderedDrawing(of: framed(Self.view(part)), scale: 2))
            let page = NodeView(node: root).fyreSessionEnvironment(session)
            let actual = try #require(drawingAtOnce(of: framed(page), scale: 2))
            expectMatch(actual, expected, "\(scheme)")
        }
        #expect(session.debugDiagnostics.map(\.message) == [])
        await engine.shutdown()
    }

    private static func page(_ part: Part) -> String {
        switch part {
        case .shapes: """
            <VStack>
                <Rectangle style="fill(.orange)" />
                <Capsule style="fill(.mint)" />
                <Ellipse style="fill(.purple)" />
                <UnevenRoundedRectangle topLeadingRadius="14" bottomTrailingRadius="14" style="fill(.indigo)" />
                <HStack style="containerShape(.rect(cornerRadius: 12))"><ContainerRelativeShape style="fill(.teal)" /></HStack>
                <ButtonBorderShape style="buttonBorderShape(.capsule).fill(.cyan)" />
                <Path string="18 0 m 36 13 l 29 35 l 7 35 l 0 13 l h" style="fill(.red)" />
            </VStack>
            """
        case .lines: """
            <VStack>
                <Circle style="trim(from: 0, to: 0.7).stroke(.blue, lineWidth: 8).padding(6)" />
                <Ellipse style="stroke(.purple, lineWidth: 3).padding(3)" />
                <Capsule style="strokeBorder(.green, lineWidth: 6)" />
            </VStack>
            """
        case .gradients: """
            <VStack>
                <LinearGradient colors="red,blue" startPoint="topLeading" endPoint="bottomTrailing" />
                <RadialGradient colors="yellow,red" startRadius="0" endRadius="40" />
                <AngularGradient colors="red,yellow,green,blue,red" />
                <EllipticalGradient colors="white,purple" />
            </VStack>
            """
        case .grid: """
            <Grid horizontalSpacing="4" verticalSpacing="6">
                <GridRow><Text>One</Text><Rectangle style="fill(.red)" /></GridRow>
                <GridRow><Rectangle style="fill(.blue).gridCellColumns(2)" /></GridRow>
                <GridRow><Rectangle style="fill(.green)" /><Text>Four</Text></GridRow>
            </Grid>
            """
        case .lazyStacks: """
            <VStack>
                <LazyHStack spacing="5"><Text>One</Text><Text>Two</Text><Circle style="fill(.red).frame(width: 30)" /></LazyHStack>
                <LazyVGrid columns='[{"size": "flexible"}, {"size": {"fixed": 60}}]' spacing="3">
                    <Text>A</Text><Text>B</Text><Text>C</Text><Rectangle style="fill(.blue).frame(height: 20)" />
                </LazyVGrid>
            </VStack>
            """
        case .fitting: """
            <VStack>
                <ViewThatFits axes="horizontal"><Rectangle style="fill(.red).frame(width: 300)" /><Rectangle style="fill(.green).frame(width: 90)" /></ViewThatFits>
                <Text style="minimumScaleFactor(0.4).lineLimit(1)">A long text that has to become smaller</Text>
                <Text style="fixedSize().frame(width: 60)">A text wider than its place</Text>
            </VStack>
            """
        case .texts: """
            <VStack>
                <Text style="italic()">Italic</Text>
                <Text style="underline(color: .red)">Underlined</Text>
                <Text style="strikethrough()">Struck</Text>
                <Text style="fontDesign(.serif)">Serif</Text>
            </VStack>
            """
        case .symbols: """
            <VStack style="font(.title)">
                <Image systemName="cloud.sun.rain.fill" style="symbolRenderingMode(.hierarchical).foregroundStyle(.indigo)" />
                <Image systemName="cloud.sun.rain.fill" style="symbolRenderingMode(.palette).foregroundStyle(.blue, .orange, .cyan)" />
                <Image systemName="cloud.sun.rain.fill" style="symbolRenderingMode(.multicolor)" />
                <Image systemName="star.fill" style="resizable().scaledToFill().frame(width: 90, height: 40).clipped()" />
            </VStack>
            """
        case .effects: """
            <VStack spacing="20">
                <Rectangle style="fill(.red).frame(width: 50, height: 50).blur(radius: 6)" />
                <Rectangle style="fill(.blue).frame(width: 70, height: 30).rotationEffect(.degrees(30))" />
            </VStack>
            """
        case .buttons: """
            <VStack>
                <Button style="buttonStyle(.borderedProminent).controlSize(.mini)">Small</Button>
                <Button style="buttonStyle(.bordered).disabled(true)">Off</Button>
            </VStack>
            """
        }
    }

    @ViewBuilder
    private static func view(_ part: Part) -> some View {
        switch part {
        case .shapes:
            SwiftUI.VStack {
                SwiftUI.Rectangle().fill(.orange)
                SwiftUI.Capsule().fill(.mint)
                SwiftUI.Ellipse().fill(.purple)
                SwiftUI.UnevenRoundedRectangle(topLeadingRadius: 14, bottomTrailingRadius: 14).fill(.indigo)
                SwiftUI.HStack { SwiftUI.ContainerRelativeShape().fill(.teal) }.containerShape(.rect(cornerRadius: 12))
                SwiftUI.ButtonBorderShape.capsule.fill(.cyan)
                SwiftUI.Path("18 0 m 36 13 l 29 35 l 7 35 l 0 13 l h")?.fill(.red)
            }
        case .lines:
            SwiftUI.VStack {
                SwiftUI.Circle().trim(from: 0, to: 0.7).stroke(.blue, lineWidth: 8).padding(6)
                SwiftUI.Ellipse().stroke(.purple, lineWidth: 3).padding(3)
                SwiftUI.Capsule().strokeBorder(.green, lineWidth: 6)
            }
        case .gradients:
            SwiftUI.VStack {
                SwiftUI.LinearGradient(colors: [.red, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
                SwiftUI.RadialGradient(colors: [.yellow, .red], center: .center, startRadius: 0, endRadius: 40)
                SwiftUI.AngularGradient(colors: [.red, .yellow, .green, .blue, .red], center: .center)
                SwiftUI.EllipticalGradient(colors: [.white, .purple])
            }
        case .grid:
            SwiftUI.Grid(horizontalSpacing: 4, verticalSpacing: 6) {
                SwiftUI.GridRow {
                    SwiftUI.Text("One")
                    SwiftUI.Rectangle().fill(.red)
                }
                SwiftUI.GridRow { SwiftUI.Rectangle().fill(.blue).gridCellColumns(2) }
                SwiftUI.GridRow {
                    SwiftUI.Rectangle().fill(.green)
                    SwiftUI.Text("Four")
                }
            }
        case .lazyStacks:
            SwiftUI.VStack {
                SwiftUI.LazyHStack(spacing: 5) {
                    SwiftUI.Text("One")
                    SwiftUI.Text("Two")
                    SwiftUI.Circle().fill(.red).frame(width: 30)
                }
                SwiftUI.LazyVGrid(columns: [GridItem(.flexible()), GridItem(.fixed(60))], spacing: 3) {
                    SwiftUI.Text("A")
                    SwiftUI.Text("B")
                    SwiftUI.Text("C")
                    SwiftUI.Rectangle().fill(.blue).frame(height: 20)
                }
            }
        case .fitting:
            SwiftUI.VStack {
                SwiftUI.ViewThatFits(in: .horizontal) {
                    SwiftUI.Rectangle().fill(.red).frame(width: 300)
                    SwiftUI.Rectangle().fill(.green).frame(width: 90)
                }
                SwiftUI.Text("A long text that has to become smaller").minimumScaleFactor(0.4).lineLimit(1)
                SwiftUI.Text("A text wider than its place").fixedSize().frame(width: 60)
            }
        case .texts:
            SwiftUI.VStack {
                SwiftUI.Text("Italic").italic()
                SwiftUI.Text("Underlined").underline(color: .red)
                SwiftUI.Text("Struck").strikethrough()
                SwiftUI.Text("Serif").fontDesign(.serif)
            }
        case .symbols:
            let weather = SwiftUI.Image(systemName: "cloud.sun.rain.fill")
            SwiftUI.VStack {
                weather.symbolRenderingMode(.hierarchical).foregroundStyle(.indigo)
                weather.symbolRenderingMode(.palette).foregroundStyle(.blue, .orange, .cyan)
                weather.symbolRenderingMode(.multicolor)
                SwiftUI.Image(systemName: "star.fill").resizable().scaledToFill().frame(width: 90, height: 40).clipped()
            }
            .font(.title)
        case .effects:
            SwiftUI.VStack(spacing: 20) {
                SwiftUI.Rectangle().fill(.red).frame(width: 50, height: 50).blur(radius: 6)
                SwiftUI.Rectangle().fill(.blue).frame(width: 70, height: 30).rotationEffect(.degrees(30))
            }
        case .buttons:
            SwiftUI.VStack {
                SwiftUI.Button("Small") {}.buttonStyle(.borderedProminent).controlSize(.mini)
                SwiftUI.Button("Off") {}.buttonStyle(.bordered).disabled(true)
            }
        }
    }
}
