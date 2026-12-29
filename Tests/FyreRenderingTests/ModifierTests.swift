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
        func drawing(of view: some View) async throws -> Drawing {
            let stack = HStack { view }.frame(width: 60, height: 60).border(.green)
            return try #require(await renderedDrawing(of: stack.frame(width: 320, height: 100)))
        }
        for isOpaque in [false, true] {
            let blur = "blur(radius: \(radius), opaque: \(isOpaque))", offset = "offset(x: \(distance), y: 5)"
            let inside = try await drawing(of: square.blur(radius: radius, opaque: isOpaque).offset(x: distance, y: 5))
            let outside = try await drawing(of: square.offset(x: distance, y: 5).blur(radius: radius, opaque: isOpaque))
            #expect(inside.looksLike(outside) == !isOpaque)
            #expect(try await drawing(of: square.styled("\(blur).\(offset)")).looksLike(inside))
            #expect(try await drawing(of: square.styled("\(offset).\(blur)")).looksLike(outside))
            // A small opaque blur of a single color changes nothing.
            let sharp = try await drawing(of: square.styled(offset))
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

    @Test("A group or form around a text field puts its siblings at the exact pixel SwiftUI uses", arguments: [
        "WebForm", "Group",
    ], [(99.48, 99.52), (98.96, 99.04)])
    func groupSubpixelSiblings(tag: String, widths: (top: Double, bottom: Double)) async throws {
        let vml = """
        <VStack style="frame(width: 200, height: 200, alignment: .top)">
            <\(tag)>
                <Rectangle id="top" style="fill(Color(red: 1, green: 0, blue: 0)).frame(width: \(widths.top), height: 20)" />
                <TextField id="bottom" style="frame(width: \(widths.bottom))" prompt="Name" />
            </\(tag)>
        </VStack>
        """
        @ViewBuilder func stock() -> some View {
            VStack {
                Group {
                    Rectangle().fill(Color(red: 1, green: 0, blue: 0)).frame(width: widths.top, height: 20)
                    TextField("", text: .constant(""), prompt: Text("Name")).frame(width: widths.bottom)
                }
            }
            .frame(width: 200, height: 200, alignment: .top)
        }
        let size = CGSize(width: 200, height: 200)
        try await expectMatch(vml, size: size, expected: stock)

        let stockWindow = HostedWindow(stock().frame(maxWidth: .infinity, maxHeight: .infinity), size: size, allowsFocus: false)
        stockWindow.ignoreSafeArea()
        let expectedDrawing = try #require(await settledDrawing { stockWindow.hasAppeared ? stockWindow.draw() : nil })
        stockWindow.close()

        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: vml)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        #expect(await waitUntil { session.hasRenderedBody })
        let fyreWindow = HostedWindow(FyreView(session: session), size: size, allowsFocus: false)
        fyreWindow.ignoreSafeArea()
        let actualDrawing = try #require(await settledDrawing(expected: expectedDrawing) { fyreWindow.hasAppeared ? fyreWindow.draw() : nil })
        fyreWindow.close()
        await engine.shutdown()

        let expectedPart = try #require(expectedDrawing.part(ofRowAt: 10, red: 255, green: 0, blue: 0))
        let actualPart = try #require(actualDrawing.part(ofRowAt: 10, red: 255, green: 0, blue: 0))
        #expect(actualPart == expectedPart, "\(tag) (\(widths.top), \(widths.bottom)): \(actualPart) vs \(expectedPart)")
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
