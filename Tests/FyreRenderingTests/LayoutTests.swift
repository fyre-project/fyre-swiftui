import SwiftUI
import Testing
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
        try await withKnownIssue("<Spacer> does not grow in an <HStack> (#SPACER)") {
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
