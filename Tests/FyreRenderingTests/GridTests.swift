import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

@MainActor
@Suite("Grids", .oneAtATime)
struct GridTests {
    @Test func grid() async throws {
        try await expectMatch("""
        <Grid>
            <GridRow alignment="top">
                <Text>Row 1</Text>
                <Rectangle />
            </GridRow>
            <Divider />
            <GridRow>
                <Text>Row 2</Text>
                <Rectangle />
                <Rectangle />
            </GridRow>
            <Divider />
            <GridRow alignment="bottom">
                <Text>Row 3</Text>
                <Rectangle />
                <Rectangle />
                <Rectangle />
            </GridRow>
        </Grid>
        """, size: CGSize(width: 640, height: 240)) {
            Grid {
                GridRow(alignment: .top) {
                    Text("Row 1")
                    Rectangle()
                }
                Divider()
                GridRow {
                    Text("Row 2")
                    Rectangle()
                    Rectangle()
                }
                Divider()
                GridRow(alignment: .bottom) {
                    Text("Row 3")
                    Rectangle()
                    Rectangle()
                    Rectangle()
                }
            }
        }
    }

    @Test func stylesForTheGrid() async throws {
        try await expectMatch("""
        <Grid>
            <GridRow>
                <Text style="gridColumnAlignment(.trailing)">A</Text>
                <Text>A wide cell</Text>
                <Text>Another wide cell</Text>
            </GridRow>
            <GridRow>
                <Text>Row 2</Text>
                <Color name="red" style="gridCellColumns(2).frame(height: 20)" />
            </GridRow>
            <Divider style="gridCellUnsizedAxes(.horizontal)" />
            <GridRow>
                <Rectangle style="frame(width: 50, height: 60)" />
                <Text style="gridCellAnchor(.bottomTrailing)">B</Text>
            </GridRow>
        </Grid>
        """) {
            Grid {
                GridRow {
                    Text("A").gridColumnAlignment(.trailing)
                    Text("A wide cell")
                    Text("Another wide cell")
                }
                GridRow {
                    Text("Row 2")
                    Color.red.gridCellColumns(2).frame(height: 20)
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    Rectangle().frame(width: 50, height: 60)
                    Text("B").gridCellAnchor(.bottomTrailing)
                }
            }
        }
    }

    /// The same four tracks for a page and for SwiftUI: a fixed one, two flexible ones and an adaptive one.
    private static let tracks = """
    [{"size":{"fixed":30},"alignment":"topLeading","spacing":3},\
    {"size":{"flexible":{"minimum":5,"maximum":100}},"alignment":"center","spacing":2},\
    {"size":"flexible","alignment":"bottomTrailing"},\
    {"size":{"adaptive":{"minimum":10}}}]
    """

    private static let gridItems = [
        GridItem(.fixed(30), spacing: 3, alignment: .topLeading),
        GridItem(.flexible(minimum: 5, maximum: 100), spacing: 2, alignment: .center),
        GridItem(.flexible(), alignment: .bottomTrailing),
        GridItem(.adaptive(minimum: 10)),
    ]

    /// The first cells fill their tracks. The small ones next to a larger one show how the tracks are aligned.
    private static let cells = String(repeating: "<Rectangle />", count: 8)
        + String(repeating: #"<Rectangle style="frame(width: 4, height: 4)" />"#, count: 7)
        + #"<Rectangle style="frame(width: 14, height: 14)" />"#

    @ViewBuilder private static var expectedCells: some View {
        ForEach(0..<8) { _ in Rectangle() }
        ForEach(0..<7) { _ in Rectangle().frame(width: 4, height: 4) }
        Rectangle().frame(width: 14, height: 14)
    }

    @Test func lazyVGrid() async throws {
        try await expectMatch("""
        <LazyVGrid columns='\(Self.tracks)'>
            \(Self.cells)
        </LazyVGrid>
        """) {
            LazyVGrid(columns: Self.gridItems) {
                Self.expectedCells
            }
        }
    }

    @Test func columnsWithoutSpace() async throws {
        try await expectMatch("""
        <LazyVGrid columns='[{"size":{"fixed":20},"spacing":0},{"size":{"fixed":20},"spacing":1},{"size":"flexible"}]'>
            <Rectangle /><Rectangle /><Rectangle />
        </LazyVGrid>
        """) {
            LazyVGrid(columns: [
                GridItem(.fixed(20), spacing: 0), GridItem(.fixed(20), spacing: 1), GridItem(.flexible()),
            ]) {
                Rectangle()
                Rectangle()
                Rectangle()
            }
        }
    }

    @Test func noColumns() async throws {
        try await expectMatch("<VStack><LazyVGrid columns='[]'><Text>A</Text></LazyVGrid><Text>B</Text></VStack>") {
            VStack {
                LazyVGrid(columns: []) { Text("A") }
                Text("B")
            }
        }
    }

    @Test func narrowColumns() async throws {
        try await expectMatch("""
        <LazyVGrid columns='[{"size":{"flexible":{"minimum":0,"maximum":1}}},{"size":{"fixed":1}},{"size":{"flexible":{"minimum":0}}}]'>
            <Rectangle /><Rectangle /><Rectangle />
        </LazyVGrid>
        """) {
            LazyVGrid(columns: [
                GridItem(.flexible(minimum: 0, maximum: 1)), GridItem(.fixed(1)), GridItem(.flexible(minimum: 0)),
            ]) {
                Rectangle()
                Rectangle()
                Rectangle()
            }
        }
    }

    @Test func lazyHGrid() async throws {
        try await expectMatch("""
        <LazyHGrid rows='\(Self.tracks)'>
            \(Self.cells)
        </LazyHGrid>
        """) {
            LazyHGrid(rows: Self.gridItems) {
                Self.expectedCells
            }
        }
    }
}
