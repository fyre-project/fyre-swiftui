#if !os(watchOS)
import Foundation
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

@MainActor
@Suite("Fonts of a page on the screen", .oneAtATime)
struct PageFontDrawingTests {
    @Test("A text on the screen changes with the font of its page, and goes back when the font is gone")
    func changingFont() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <VStack>
            <FontFace id="font" family="Brand" src="wide.ttf"/>
            <Text style='font(.custom("Brand", size: 40)).background(.blue)'>A</Text>
        </VStack>
        """)
        let server = FileServer(files: [
            "https://app.example/wide.ttf": BoxFont.file(), "https://app.example/thin.ttf": BoxFont.file(width: 500),
        ])
        let fonts = FyreFontRegistry(fetcher: server)
        let engine = FyreEngine(host: host, fontRegistry: fonts)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        let element = try #require(host.currentRoot(for: session.id)?.descendant("font"))
        let page = Self.window(FyreView(session: session))
        defer { page.close() }

        // SwiftUI finds them by the names in the files.
        let ownFonts = FyreFontRegistry()
        defer { ownFonts.unregisterAll() }
        try ownFonts.registerFont(data: BoxFont.file(named: "Boxwide"))
        try ownFonts.registerFont(data: BoxFont.file(named: "Boxthin", width: 500))
        func shows(_ font: String) async throws -> Bool {
            try await Self.does(page, lookLike: SwiftUI.VStack { SwiftUI.Text("A").font(.custom(font, size: 40)).background(.blue) })
        }
        func set(_ name: String, to value: String) {
            host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: element.id, name: name, value: value)])
        }

        #expect(try await shows("Boxwide"))
        set("src", to: "thin.ttf")
        #expect(try await shows("Boxthin"))
        set("family", to: "Headline")
        #expect(try await shows("There is no such font"))
        set("family", to: "Brand")
        #expect(try await shows("Boxthin"))
        host.emitOps(tabID: session.id, ops: [.removeNode(nodeID: element.id)])
        #expect(try await shows("There is no such font"))
        await engine.shutdown()
    }

    @Test("A text that only a stack makes bold changes on the screen when the bold font of its page comes")
    func boldFontThatComesLater() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <HStack style="bold()">
            <FontFace family="Brand" src="regular.ttf"/>
            <FontFace family="Brand" weight="bold" src="bold.ttf"/>
            <Text style='font(.custom("Brand", size: 40)).background(.blue)'>A</Text>
        </HStack>
        """)
        let server = FileServer(files: ["https://app.example/regular.ttf": BoxFont.file(width: 1000)])
        let engine = FyreEngine(host: host, fontRegistry: FyreFontRegistry(fetcher: server))
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        let page = Self.window(FyreView(session: session))
        defer { page.close() }

        // An app that has the bold font only for the second family.
        let ownFonts = FyreFontRegistry()
        defer { ownFonts.unregisterAll() }
        try ownFonts.registerFont(data: BoxFont.file(named: "Boxthin", width: 1000))
        try ownFonts.registerFont(data: BoxFont.file(named: "Boxwide", width: 1000))
        try ownFonts.registerFont(data: BoxFont.file(named: "Boxwide", isBold: true))
        func shows(_ font: String) async throws -> Bool {
            try await Self.does(page, lookLike: SwiftUI.HStack { SwiftUI.Text("A").font(.custom(font, size: 40)).background(.blue) }.bold())
        }

        #expect(try await shows("Boxthin"))
        server.deliver(BoxFont.file(isBold: true), at: "https://app.example/bold.ttf")
        #expect(try await shows("Boxwide"))
        await engine.shutdown()
    }

    @Test("With `display: block`, a bold text shows nothing until the bold font of its page is there")
    func boldTextWaitsForItsFont() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <VStack>
            <FontFace family="Brand" src="regular.ttf" display="block"/>
            <FontFace family="Brand" weight="bold" src="bold.ttf" display="block"/>
            <Text style='font(.custom("Brand", size: 30))'>A</Text>
            <Text style='font(.custom("Brand", size: 30)).bold()'>A</Text>
        </VStack>
        """)
        let server = FileServer(files: ["https://app.example/regular.ttf": BoxFont.file(width: 1000)])
        let fonts = FyreFontRegistry(
            fetcher: server, configuration: FyreFontRegistryConfiguration(blockDisplayTimeout: .seconds(600))
        )
        let engine = FyreEngine(host: host, fontRegistry: fonts)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        let page = Self.window(FyreView(session: session))
        defer { page.close() }

        let ownFonts = FyreFontRegistry()
        defer { ownFonts.unregisterAll() }
        try ownFonts.registerFont(data: BoxFont.file(named: "Boxwide", width: 1000))
        try ownFonts.registerFont(data: BoxFont.file(named: "Boxwide", isBold: true))
        func shows(boldText opacity: Double) async throws -> Bool {
            try await Self.does(page, lookLike: SwiftUI.VStack {
                SwiftUI.Text("A").font(.custom("Boxwide", size: 30))
                SwiftUI.Text("A").font(.custom("Boxwide", size: 30)).bold().opacity(opacity)
            })
        }

        #expect(try await shows(boldText: 0))
        server.deliver(BoxFont.file(isBold: true), at: "https://app.example/bold.ttf")
        #expect(try await shows(boldText: 1))
        await engine.shutdown()
    }

    @Test("`bold()` on a stack takes the bold file of a font that the page has loaded")
    func boldFile() async throws {
        func address(_ file: Data) -> String { "data:font/ttf;base64,\(file.base64EncodedString())" }
        let regular = BoxFont.file(width: 1000)
        let bold = BoxFont.file(isBold: true)
        // SwiftUI finds them by the names in the files.
        let registry = FyreFontRegistry()
        try registry.registerFont(data: regular)
        try registry.registerFont(data: bold)
        defer { registry.unregisterAll() }
        try await expectMatch("""
        <vml>
            <head>
                <FontFace family="Brand" src="\(address(regular))"/>
                <FontFace family="Brand" weight="bold" src="\(address(bold))"/>
            </head>
            <body><VStack>
                <HStack style="bold()"><Text style='font(.custom("Brand", size: 40)).background(.blue)'>A</Text></HStack>
                <VStack style='font(.custom("Brand", size: 40))'><Text style="bold().background(.blue)">A</Text></VStack>
                <Text style='font(.custom("Brand", size: 40)).background(.blue)'>A</Text>
            </VStack></body>
        </vml>
        """) {
            SwiftUI.VStack {
                SwiftUI.HStack { SwiftUI.Text("A").font(.custom("Qeorgia", size: 40)).background(.blue) }.bold()
                SwiftUI.VStack { SwiftUI.Text("A").bold().background(.blue) }.font(.custom("Qeorgia", size: 40))
                SwiftUI.Text("A").font(.custom("Qeorgia", size: 40)).background(.blue)
            }
        }
    }

    @Test("A bold `<Label>` finds the bold font of its page, also if the file is of another family")
    func boldFileOfAnotherFamily() async throws {
        func address(_ file: Data) -> String { "data:font/ttf;base64,\(file.base64EncodedString())" }
        // SwiftUI finds this one by the name in the file.
        let registry = FyreFontRegistry()
        try registry.registerFont(data: BoxFont.file(named: "Boxbold", isBold: true))
        defer { registry.unregisterAll() }
        try await expectMatch("""
        <vml>
            <head>
                <FontFace family="Brand" src="\(address(BoxFont.file(width: 1000)))"/>
                <FontFace family="Brand" weight="bold" src="\(address(BoxFont.file(named: "Boxbold", isBold: true)))"/>
            </head>
            <body><Label style='font(.custom("Brand", size: 40)).bold().background(.blue)'>A</Label></body>
        </vml>
        """) {
            SwiftUI.Label { SwiftUI.Text("A") } icon: { EmptyView() }.font(.custom("Boxbold-Bold", size: 40)).bold().background(.blue)
        }
    }

    @Test("A variable font of a page has the same weights as in SwiftUI")
    func variableFont() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <vml>
            <head><style>@font-face { font-family: "Brand"; src: url("/brand.ttf"); font-weight: 100 900; }</style></head>
            <body><VStack style='font(.custom("Brand", size: 30))'>
                <Text style="background(.blue)">A</Text>
                <HStack style="fontWeight(.medium)"><Text style="background(.blue)">A</Text></HStack>
                <Text style="bold().background(.blue)">A</Text>
            </VStack></body>
        </vml>
        """)
        let server = FileServer(files: ["https://app.example/brand.ttf": BoxFont.variableFile()])
        let engine = FyreEngine(host: host, fontRegistry: FyreFontRegistry(fetcher: server))
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        let page = Self.window(FyreView(session: session))
        defer { page.close() }

        // SwiftUI finds this one by the name in the file.
        let ownFonts = FyreFontRegistry()
        defer { ownFonts.unregisterAll() }
        try ownFonts.registerFont(data: BoxFont.variableFile(named: "Boxvary"))
        #expect(try await Self.does(page, lookLike: SwiftUI.VStack {
            SwiftUI.Text("A").background(.blue)
            SwiftUI.HStack { SwiftUI.Text("A").background(.blue) }.fontWeight(.medium)
            SwiftUI.Text("A").bold().background(.blue)
        }.font(.custom("Boxvary-Regular", size: 30))))
        await engine.shutdown()
    }

    // MARK: - Text That Something Else Makes Bold or Italic

    /// Fonts of the page, and fonts that the app loads itself.
    @Test("With `display: block`, a text never shows another font of its family, whatever makes it bold or italic", arguments: [
        ["regular", "bold", "italic"], ["bold", "italic", "regular"], ["italic", "regular", "bold"],
    ], [false, true])
    func everyFrame(order: [String], areFontsOfApp: Bool) async throws {
        let server = FileServer()
        let fonts = patientFonts(from: server)
        defer { fonts.unregisterAll() }
        // SwiftUI remembers the names in the files of the app for as long as it runs.
        let name = areFontsOfApp ? "App\(order.map { $0.prefix(1) }.joined())x" : "Qeorgia"
        if areFontsOfApp {
            for font in order { Task { _ = try? await fonts.loadFont(FontRows.descriptor(font, display: .block)) } }
            #expect(await waitUntil { server.requests.count == 3 })
        }
        let page = try await FontRows(fonts: fonts, faces: areFontsOfApp ? "" : """
        <FontFace family="Brand" src="regular.ttf" display="block"/>
        <FontFace family="Brand" weight="bold" src="bold.ttf" display="block"/>
        <FontFace family="Brand" fontStyle="italic" src="italic.ttf" display="block"/>
        """)
        defer { page.window.close() }
        try #require(await page.show([]))
        for count in 1...3 {
            let font = order[count - 1]
            server.deliver(FontRows.file(font, named: name), at: "https://app.example/\(font).ttf")
            try #require(await page.show(Array(order.prefix(count))), "\(font): \(page.shown)")
        }
        await page.settle()
        #expect(page.shown == FontRows.rows.map { ["nothing", $0.font] })
        #expect(server.requests.count == 3)
        await page.engine.shutdown()
    }

    @Test("A font that the app registers later is there for every text, whatever makes it bold or italic")
    func laterFontOfApp() async throws {
        let fonts = FyreFontRegistry()
        defer { fonts.unregisterAll() }
        func register(_ font: String) throws {
            let file = try fonts.registerFont(data: FontRows.file(font, named: "Applate"))
            fonts.bindAlias(for: FontRows.descriptor(font), registered: file)
        }
        try register("regular")
        let page = try await FontRows(fonts: fonts)
        defer { page.window.close() }
        try #require(await page.show(["regular"]))
        try register("bold")
        try #require(await page.show(["regular", "bold"]), "\(page.shown)")
        try register("italic")
        try #require(await page.show(["regular", "bold", "italic"]), "\(page.shown)")
        await page.settle()
        #expect(page.shown == FontRows.rows.map { $0.font == "regular" ? ["regular"] : ["regular", $0.font] })
        await page.engine.shutdown()
    }

    @Test("While a stack waits for its font, its picture is there, and VoiceOver can read its text")
    func waitingStack() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <HStack style='font(.custom("Brand", size: 20))'>
            <FontFace family="Brand" src="regular.ttf" display="block"/>
            <Image systemName="cart"/>
            <Text>Your cart</Text>
        </HStack>
        """)
        let engine = FyreEngine(host: host, fontRegistry: patientFonts(from: FileServer()))
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        let page = Self.window(FyreView(session: session))
        defer { page.close() }
        #expect(try await Self.does(page, lookLike: SwiftUI.HStack {
            SwiftUI.Image(systemName: "cart")
            SwiftUI.Text("Your cart").opacity(0)
        }.font(.custom("There is no such font", size: 20))))
        #if os(macOS)
        #expect(page.accessibilityElements.flatMap(\.all).contains { $0.label == "Your cart" || $0.value == "Your cart" })
        #endif
        await engine.shutdown()
    }

    @Test("A text that waits for its bold font takes the space of the regular one, and VoiceOver can read it")
    func waitingText() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <HStack spacing="0" style='font(.custom("Brand", size: 20))'>
            <FontFace family="Brand" src="regular.ttf" display="block"/>
            <FontFace family="Brand" weight="bold" src="bold.ttf" display="block"/>
            <HStack style="bold()"><Text>AA😀漢</Text></HStack>
            <Text>A</Text>
        </HStack>
        """)
        let server = FileServer(files: ["https://app.example/regular.ttf": BoxFont.file(width: 1000)])
        let engine = FyreEngine(host: host, fontRegistry: patientFonts(from: server))
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        let page = Self.window(FyreView(session: session))
        defer { page.close() }

        // The bold letters of the first family are as wide as the regular ones.
        let ownFonts = FyreFontRegistry()
        defer { ownFonts.unregisterAll() }
        for (name, boldWidth) in [("Boxthin", 1000), ("Boxwide", 2000)] as [(String, UInt16)] {
            try ownFonts.registerFont(data: BoxFont.file(named: name, width: 1000))
            try ownFonts.registerFont(data: BoxFont.file(named: name, width: boldWidth, isBold: true))
        }
        func shows(_ font: String, letters: Color) async throws -> Bool {
            try await Self.does(page, lookLike: SwiftUI.HStack(spacing: 0) {
                SwiftUI.HStack { SwiftUI.Text("\(SwiftUI.Text("AA").foregroundStyle(letters))😀漢") }.bold()
                SwiftUI.Text("A")
            }.font(.custom(font, size: 20)))
        }

        // The other characters have a font of the system, for which nobody waits.
        #expect(try await shows("Boxthin", letters: .clear))
        #if os(macOS)
        #expect(page.accessibilityElements.flatMap(\.all).contains { $0.label == "AA😀漢" || $0.value == "AA😀漢" })
        #endif
        server.deliver(BoxFont.file(isBold: true), at: "https://app.example/bold.ttf")
        #expect(try await shows("Boxwide", letters: .primary))
        await engine.shutdown()
    }

    #if !os(tvOS)
    @Test("A new font does not move the cursor of somebody who is typing", arguments: ["TextField", "TextEditor"], [false, true])
    func typing(control: String, isFontOfApp: Bool) async throws {
        let host = LocalVMLMockHost()
        let faces = """
        <FontFace family="Brand" src="regular.ttf"/>
        <FontFace family="Brand" weight="bold" src="bold.ttf"/>
        """
        host.registerRoute("/", vml: """
        <VStack>
            \(isFontOfApp ? "" : faces)
            <\(control) id="field" value="Ada" style='font(.custom("Brand", size: 20)).bold()'/>
        </VStack>
        """)
        let server = FileServer(files: ["https://app.example/regular.ttf": FontRows.file("regular", named: "Apptype")])
        let fonts = FyreFontRegistry(fetcher: server)
        defer { fonts.unregisterAll() }
        if isFontOfApp { try await fonts.loadFont(FontRows.descriptor("regular")) }
        let engine = FyreEngine(host: host, fontRegistry: fonts)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        let field = try #require(session.store.root?.descendant("field"))
        let page = Self.window(FyreView(session: session))
        defer { page.close() }
        #expect(await waitUntil { page.fontOfControl?.fontName.contains("Apptype") == true })

        // SwiftUI hears of the focus and of the cursor a moment later.
        page.beginTyping()
        #expect(await waitUntil { page.isTyping && session.focusedTextControlID == field.id })
        page.moveCursor(to: 1)
        page.type("x")
        #expect(await waitUntil { field.typedText == "Axda" })
        server.deliver(FontRows.file("bold", named: "Apptype"), at: "https://app.example/bold.ttf")
        if isFontOfApp { try await fonts.loadFont(FontRows.descriptor("bold")) }
        #expect(await waitUntil { page.fontOfControl?.isBold == true })
        #expect(page.isTyping)
        #expect(page.cursor == 2)
        page.type("y")
        #expect(await waitUntil { page.typedText == "Axyda" })
        #expect(page.cursor == 3)
        await engine.shutdown()
    }

    @Test("A field in which the user types shows a new font and color of the elements around it at once", arguments: [
        "TextField", "SecureField",
    ], ["", "onSubmit(action: sent)"])
    func changedSurroundings(control: String, style: String) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <VStack id="stack" style="font(.system(size: 20)).foregroundStyle(.blue)">
            <\(control) id="field" value="Ada" style="\(style)"/>
        </VStack>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        let stack = try #require(session.store.root?.descendant("stack")), field = try #require(stack.descendant("field"))
        let page = Self.window(FyreView(session: session))
        defer { page.close() }

        page.beginTyping()
        #expect(await waitUntil { page.isTyping })
        page.type("x")
        // In some fields, the first letter replaces the old text.
        #expect(await waitUntil { field.typedText.contains("x") })
        host.emitOps(tabID: session.id, ops: [
            .setAttribute(nodeID: stack.id, name: "style", value: "font(.system(size: 40)).foregroundStyle(.red)"),
        ])
        #expect(await waitUntil { page.fontOfControl?.pointSize == 40 })
        let color = try #require(page.colorOfControl?.resolve(in: EnvironmentValues()))
        #expect(color.red > color.blue)
        #expect(page.isTyping)
        await engine.shutdown()
    }
    #endif

    private func patientFonts(from server: FileServer) -> FyreFontRegistry {
        FyreFontRegistry(fetcher: server, configuration: FyreFontRegistryConfiguration(blockDisplayTimeout: .seconds(600)))
    }

    /// Whether a page looks like this view now, or soon.
    private static func does(_ page: HostedWindow<some View>, lookLike view: some View) async throws -> Bool {
        let other = window(view)
        defer { other.close() }
        let expected = try #require(await settledDrawing { other.hasAppeared ? other.draw() : nil })
        let drawing = await settledDrawing(expected: expected) { page.hasAppeared ? page.draw() : nil }
        return drawing?.looksLike(expected) == true
    }

    private static func window(_ view: some View) -> HostedWindow<some View> {
        let window = HostedWindow(
            view.frame(maxWidth: .infinity, maxHeight: .infinity), size: CGSize(width: 200, height: 120)
        )
        window.ignoreSafeArea()
        return window
    }
}

