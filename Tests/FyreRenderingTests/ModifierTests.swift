import FyreSwiftUI
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Modifiers around a text field. Such an element always has room for the common modifiers, so that the field keeps
/// the keyboard when one of them comes or goes.
///
/// One of them is a scale, and SwiftUI moves a view with one to a whole pixel. So the elements here are a whole number of
/// pixels high. With SwiftUI's own spacing, they would not be on an Apple TV.
@MainActor
@Suite("Modifiers around a text field", .oneAtATime)
struct ModifierTests {
    @Test func noModifiers() async throws {
        try await expectMatch(page(style: "")) {
            Card()
        }
    }

    @Test func padding() async throws {
        try await expectMatch(page(style: "padding().border(.red)")) {
            Card().padding().border(.red)
        }
        try await expectMatch(page(style: "padding(.leading, 30).padding(10).padding(.top).border(.red)")) {
            Card().padding(.leading, 30).padding(10).padding(.top).border(.red)
        }
    }

    @Test func frames() async throws {
        try await expectMatch(page(style: "frame(width: 200, height: 120, alignment: .bottomTrailing).border(.red)")) {
            Card().frame(width: 200, height: 120, alignment: .bottomTrailing).border(.red)
        }
        try await expectMatch(page(style: "frame(width: 90).frame(maxWidth: .infinity, alignment: .leading).border(.red)")) {
            Card().frame(width: 90).frame(maxWidth: .infinity, alignment: .leading).border(.red)
        }
    }

    @Test func textStyles() async throws {
        try await expectMatch(page(style: "foregroundStyle(.red).font(.title).lineLimit(1)")) {
            Card().foregroundStyle(.red).font(.title).lineLimit(1)
        }
        try await expectMatch(page(style: "font(.title).padding(4).font(.caption)")) {
            Card().font(.title).padding(4).font(.caption)
        }
        try await expectMatch(page(style: "foregroundStyle(.secondary).foregroundStyle(.red)")) {
            Card().foregroundStyle(.secondary).foregroundStyle(.red)
        }
        try await expectMatch(page(style: "tint(.green)", child: "<ProgressView value='0.5' />")) {
            Card { ProgressView(value: 0.5) }.tint(.green)
        }
    }

    @Test func backgrounds() async throws {
        try await expectMatch(page(style: "padding(20).background(.regularMaterial).padding(20).background(.blue)")) {
            Card().padding(20).background(.regularMaterial).padding(20).background(.blue)
        }
        try await expectMatch(page(style: "padding(20).background(.yellow, in: .capsule).background(.orange)")) {
            Card().padding(20).background(.yellow, in: .capsule).background(.orange)
        }
        // The environment outside of a background also holds for the background.
        try await expectMatch(page(style: "padding(20).background(.tint).tint(.green)")) {
            Card().padding(20).background(.tint).tint(.green)
        }
    }

    @Test func effects() async throws {
        try await expectMatch(page(style: "background(.yellow).cornerRadius(20).overlay(.red.opacity(0.3), in: .circle).border(.blue, width: 3)")) {
            Card().background(.yellow).cornerRadius(20).overlay(.red.opacity(0.3), in: .circle).border(.blue, width: 3)
        }
        try await expectMatch(page(style: "background(.yellow).shadow(color: .black, radius: 6, x: 10, y: 10).padding(20).background(.green)")) {
            Card().background(.yellow).shadow(color: .black, radius: 6, x: 10, y: 10).padding(20).background(.green)
        }
        try await expectMatch(page(style: "background(.yellow).opacity(0.5).border(.blue)")) {
            Card().background(.yellow).opacity(0.5).border(.blue)
        }
    }

    /// The larger offset moves the square out of its stack. On a Mac, no window of a test draws a blur, so this one uses an
    /// `ImageRenderer`.
    @Test("A blur inside and outside of an offset", arguments: [4.0, 40], [10.0, 130])
    func blurAndOffset(radius: Double, distance: Double) throws {
        let square = Rectangle().fill(.red).frame(width: 40, height: 40)
        func drawing(of view: some View) throws -> Drawing {
            let stack = HStack { view }.frame(width: 60, height: 60).border(.green)
            let renderer = ImageRenderer(content: stack.frame(width: 320, height: 100))
            return try #require(renderer.cgImage.flatMap { Drawing($0, scale: 1) })
        }
        let parser = ModifierParser(registry: .standard())
        func styled(_ style: String) -> some View { square.modifier(parser.parse(style).allAsViewModifiers) }

        for isOpaque in [false, true] {
            let blur = "blur(radius: \(radius), opaque: \(isOpaque))", offset = "offset(x: \(distance), y: 5)"
            let inside = try drawing(of: square.blur(radius: radius, opaque: isOpaque).offset(x: distance, y: 5))
            let outside = try drawing(of: square.offset(x: distance, y: 5).blur(radius: radius, opaque: isOpaque))
            #expect(inside.looksLike(outside) == !isOpaque)
            #expect(try drawing(of: styled("\(blur).\(offset)")).looksLike(inside))
            #expect(try drawing(of: styled("\(offset).\(blur)")).looksLike(outside))
            // A small opaque blur of a single color changes nothing.
            let sharp = try drawing(of: styled(offset))
            #expect(isOpaque || !sharp.looksLike(inside))
        }
    }

    @Test func manyModifiers() async throws {
        try await expectMatch(page(style: """
        background(.red).padding(6).background(.orange).padding(6).background(.yellow).padding(6).background(.green)
        """)) {
            Card()
                .background(.red).padding(6).background(.orange).padding(6).background(.yellow).padding(6).background(.green)
        }
        try await expectMatch(page(style: "border(.red).padding(6).fixedSize().padding(6).border(.green)")) {
            Card().border(.red).padding(6).fixedSize().padding(6).border(.green)
        }
    }

    #if os(macOS)
    @Test func touchBarAndPointer() async throws {
        let style = "touchBar(:bar).pointerStyle(.link)"
        try await expectMatch(page(style: style, child: "<Button template='bar'>Done</Button>")) {
            Card().touchBar { Button("Done") {} }.pointerStyle(.link)
        }
    }
    #endif

    private func page(style: String, child: String = "") -> String {
        """
        <VStack spacing="8" style='\(style)'>
            <Text>Name</Text>
            <TextField value="Ada Lovelace">Name</TextField>
            \(child)
        </VStack>
        """
    }
}

private struct Card<Child: View>: View {
    @ViewBuilder let child: Child

    var body: some View {
        VStack(spacing: 8) {
            Text("Name")
            TextField("Name", text: .constant("Ada Lovelace"))
            child
        }
    }
}

extension Card where Child == EmptyView {
    init() {
        self.init { EmptyView() }
    }
}
