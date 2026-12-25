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

private extension FyreSubtreeNode {
    func descendant(_ id: String) -> FyreSubtreeNode? {
        attributes["id"] == id ? self : children.lazy.compactMap { $0.descendant(id) }.first
    }
}
#endif