/// A page with a text in each row, and what all of them have shown so far.
@MainActor
private final class FontRows {
    /// The font that each text has in the end. `FONT` is the font of the page.
    static let rows: [(font: String, vml: String)] = [
        ("regular", "<Text style='FONT'>AA</Text>"),
        ("regular", "<HStack style='bold()'><Text style='FONT.fontWeight(.regular)'>AA</Text></HStack>"),
        ("bold", "<Label style='FONT.bold()'>AA</Label>"),
        ("bold", "<Label style='bold().FONT'>AA</Label>"),
        ("bold", "<HStack style='bold()'><Text style='FONT'>AA</Text></HStack>"),
        ("bold", "<HStack style='FONT'><Text style='bold()'>AA</Text></HStack>"),
        ("bold", "<HStack style='fontWeight(.bold)'><Text style='FONT'>AA</Text></HStack>"),
        // The bold font is the nearest one.
        ("bold", "<HStack style='fontWeight(.semibold)'><Text style='FONT'>AA</Text></HStack>"),
        ("bold", "<Text style='FONT'><Text style='bold()'>AA</Text></Text>"),
        ("bold", "<Text style='FONT' markdown='**AA**'/>"),
        ("italic", "<Label style='FONT.italic()'>AA</Label>"),
        ("italic", "<HStack style='italic()'><Text style='FONT'>AA</Text></HStack>"),
    ]
    private static let height: CGFloat = 40
    /// From the start of the first letter to the end of the second one. A letter shows 12 points of its width.
    private static let widths: [(font: String, points: CGFloat)] = [("regular", 42), ("bold", 72), ("italic", 102)]

