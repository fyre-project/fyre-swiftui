#if !os(watchOS)
import FyreBridge
import FyreSwiftUI
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// The later forms of modifiers for layout, next to the same in SwiftUI.
@MainActor
@Suite("Forms of layout modifiers", .oneAtATime)
struct LayoutFormTests {
    @Test("A scroll view starts at the end that the page names, and centres what does not fill it")
    func scrollAnchorRoles() async throws {
        let rows = (0..<30).map { "<Text>Row \($0)</Text>" }.joined()
        try await expectMatch(
            #"<ScrollView style="defaultScrollAnchor(.bottom, for: .initialOffset)"><VStack>\#(rows)</VStack></ScrollView>"#
        ) {
            inStackOfClient(
                ScrollView { VStack { ForEach(0..<30, id: \.self) { Text(verbatim: "Row \($0)") } } }
                    .defaultScrollAnchor(.bottom, for: .initialOffset)
            )
        }
        try await expectMatch(#"<ScrollView style="defaultScrollAnchor(.center, for: .alignment)"><Text>A</Text></ScrollView>"#) {
            ScrollView { Text("A") }.defaultScrollAnchor(.center, for: .alignment)
        }
    }

    /// The client keeps a navigation stack around every page. Except on a Mac, SwiftUI first lays a view in a stack out with
    /// room for the bar, also if the bar is hidden. A scroll view that has started at its end does not move after that.
    @ViewBuilder
    private func inStackOfClient(_ view: some View) -> some View {
        #if os(macOS)
        view
        #else
        SwiftUI.NavigationStack { view.toolbarVisibility(.hidden, for: .navigationBar) }
        #endif
    }

    @Test("`ignoresSafeArea(alignment:)` places what reaches into the safe area as SwiftUI does")
    func ignoresSafeAreaAlignment() async throws {
        guard #available(iOS 27, macOS 27, tvOS 27, visionOS 27, *) else { return }
        let style = "frame(width: 40, height: 40).background(.red).ignoresSafeArea(alignment: .top).safeAreaPadding(.top, 80)"
        try await expectMatch("<Text style='\(style)'>A</Text>") {
            Text("A").frame(width: 40, height: 40).background(.red).ignoresSafeArea(alignment: .top).safeAreaPadding(.top, 80)
        }
    }

    @Test("`scenePadding` takes the padding of SwiftUI")
    func scenePadding() async throws {
        try await expectMatch(
            #"<Text style="frame(maxWidth: .infinity).background(.blue).scenePadding(.minimum, edges: .horizontal)">A</Text>"#
        ) {
            Text("A").frame(maxWidth: .infinity).background(.blue).scenePadding(.minimum, edges: .horizontal)
        }
    }

    #if !os(visionOS)
    @Test("`listRowInsets` on some edges of a row")
    func rowInsets() async throws {
        guard #available(iOS 26, macOS 26, tvOS 26, *) else { return }
        try await expectMatch(#"<List><Text style="listRowInsets(.leading, 40)">A</Text><Text>B</Text></List>"#) {
            List {
                Text("A").listRowInsets(.leading, 40)
                Text("B")
            }
        }
    }

    @Test("Of the insets of a row, the innermost counts for each edge")
    func rowInsetsTogether() async throws {
        guard #available(iOS 26, macOS 26, tvOS 26, *) else { return }
        let insets = EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        let whole = "listRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))"
        let edge = "listRowInsets(.leading, 40)"
        try await expectMatch("""
            <List>
              <Text style="\(edge).\(whole)">A</Text>
              <Text style="\(whole).\(edge)">B</Text>
              <Group style="\(edge)">
                <Text style="\(whole)">C</Text>
                <Text style="listRowInsets(.leading, nil)">D</Text>
              </Group>
              <Group style="\(whole)"><Text style="\(edge)">E</Text></Group>
            </List>
            """, size: CGSize(width: 320, height: 320)) {
            List {
                Text("A").listRowInsets(.leading, 40).listRowInsets(insets)
                Text("B").listRowInsets(insets).listRowInsets(.leading, 40)
                Group {
                    Text("C").listRowInsets(insets)
                    Text("D").listRowInsets(.leading, nil)
                }
                .listRowInsets(.leading, 40)
                Group { Text("E").listRowInsets(.leading, 40) }.listRowInsets(insets)
            }
        }
    }
    #endif

    #if canImport(SwiftUI, _version: 8.1)
    @Test("`contentMargins(for:)` gives a scroll view the margins of its container")
    func containerMargins() async throws {
        guard #available(iOS 27.1, macOS 27.1, tvOS 27.1, visionOS 27.1, *) else { return }
        try await expectMatch(
            #"<ScrollView style="contentMargins(for: .container, edges: .horizontal)"><Color name="blue" style="frame(height: 40)" /></ScrollView>"#
        ) {
            ScrollView { Color.blue.frame(height: 40) }.contentMargins(for: .container, edges: .horizontal)
        }
    }
    #endif

    #if os(visionOS)
    @Test("A size and a scale in depth")
    func depth() async throws {
        for style in [
            "frame(depth: 20)", "frame(depth: nil, alignment: .back)", "frame(minDepth: 10, maxDepth: .infinity, alignment: .front)",
            "scaleEffect(z: 0.5, anchor: .back)",
        ] {
            #expect(problems(in: style) == [], "\(style)")
        }
        try await expectMatch(#"<Text style="scaleEffect(x: 2, y: 1.5, z: 2, anchor: .leading)">A</Text>"#) {
            Text("A").scaleEffect(x: 2, y: 1.5, z: 2, anchor: .leading)
        }
    }
    #endif
}
#endif
