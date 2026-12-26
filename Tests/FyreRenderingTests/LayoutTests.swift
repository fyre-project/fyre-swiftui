import SwiftUI
import Testing
import enum FyreSwiftUI.FyreDiagnostics
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

@MainActor
@Suite("Layout", .oneAtATime)
struct LayoutTests {
    @Test func vStack() async throws {
        try await expectMatch("""
        <VStack>
            <Text>A</Text>
            <Text>B</Text>
            <Text>C</Text>
        </VStack>
        """) {
            VStack {
                Text("A")
                Text("B")
                Text("C")
            }
        }
    }

    @Test func hStack() async throws {
        try await expectMatch("""
        <HStack>
            <Text>A</Text>
            <Text>B</Text>
            <Text>C</Text>
        </HStack>
        """) {
            HStack {
                Text("A")
                Text("B")
                Text("C")
            }
        }
    }

    @Test func zStack() async throws {
        try await expectMatch("""
        <ZStack>
            <Text>A</Text>
            <Text>B</Text>
            <Text>C</Text>
        </ZStack>
        """) {
            ZStack {
                Text("A")
                Text("B")
                Text("C")
            }
        }
    }

    /// Six stacks inside each other, and each one starts between two pixels.
    @Test("An element deep inside a page is where SwiftUI puts it", arguments: ["", "offset(x: 0.3, y: 0.3)"])
    func nestedPositions(style: String) async throws {
        let offset = style.isEmpty ? 0 : 0.3
        let levels = (2...6).map { level in
            "<VStack alignment='leading' spacing='3.3' style='padding(1.3); \(style)'><Text>\(level)</Text>"
        }.joined()
        try await expectMatch("""
        <VStack alignment="leading" spacing="3.3" style="font(.caption)">
            <Text>1</Text>\(levels)<Text>Deep inside</Text>\(String(repeating: "</VStack>", count: 5))
        </VStack>
        """) {
            func level(_ number: Int) -> AnyView {
                guard number < 7 else { return AnyView(Text("Deep inside")) }
                let stack = VStack(alignment: .leading, spacing: 3.3) {
                    Text("\(number)")
                    level(number + 1)
                }
                return number == 1 ? AnyView(stack.font(.caption)) : AnyView(stack.padding(1.3).offset(x: offset, y: offset))
            }
            return level(1)
        }
    }

    /// Far down in a page, a view gets its effects in another way.
    @Test("A scaled and a rotated text", arguments: [(1.5, 0.0), (1, 30), (1.5, 30)], [0, 20])
    func scaledAndRotated(effect: (scale: CGFloat, degrees: Double), outerStacks: Int) async throws {
        let (scale, degrees) = effect
        let style = "scaleEffect(\(scale), anchor: .leading).rotationEffect(.degrees(\(degrees)), anchor: .topTrailing)"
        try await expectMatch("""
        \(String(repeating: "<VStack>", count: outerStacks))<VStack>
            <Text>Above</Text>
            <Text style="\(style)">Turned</Text>
            <VStack style="background(.yellow).\(style).padding(30).border(.red)"><Text>In a box</Text></VStack>
        </VStack>\(String(repeating: "</VStack>", count: outerStacks))
        """) {
            VStack {
                Text("Above")
                Text("Turned").scaleEffect(scale, anchor: .leading).rotationEffect(.degrees(degrees), anchor: .topTrailing)
                VStack { Text("In a box") }
                    .background(.yellow)
                    .scaleEffect(scale, anchor: .leading)
                    .rotationEffect(.degrees(degrees), anchor: .topTrailing)
                    .padding(30)
                    .border(.red)
            }
        }
    }