    let engine: FyreEngine
    let window: HostedWindow<AnyView>
    /// What each text has shown, one after the other.
    private(set) var shown = FontRows.rows.map { _ in [String]() }

    init(fonts: FyreFontRegistry, faces: String = "") async throws {
        let host = LocalVMLMockHost()
        let rows = Self.rows.map { row in
            let vml = row.vml.replacing("FONT", with: #"font(.custom("Brand", fixedSize: 30))"#)
            return "<HStack style='frame(height: \(Self.height))'>\(vml)</HStack>"
        }
        host.registerRoute("/", vml: """
        <VStack spacing="0" style="foregroundStyle(Color(red: 1, green: 0, blue: 0))">
            \(faces)
            \(rows.joined(separator: "\n"))
        </VStack>
        """)
        engine = FyreEngine(host: host, fontRegistry: fonts)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        window = HostedWindow(
            AnyView(FyreView(session: session).frame(maxWidth: .infinity, maxHeight: .infinity)),
            size: CGSize(width: 200, height: Self.height * CGFloat(rows.count))
        )
        window.ignoreSafeArea()
        #if os(tvOS)
        // All colors are darker for some seconds after the start of an app.
        #expect(await waitUntil { sceneOfApp.screen.currentEDRHeadroom <= sceneOfApp.screen.potentialEDRHeadroom })
        #endif
    }

    static func file(_ font: String, named name: String = "Qeorgia") -> Data {
        switch font {
        case "bold": BoxFont.file(named: name, width: 2000, isBold: true)
        case "italic": BoxFont.file(named: name, width: 3000, isItalic: true)
        default: BoxFont.file(named: name, width: 1000)
        }
    }

    static func descriptor(_ font: String, display: FyreFontDisplay = .swap) -> FyreFontFaceDescriptor {
        FyreFontFaceDescriptor(
            family: "Brand",
            sourceURL: URL(string: "https://app.example/\(font).ttf"),
            weight: font == "bold" ? .bold : .regular,
            style: font == "italic" ? .italic : .normal,
            display: display
        )
    }

    /// Looks at every frame until all texts with these fonts have them.
    func show(_ fonts: [String]) async -> Bool {
        await waitUntil {
            self.look()
            return zip(Self.rows, self.shown).allSatisfy { row, shown in
                shown.last == row.font || !fonts.contains(row.font) && !shown.isEmpty
            }
        }
    }

    /// Looks at every frame until nothing changes any more.
    func settle() async {
        _ = await waitUntilStill {
            look()
            return shown
        }
    }

    private func look() {
        guard window.hasAppeared, let drawing = window.draw() else { return }
        for index in Self.rows.indices {
            let part = drawing.part(ofRowAt: Self.height * (CGFloat(index) + 0.5), red: 255, green: 0, blue: 0)
            let points = part.map { $0.upperBound - $0.lowerBound }
            let font = Self.widths.first { abs($0.points - (points ?? 0)) < 2 }?.font
            let look = font ?? points.map { "\($0) points" } ?? "nothing"
            if shown[index].last != look { shown[index].append(look) }
        }
    }
}

#if os(macOS)
/// What the user does in the only text field or text editor of the page.
private extension HostedWindow {
    private var control: NSView? {
        layout()
        var views: [NSView] = [hosting]
        while let view = views.popLast() {
            if (view as? NSTextField)?.isEditable == true || (view as? NSTextView)?.isFieldEditor == false { return view }
            views += view.subviews
        }
        return nil
    }

