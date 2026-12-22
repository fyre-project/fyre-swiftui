import SwiftUI
import Testing
import enum FyreSwiftUI.FyreDiagnostics
#if canImport(FyreTestSupport)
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
            </Group>
            <Color name="blue" style="zIndex(3).frame(width: 40)" />
        </ZStack>
        """, size: CGSize(width: 160, height: 100)) {
            ZStack {
                Group {
                    Text("In front of blue").background(.red)
                    Color.green.zIndex(1).frame(width: 60, height: 60)
                    HStack { Color.orange.frame(width: 100, height: 8) }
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
}