    @Test func alignmentAndSpacing() async throws {
        try await expectMatch("""
        <VStack alignment="trailing" spacing="20">
            <Text>A long first line</Text>
            <HStack alignment="top" spacing="3">
                <Text>A</Text>
                <Rectangle style="frame(width: 10, height: 60)" />
            </HStack>
        </VStack>
        """) {
            VStack(alignment: .trailing, spacing: 20) {
                Text("A long first line")
                HStack(alignment: .top, spacing: 3) {
                    Text("A")
                    Rectangle().frame(width: 10, height: 60)
                }
            }
        }
    }

    @Test func spacer() async throws {
        try await expectMatch("""
        <HStack>
            <Text>A</Text>
            <Spacer />
            <Text>B</Text>
        </HStack>
        """) {
            HStack {
                Text("A")
                Spacer()
                Text("B")
            }
        }
        try await expectMatch("""
        <VStack>
            <Text>A</Text>
            <Spacer />
            <Text>B</Text>
        </VStack>
        """) {
            VStack {
                Text("A")
                Spacer()
                Text("B")
            }
        }
    }

    /// A spacer gets what the others leave, but never less than its smallest length.
    @Test func spacerNextToAViewThatGrows() async throws {
        try await expectMatch("""
        <VStack>
            <HStack>
                <Rectangle />
                <Spacer minLength="40" />
                <Text>B</Text>
            </HStack>
            <Spacer minLength="60" />
            <Rectangle />
        </VStack>
        """) {
            VStack {
                HStack {
                    Rectangle()
                    Spacer(minLength: 40)
                    Text("B")
                }
                Spacer(minLength: 60)
                Rectangle()
            }
        }
    }

    @Test func spacerInsideAGroupAndWithAStyle() async throws {
        try await expectMatch("""
        <HStack>
            <Group>
                <Text>A</Text>
                <Spacer style="frame(height: 30).background(.red)" />
            </Group>
            <VStack>
                <Text>B</Text>
                <Spacer style="frame(maxWidth: 20).background(.blue)" />
            </VStack>
        </HStack>
        """) {
            HStack {
                Group {
                    Text("A")
                    Spacer().frame(height: 30).background(.red)
                }
                VStack {
                    Text("B")
                    Spacer().frame(maxWidth: 20).background(.blue)
                }
            }
        }
    }

    @Test func divider() async throws {
        try await expectMatch("""
        <VStack>
            <Text>A</Text>
            <Divider />
            <Text>B</Text>
        </VStack>
        """) {
            VStack {
                Text("A")
                Divider()
                Text("B")
            }
        }
    }

    @Test(arguments: [
        "zIndex(5)", "zIndex(5).padding(8)", "padding(8).zIndex(5)", "zIndex(5).padding(8).zIndex(1)",
        "zIndex(1).padding(8).zIndex(5)",
    ])
    func zIndex(style: String) async throws {
        try await expectMatch("""
        <ZStack>
            <Text style="background(.red).\(style)">In front or not</Text>
            <Color name="blue" style="zIndex(3).frame(width: 40)" />
        </ZStack>
        """, size: CGSize(width: 160, height: 100)) {
            let text = Text("In front or not").background(.red)
            ZStack {
                switch style {
                case "zIndex(5)": text.zIndex(5)
                case "zIndex(5).padding(8)": text.zIndex(5).padding(8)
                case "padding(8).zIndex(5)": text.padding(8).zIndex(5)
                case "zIndex(5).padding(8).zIndex(1)": text.zIndex(5).padding(8).zIndex(1)
                default: text.zIndex(1).padding(8).zIndex(5)
                }
                Color.blue.zIndex(3).frame(width: 40)
            }
        }
    }