    private var editor: NSTextView? { control as? NSTextView ?? (control as? NSTextField)?.currentEditor() as? NSTextView }

    var fontOfControl: NSFont? { (control as? NSTextField)?.font ?? (control as? NSTextView)?.font }
    var colorOfControl: Color? { (control as? NSTextField)?.textColor.map(Color.init(nsColor:)) }
    var isTyping: Bool { editor.map { $0 === window.firstResponder } == true }
    var typedText: String? { editor?.string }
    var cursor: Int? { editor.map { $0.selectedRange() }.flatMap { $0.length == 0 ? $0.location : nil } }

    func beginTyping() { window.makeFirstResponder(control) }
    func moveCursor(to place: Int) { editor?.setSelectedRange(NSRange(location: place, length: 0)) }
    func type(_ text: String) { editor?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
}

private extension NSFont {
    var isBold: Bool { fontDescriptor.symbolicTraits.contains(.bold) }
}
#elseif !os(tvOS)
/// What the user does in the only text field or text editor of the page.
private extension HostedWindow {
    private var control: (UIView & UITextInput)? {
        layout()
        var views: [UIView] = [window]
        while let view = views.popLast() {
            if let field = view as? UITextField { return field }
            if let editor = view as? UITextView { return editor }
            views += view.subviews
        }
        return nil
    }

