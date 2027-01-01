import FyreCraneMock
import FyreSwiftUI
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Modifiers around a text field. Such an element always has room for the common modifiers, so that the field keeps
/// the keyboard when one of them comes or goes.
///
/// One of them is a scale, and SwiftUI moves a view with one to a whole pixel, also if it changes nothing (#453).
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
    func blurAndOffset(radius: Double, distance: Double) async throws {
        let square = Rectangle().fill(.red).frame(width: 40, height: 40)
        func framed(_ view: some View) -> some View {
            HStack { view }.frame(width: 60, height: 60).border(.green).frame(width: 320, height: 100)
        }
        for isOpaque in [false, true] {
            let blur = "blur(radius: \(radius), opaque: \(isOpaque))", offset = "offset(x: \(distance), y: 5)"
            let inside = try #require(await renderedDrawing(of: framed(square.blur(radius: radius, opaque: isOpaque).offset(x: distance, y: 5))))
            let outside = try #require(await renderedDrawing(of: framed(square.offset(x: distance, y: 5).blur(radius: radius, opaque: isOpaque))))
            #expect(inside.looksLike(outside) == !isOpaque)
            #expect(try #require(drawingAtOnce(of: framed(square.styled("\(blur).\(offset)")))).looksLike(inside))
            #expect(try #require(drawingAtOnce(of: framed(square.styled("\(offset).\(blur)")))).looksLike(outside))
            // A small opaque blur of a single color changes nothing.
            let sharp = try #require(drawingAtOnce(of: framed(square.styled(offset))))
            #expect(isOpaque || !sharp.looksLike(inside))
        }
    }

    /// Everything around a text field or an element of the app has room for a scale that comes later. A rule can say, too, that one can come.
    @Test("Everything is where SwiftUI puts it, also between two pixels", arguments: [
        ("<TextField>Name</TextField>", ""), ("<Badge />", ""), ("<Text>Here</Text>", "VStack:hover { scaleEffect(1.1); }"),
        ("<TextField>Name</TextField>", "VStack:hover { rotationEffect(.degrees(1)); }"),
    ], ["", "padding(1.25)", "scaleEffect(1.2)", "padding(0.7).rotationEffect(.degrees(2)).padding(1.3)"])
    func positions(last: (element: String, rule: String), style: String) async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView("Badge") { _ in Text("Badge").padding(2.3).background(.yellow) }
        let styles = (1...5).map { $0 == 3 ? style : style == "padding(1.25)" ? "padding(2)" : "" }
        // With these lengths, only the padding ends in the middle between two pixels. See `centered` for others.
        let levels = styles.enumerated().map { "<VStack alignment='leading' spacing='3.31' style='\($1)'><Text>\($0)</Text>" }.joined()
        let page = """
        <vml><head><style>\(last.rule)</style></head><body><ScrollView><VStack alignment="leading" spacing="0.73">
            <Text>Above</Text><Divider />\(levels)\(last.element)\(String(repeating: "</VStack>", count: styles.count))
            <HStack alignment="top"><Text style="font(.title)">Below</Text><Text style="font(.caption)">small</Text></HStack>
        </VStack></ScrollView></body></vml>
        """
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: page)
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        #expect(await waitUntil { session.hasRenderedBody })

        @ViewBuilder var inside: some View {
            switch last.element.prefix(3) {
            case "<Te": if last.element.contains("Field") { TextField("Name", text: .constant("")) } else { Text("Here") }
            default: Text("Badge").padding(2.3).background(.yellow)
            }
        }
        func level(_ number: Int) -> AnyView {
            guard number < styles.count else { return AnyView(inside) }
            let stack = VStack(alignment: .leading, spacing: 3.31) {
                Text("\(number)")
                level(number + 1)
            }
            return switch styles[number] {
            case "": AnyView(stack)
            case "padding(1.25)": AnyView(stack.padding(1.25))
            case "padding(2)": AnyView(stack.padding(2))
            case "scaleEffect(1.2)": AnyView(stack.scaleEffect(1.2))
            default: AnyView(stack.padding(0.7).rotationEffect(.degrees(2)).padding(1.3))
            }
        }
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            await expectMatch(FyreView(session: session).environment(\.layoutDirection, direction)) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0.73) {
                        Text("Above")
                        Divider()
                        level(0)
                        HStack(alignment: .top) {
                            Text("Below").font(.title)
                            Text("small").font(.caption)
                        }
                    }
                }
                .environment(\.layoutDirection, direction)
            }
        }
        await engine.shutdown()
    }

    /// The middle of a row often lies between two pixels. On an iPhone with three pixels per point, such a place is no exact number. There the last bit
    /// decides to which pixel SwiftUI moves a view, and inside of an effect SwiftUI calculates with other numbers. So a view can stand a pixel off.
    @Test("What is in the middle is where SwiftUI puts it", arguments: [LayoutDirection.leftToRight, .rightToLeft])
    func centered(direction: LayoutDirection) async throws {
        let words = ["Ada", "Grace", "Katherine", "Joan", "Radia"]
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <vml><head><style>VStack:hover { scaleEffect(1.1); }</style></head><body><VStack spacing="3.31">
            \(words.map { "<VStack spacing='0.73'><Text>\($0)</Text><Text style='font(.caption)'>\($0) was here</Text></VStack>" }.joined())
        </VStack></body></vml>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        #expect(await waitUntil { session.hasRenderedBody })
        #if os(macOS)
        let hasThirds = false
        #else
        let hasThirds = sceneOfApp.traitCollection.displayScale == 3
        #endif
        await withKnownIssue("A centered view can stand a pixel off (#453)", isIntermittent: true) {
            await expectMatch(FyreView(session: session).environment(\.layoutDirection, direction), size: CGSize(width: 320, height: 300)) {
                VStack(spacing: 3.31) {
                    ForEach(words, id: \.self) { word in
                        VStack(spacing: 0.73) {
                            Text(word)
                            Text("\(word) was here").font(.caption)
                        }
                    }
                }
                .environment(\.layoutDirection, direction)
            }
        } when: {
            hasThirds
        }
        await engine.shutdown()
    }

    /// The offsets that put everything there come from SwiftUI's own layout. A page must not wait for them, and then move.
    @Test("The first picture of a page is right already, also between two pixels")
    func firstPicture() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <VStack alignment="leading" spacing="3.11" style="padding(.top, 1.37)">
            <Text>Name</Text><HStack alignment="top" spacing="2.35"><Text>First</Text><TextField>Name</TextField></HStack><Text>Below</Text>
        </VStack>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        #expect(await waitUntil { session.hasRenderedBody })
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240), allowsFocus: false)
        defer { window.close() }
        var drawings: [Drawing] = []
        _ = await settledDrawing {
            let drawing = window.draw()
            if let drawing, !drawing.isBlank, drawing != drawings.last { drawings.append(drawing) }
            return drawing
        }
        #expect(drawings.count == 1)
        await expectMatch(FyreView(session: session)) {
            VStack(alignment: .leading, spacing: 3.11) {
                Text("Name")
                HStack(alignment: .top, spacing: 2.35) {
                    Text("First")
                    TextField("Name", text: .constant(""))
                }
                Text("Below")
            }
            .padding(.top, 1.37)
        }
        await engine.shutdown()
    }

    /// The red row stands right behind the middle between two pixels, and the blue one right before it, so SwiftUI rounds them in opposite
    /// directions. If all elements of the group get the offset of one of them, at least one square is a whole pixel off (#513). Without the
    /// space in front of the squares, SwiftUI would round the difference away, and nobody would see it.
    @Test("A group or form around a text field puts its siblings at the exact pixel SwiftUI uses", arguments: ["WebForm", "Group"])
    func groupSubpixelSiblings(tag: String) async throws {
        #if os(macOS)
        let pixel = 0.5
        #else
        let pixel = 1 / Double(sceneOfApp.traitCollection.displayScale)
        #endif
        let (red, blue) = ((width: 100 - 1.04 * pixel, space: 0.9 * pixel), (width: 100 - 0.96 * pixel, space: 0.1 * pixel))
        func row(_ color: String, _ row: (width: Double, space: Double)) -> String {
            """
            <HStack style="padding(.leading, \(row.space)).frame(width: \(row.width), alignment: .leading)">
                <Rectangle style="fill(\(color)).frame(width: 40, height: 20)" />
            </HStack>
            """
        }
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <VStack spacing="0" style="frame(width: 200, height: 200, alignment: .top)">
            <\(tag)>\(row("Color(red: 1, green: 0, blue: 0)", red))\(row("Color(red: 0, green: 0, blue: 1)", blue))<TextField prompt="Name" /></\(tag)>
        </VStack>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        #expect(await waitUntil { session.hasRenderedBody })

        func squares(in view: some View) async throws -> [ClosedRange<CGFloat>] {
            let window = HostedWindow(
                view.frame(maxWidth: .infinity, maxHeight: .infinity), size: CGSize(width: 200, height: 200), allowsFocus: false
            )
            defer { window.close() }
            window.ignoreSafeArea()
            let drawing = try #require(await settledDrawing { window.hasAppeared ? window.draw() : nil })
            return [
                try #require(drawing.part(ofRowAt: 10, red: 255, green: 0, blue: 0)),
                try #require(drawing.part(ofRowAt: 30, red: 0, green: 0, blue: 255)),
            ]
        }
        func square(_ color: Color, _ row: (width: Double, space: Double)) -> some View {
            HStack { Rectangle().fill(color).frame(width: 40, height: 20) }
                .padding(.leading, row.space).frame(width: row.width, alignment: .leading)
        }
        let expected = try await squares(in: VStack(spacing: 0) {
            square(Color(red: 1, green: 0, blue: 0), red)
            square(Color(red: 0, green: 0, blue: 1), blue)
            TextField("", text: .constant(""), prompt: Text("Name"))
        }.frame(width: 200, height: 200, alignment: .top))
        let actual = try await squares(in: FyreView(session: session))
        #expect(actual == expected)
        await engine.shutdown()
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