    @Test func zIndexOfAGroup() async throws {
        try await expectMatch("""
        <ZStack>
            <Group style="zIndex(5)">
                <Text style="background(.red)">In front of blue</Text>
                <Color name="green" style="zIndex(1).frame(width: 60, height: 60)" />
                <HStack><Color name="orange" style="frame(width: 100, height: 8)" /></HStack>
                <Image systemName="star.fill" />
            </Group>
            <Color name="blue" style="zIndex(3).frame(width: 40)" />
        </ZStack>
        """, size: CGSize(width: 160, height: 100)) {
            ZStack {
                Group {
                    Text("In front of blue").background(.red)
                    Color.green.zIndex(1).frame(width: 60, height: 60)
                    HStack { Color.orange.frame(width: 100, height: 8) }
                    Image(systemName: "star.fill")
                }
                .zIndex(5)
                Color.blue.zIndex(3).frame(width: 40)
            }
        }
    }

    @Test func layoutPriority() async throws {
        try await expectMatch("""
        <HStack>
            <Text style="lineLimit(1)">This text has to make room</Text>
            <Text style="lineLimit(1).padding(2).layoutPriority(1)">for this one, which is important</Text>
        </HStack>
        """, size: CGSize(width: 180, height: 100)) {
            HStack {
                Text("This text has to make room").lineLimit(1)
                Text("for this one, which is important").lineLimit(1).padding(2).layoutPriority(1)
            }
        }
    }

    @Test func elementsThatShowNothing() async throws {
        // The page would show a warning about the unknown elements.
        FyreDiagnostics.minimumSeverity = .error
        try await expectMatch("""
        <VStack>
            <Text>0</Text>
            <Unknown />
            <Table />
            <Unknown style="padding(10)" />
            <Text>1</Text>
            <Unknown><Text>2</Text><Text>3</Text></Unknown>
            <HStack><Text>4</Text><Unknown /><Unknown><Divider /></Unknown><Text>5</Text></HStack>
        </VStack>
        """) {
            VStack {
                Text("0")
                Text("1")
                Text("2")
                Text("3")
                HStack {
                    Text("4")
                    Divider()
                    Text("5")
                }
            }
        }
    }

    @Test(arguments: [150, 800])
    func viewThatFits(width: CGFloat) async throws {
        try await expectMatch("""
        <ViewThatFits axes="horizontal">
            <Text>Long post content, takes up most of the space</Text>
            <Text>Shorter version</Text>
        </ViewThatFits>
        """, size: CGSize(width: width, height: 100)) {
            ViewThatFits(in: .horizontal) {
                Text("Long post content, takes up most of the space")
                Text("Shorter version")
            }
        }
    }

    @Test func scrollView() async throws {
        try await expectMatch("""
        <ScrollView>
            <VStack>
                <Text>A</Text>
                <Rectangle style="fill(.red).frame(width: 50, height: 500)" />
            </VStack>
        </ScrollView>
        """) {
            ScrollView {
                VStack {
                    Text("A")
                    Rectangle().fill(.red).frame(width: 50, height: 500)
                }
            }
        }
    }

    /// `EmptyView` is not a view of its containers: no space, no gap, no cell. What is inside it is not shown.
    @Test func emptyView() async throws {
        try await expectMatch("""
        <VStack spacing="20">
            <Text>Above</Text>
            <EmptyView />
            <EmptyView style="padding(40).background(.red)"><Text>Never</Text></EmptyView>
            <HStack spacing="20"><EmptyView /><Text>Left</Text><EmptyView /></HStack>
            <Grid>
                <GridRow><EmptyView /><Text>1</Text></GridRow>
                <GridRow><Text>2</Text><Text>3</Text></GridRow>
            </Grid>
            <LazyVStack spacing="20"><Text>4</Text><EmptyView /><Text>5</Text></LazyVStack>
        </VStack>
        """) {
            VStack(spacing: 20) {
                Text("Above")
                EmptyView()
                EmptyView().padding(40).background(.red)
                HStack(spacing: 20) { EmptyView(); Text("Left"); EmptyView() }
                Grid {
                    GridRow { EmptyView(); Text("1") }
                    GridRow { Text("2"); Text("3") }
                }
                LazyVStack(spacing: 20) { Text("4"); EmptyView(); Text("5") }
            }
        }
    }
}