    var fontOfControl: UIFont? { (control as? UITextField)?.font ?? (control as? UITextView)?.font }
    var colorOfControl: Color? { (control as? UITextField)?.textColor.map(Color.init(uiColor:)) }
    var isTyping: Bool { control?.isFirstResponder == true }
    var typedText: String? {
        control.flatMap { control in
            control.textRange(from: control.beginningOfDocument, to: control.endOfDocument).flatMap(control.text(in:))
        }
    }
    var cursor: Int? {
        control.flatMap { control in
            control.selectedTextRange.flatMap {
                $0.isEmpty ? control.offset(from: control.beginningOfDocument, to: $0.start) : nil
            }
        }
    }

    func beginTyping() { control?.becomeFirstResponder() }
    func moveCursor(to place: Int) {
        guard let control, let place = control.position(from: control.beginningOfDocument, offset: place) else { return }
        control.selectedTextRange = control.textRange(from: place, to: place)
    }
    func type(_ text: String) { control?.insertText(text) }
}

private extension UIFont {
    var isBold: Bool { fontDescriptor.symbolicTraits.contains(.traitBold) }
}
#endif

private extension FyreSubtreeNode {
    func descendant(_ id: String) -> FyreSubtreeNode? {
        attributes["id"] == id ? self : children.lazy.compactMap { $0.descendant(id) }.first
    }
}

private extension FyreNode {
    func descendant(_ id: String) -> FyreNode? {
        explicitID == id ? self : children.lazy.compactMap { $0.descendant(id) }.first
    }
}
#endif
