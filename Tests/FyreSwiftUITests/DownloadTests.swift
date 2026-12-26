import CoreText
import Foundation
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// What a page gets of the images, fonts and 3D models that it needs, and of those that pages before it have loaded.
@Suite("Downloads", .oneAtATime)
@MainActor
struct DownloadTests {
    enum Kind: CaseIterable {
        case image, font, model

        /// A file that the loader accepts.
        func file(version: UInt8 = 1) -> Data {
            (self == .font ? BoxFont.file() : imageFile(width: 1)) + Data(repeating: version, count: 4)
        }
    }

    /// The loaders of an app whose pages all need the same file. The test is the engine and the server.
    @MainActor
    private final class Client {
        static let url = URL(string: "https://cdn.example/file")!

        let host = ProgrammaticMockHost()
        private let server: FileServer
        private let engine: FyreEngine
        /// The `id` changes when a page gets something new to show.
        private let load: @MainActor (FyreFileUser) async throws -> (file: Any, id: String)
        /// The `id` of what a page can show before its own answer.
        let shownAtOnce: @MainActor (FyreFileUser) -> String?
        private var clearCache: () -> Void = {}
        private var files: [Any] = []

        var requestCount: Int { server.requests.count }
        var sentBytes: Int { server.sentBytes }

        /// What each request has said about the file that the client still has.
        var knownVersions: [String] {
            host.recordedResources.compactMap { if case .load(_, let request) = $0 { request.knownVersion ?? "" } else { nil } }
        }

        init(_ kind: Kind, answer: FyreRouteResponse? = nil, maxImages: Int = 64) {
            server = FileServer()
            server.serve(host)
            engine = FyreEngine(host: host)
            switch kind {
            case .image:
                var configuration = FyreImageLoaderConfiguration.default
                configuration.maxEntries = maxImages
                let loader = FyreImageLoader(configuration: configuration)
                clearCache = loader.clearCache
                load = { user in
                    let image = try await loader.loadImage(from: Self.url, for: user)
                    return (image, "\(ObjectIdentifier(image.cgImage))")
                }
                shownAtOnce = { page in
                    loader.cachedImage(from: Self.url, for: page.page, since: page.pageStart).map { "\(ObjectIdentifier($0.cgImage))" }
                }
            case .font:
                let registry = FyreFontRegistry()
                let font = FyreFontFacePayload(tabID: 1, descriptor: FyreFontFaceDescriptor(family: "Brand", sourceURL: Self.url))
                load = { user in
                    let file = try await registry.loadFile(for: font, on: user)
                    return (file, file.content.path())
                }
                shownAtOnce = { page in
                    page.page.flatMap { registry.fileInUse(at: Self.url, on: $0, since: page.pageStart) }?.file.content.path()
                }
            case .model:
                let loader = FyreModelLoader()
                load = { user in
                    let model = try await loader.loadModel(from: Self.url, for: user)
                    return (model, "\(ObjectIdentifier(model))")
                }
                shownAtOnce = { page in
                    loader.modelInUse(from: Self.url, for: page.page, since: page.pageStart).map { "\(ObjectIdentifier($0))" }
                }
            }
            if let answer { self.answer(answer) }
        }

        /// From now on, the server answers with this, or not at all.
        func answer(_ answer: FyreRouteResponse?) { server.answer(answer, at: Self.url.absoluteString) }

        /// Lets the next requests wait.
        func hold() { server.hold(Self.url.absoluteString) }

        /// A page that begins now.
        func page(_ address: String = "https://app.example/", in tabID: FyreTabID = 1) -> FyreFileUser {
            .page(address, in: tabID, of: engine)
        }

        /// The page keeps showing the file. Without a `page`, it is a new one.
        @discardableResult
        func show(on page: FyreFileUser? = nil) async throws -> String {
            let (file, id) = try await load(page ?? self.page())
            files.append(file)
            return id
        }

        /// All pages go, and the system needs memory.
        func letGo() {
            files = []
            clearCache()
        }
    }

    /// For a page of another site, it is as if nobody had loaded the file.
    @Test("Each page asks for a file once, and says which one its site still has", arguments: Kind.allCases)
    func asksForEachPage(kind: Kind) async throws {
        let client = Client(kind, answer: .file(kind.file(), headers: ["ETag": "\"1\""]))
        for site in ["https://a.example", "https://b.example", "https://a.example:444", "http://a.example"] {
            for path in ["/", "/news?day=1#top"] {
                let page = client.page(site + path)
                #expect((client.shownAtOnce(page) == nil) == (path == "/"))
                try await client.show(on: page)
                try await client.show(on: page)
                #expect(client.knownVersions.last == (path == "/" ? "" : "\"1\""))
            }
        }
        #expect(client.requestCount == 8)
        #expect(client.sentBytes == 4 * kind.file().count)
    }

    @Test("Elements that need a file at the same time share the download, but only those of one page", arguments: Kind.allCases)
    func asksAtTheSameTime(kind: Kind) async throws {
        let client = Client(kind)
        let pages = [client.page(in: 1), client.page(in: 2)]
        let downloads = (pages + pages).map { page in Task { try await client.show(on: page) } }
        #expect(await waitUntil { client.requestCount == 2 })
        client.answer(.file(kind.file()))
        for download in downloads { _ = try await download.value }
        #expect(client.requestCount == 2)
    }

    @Test("A download ends when nobody waits for it any more", arguments: Kind.allCases)
    func fileNobodyWaitsFor(kind: Kind) async throws {
        let client = Client(kind)
        let loading = Task { try await client.show() }
        #expect(await waitUntil { client.requestCount == 1 })
        #expect(client.host.recordedResources.count == 1)
        loading.cancel()
        #expect(await waitUntil { client.host.recordedResources.last == .cancel(id: 1) })
    }

    /// As in a browser, an image counts whatever the status is.
    @Test("After a status without a file, nobody waits for the rest", arguments: [Kind.font, .model])
    func statusWithoutFile(kind: Kind) async throws {
        let client = Client(kind)
        client.host.onLoadResource { [weak host = client.host] tabID, request in
            let answer = FyreResourceAnswer(url: request.url, status: 404)
            host?.emitResource(FyreResourceEvent(id: request.id, tabID: tabID, part: .answer(answer)))
        }
        await #expect(throws: FyreFileError.status(404)) { try await client.show() }
        #expect(client.host.recordedResources.last == .cancel(id: 1))
    }

    @Test("The download of a model goes on for as long as one element waits for it")
    func modelForOtherElement() async throws {
        let client = Client(.model)
        let page = client.page()
        let loading = (1...2).map { _ in Task { try await client.show(on: page) } }
        #expect(await waitUntil { client.requestCount == 1 })
        loading[0].cancel()
        _ = await loading[0].result
        client.answer(.file(Kind.model.file()))
        _ = try await loading[1].value
        #expect(client.host.recordedResources.count == 1)
    }

    /// Without a tag, the server sends the file again.
    @Test("A new page keeps a file that has not changed, and gets one that has", arguments: Kind.allCases, [
        ["ETag": "\"1\""], [:],
    ] as [[String: String]])
    func changedFile(kind: Kind, headers: [String: String]) async throws {
        let size = kind.file().count
        let client = Client(kind, answer: .file(kind.file(), headers: headers))
        let first = try await client.show()
        #expect(try await client.show() == first)
        #expect(client.sentBytes == (headers.isEmpty ? 2 : 1) * size)

        client.answer(.file(kind.file(version: 2), headers: headers.mapValues { _ in "\"2\"" }))
        let sentBytes = client.sentBytes
        let second = try await client.show()
        #expect(second != first)
        #expect(try await client.show() == second)
        #expect(client.sentBytes == sentBytes + (headers.isEmpty ? 2 : 1) * size)
    }

    @Test("Until the server has answered, a new page has the file of the page before, and then the new one or none", arguments: Kind.allCases)
    func fileOfLastPage(kind: Kind) async throws {
        let client = Client(kind, answer: .file(kind.file()))
        let first = try await client.show()
        client.hold()
        let page = client.page()
        let loading = Task { try await client.show(on: page) }
        #expect(await waitUntil { client.requestCount == 2 })
        #expect(client.shownAtOnce(page) == first)
        client.answer(.file(kind.file(version: 2)))
        let second = try await loading.value
        #expect(client.shownAtOnce(page) == second)

        client.answer(.file(Data("gone".utf8), status: 410))
        await #expect(throws: (any Error).self) { try await client.show() }
        #expect(client.shownAtOnce(client.page()) == nil)
    }

    @Test("Without an answer, a page keeps the file of the page before, and does not ask again", arguments: Kind.allCases)
    func noAnswer(kind: Kind) async throws {
        let client = Client(kind, answer: .file(kind.file()))
        let first = try await client.show()
        client.answer(nil)
        let page = client.page()
        await #expect(throws: FyreFileError.noAnswer) { try await client.show(on: page) }
        #expect(client.shownAtOnce(page) == first)
        #expect(try await client.show(on: page) == first)
        #expect(client.requestCount == 2)
    }

    @Test("A page that may not load a file gets none, and the others keep theirs", arguments: Kind.allCases)
    func forbiddenFile(kind: Kind) async throws {
        let client = Client(kind, answer: .file(kind.file()))
        let shown = try await client.show()
        client.host.onLoadResource { [weak host = client.host] tabID, request in
            host?.emitResource(FyreResourceEvent(id: request.id, tabID: tabID, part: .failure(.notAllowed)))
        }
        await #expect(throws: FyreFileError.notAllowed) { try await client.show() }
        #expect(client.shownAtOnce(client.page()) == shown)
    }

    @Test("A new page gets a file also if all others let go of it while the server answers", arguments: Kind.allCases)
    func fileThatGoes(kind: Kind) async throws {
        let client = Client(kind, answer: .file(kind.file(), headers: ["ETag": "\"1\""]))
        try await client.show()
        client.hold()
        let loading = Task { try await client.show() }
        #expect(await waitUntil { client.requestCount == 2 })
        client.letGo()
        client.answer(.file(kind.file(), headers: ["ETag": "\"1\""]))
        _ = try await loading.value
        #expect(client.sentBytes == kind.file().count)
    }

    /// A font stays for another second, so that the next page can have it.
    @Test("A page loads a file in full when nobody has it any more", arguments: [Kind.image, .model])
    func fileThatHasGone(kind: Kind) async throws {
        let client = Client(kind, answer: .file(kind.file(), headers: ["ETag": "\"1\""]))
        try await client.show()
        // The last task of the loader can end a moment later.
        var isInFull = false
        for _ in 1...1000 where !isInFull {
            client.letGo()
            let sentBytes = client.sentBytes
            try await client.show()
            isInFull = client.sentBytes > sentBytes
        }
        #expect(isInFull)
        #expect(client.knownVersions.last == "")
    }

    /// A photo of 3 MB can take 50 MB in memory. So on a page with several of them, the loader only has room for one.
    @Test("A new page also has an image that the loader has no more room for, if a view still shows it, and asks about it")
    func manyLargeImages() async throws {
        let client = Client(.image, answer: .file(Kind.image.file(), headers: ["ETag": "\"1\""]), maxImages: 0)
        let first = try await client.show()
        let page = client.page()
        #expect(client.shownAtOnce(page) == first)
        #expect(client.shownAtOnce(client.page("https://b.example/")) == nil)
        #expect(try await client.show(on: page) == first)
        #expect(client.sentBytes == Kind.image.file().count)
    }

    /// If the loader has room for 0 images, only the view has it.
    @Test("After `no-store`, only the page that has loaded a file has it", arguments: [
        (Kind.image, 0), (.image, 8), (.font, 0), (.model, 0),
    ], [["ETag": "\"1\""], ["Cache-Control": "no-store"]])
    func fileThatNobodyMayKeep(_ file: (kind: Kind, maxImages: Int), headers: [String: String]) async throws {
        let client = Client(file.kind, answer: .file(file.kind.file(), headers: headers), maxImages: file.maxImages)
        let page = client.page()
        let first = try await client.show(on: page)
        #expect(client.shownAtOnce(page) == first)

        let nextPage = client.page()
        let kept = headers["Cache-Control"] == nil ? first : nil
        #expect(client.shownAtOnce(nextPage) == kept)
        client.answer(nil)
        await #expect(throws: FyreFileError.noAnswer) { try await client.show(on: nextPage) }
        #expect(client.shownAtOnce(nextPage) == kept)
    }

    @Test("When a tab closes, nobody waits for its files any more")
    func closedTab() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let tab = try await engine.openTab()
        let page = FyreFileUser.page(in: tab.id, of: engine)
        let loading = Task { try await page.load(FyreFileRequest(.image, at: Client.url)) }
        #expect(await waitUntil { host.recordedResources.count == 1 })
        await engine.closeTab(tab)
        await #expect(throws: FyreFileError.noAnswer) { try await loading.value }
        await engine.shutdown()
    }

    @Test("When the engine goes, nobody waits for its files any more")
    func engineThatGoes() async {
        let host = ProgrammaticMockHost()
        var engine: FyreEngine? = FyreEngine(host: host)
        let page = FyreFileUser.page(of: engine)
        let loading = Task { try await page.load(FyreFileRequest(.image, at: Client.url)) }
        #expect(await waitUntil { host.recordedResources.count == 1 })
        engine = nil
        await #expect(throws: FyreFileError.noAnswer) { try await loading.value }
    }

    @Test("The file of a model is there for as long as somebody shows it, and only its ending comes from the address", arguments: [
        ("chair.usdz", "usdz"), ("Chair.REALITY?v=2", "reality"), ("chair", "usdz"), ("chair.usdz/..%2Fchair.html", "usdz"),
    ])
    func modelFile(address: String, ending: String) async throws {
        let address = "https://app.example/\(address)"
        let url = try #require(URL(string: address))
        let host = ProgrammaticMockHost()
        let server = FileServer(files: [address: Data("Chair".utf8)])
        server.serve(host)
        let engine = FyreEngine(host: host)
        let user = FyreFileUser.page(of: engine)
        let loader = FyreModelLoader()
        var models = [try await loader.loadModel(from: url, for: user), try await loader.loadModel(from: url, for: user)]
        let file = models[0].file
        #expect(models[1].file == file)
        #expect(server.requests.count == 1)
        #expect(file.pathExtension == ending)
        #expect(UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil)
        #expect(try String(contentsOf: file, encoding: .utf8) == "Chair")

        models.removeLast()
        #expect(FileManager.default.fileExists(atPath: file.path))
        models.removeLast()
        #expect(await waitUntil { !FileManager.default.fileExists(atPath: file.path) })
        #expect(try await loader.loadModel(from: url, for: user).file != file)
        #expect(server.requests.count == 2)
    }

    #if os(macOS)
    private let first = URL(string: "https://app.example/first")!
    private let second = URL(string: "https://shop.example/second")!

    /// A page that is only an image. So its view takes the place of the one of the last page, and keeps its state.
    private static func document(_ url: URL, id: FyreNodeID, image: String) -> FyreDocument {
        FyreDocument(url: url, root: FyreSubtreeNode(id: id, kind: .element, tagName: "AsyncImage", attributes: ["src": image]))
    }

    /// If the navigation event does not come, the client shows the new page without it.
    @Test("An image is loaded for the page that shows it, also when that page takes the place of another one")
    func imageOfNewPage() async throws {
        let host = ProgrammaticMockHost()
        let server = FileServer(files: ["https://cdn.example/logo.png": Kind.image.file()])
        server.serve(host)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: first)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
        var askingNodes: [FyreNodeID] {
            host.recordedResources.compactMap { if case .load(_, let request) = $0 { request.nodeID } else { nil } }
        }
        for (id, page) in [(1, first), (2, second)] as [(FyreNodeID, URL)] {
            host.emitOps(tabID: session.id, ops: [.resetDocument(Self.document(page, id: id, image: "https://cdn.example/logo.png"))])
            if page == first {
                host.emitNavigation(FyreNavigationEvent(tabID: session.id, kind: .committed, url: page))
            }
            #expect(await waitUntil { askingNodes.last == id })
        }
        #expect(askingNodes == [1, 2])
        #expect(session.navigation.activeURL == first)

        // The address also stays with the page when another one covers it.
        let node = try #require(session.store.root)
        host.emitOps(tabID: session.id, ops: [.resetDocument(Self.document(first, id: 3, image: "https://cdn.example/logo.png"))])
        #expect(await waitUntil { session.pageURL == first })
        #expect(session.pageURL(of: node) == second)
        window.close()
        await engine.shutdown()
    }

    /// After a reload, the image is still in the same view.
    @Test("A new page shows an image before its own answer, but not after `no-store`", arguments: [
        ["ETag": "\"1\""], ["Cache-Control": "no-store"],
    ], [false, true])
    func imageOfLastPage(headers: [String: String], isReload: Bool) async throws {
        let photo = "https://app.example/photo.png"
        let answer = FyreRouteResponse.file(Kind.image.file(), headers: headers)
        let server = FileServer()
        var loading: [FyreNodeID] = []
        var isLoading = false
        let registry = FyreElementRegistry.standard()
        registry.registerView("Loading") { node in
            SwiftUI.Text("Loading")
                .onAppear { (loading, isLoading) = (loading + [node.id], true) }
                .onDisappear { isLoading = false }
        }
        let host = ProgrammaticMockHost()
        server.serve(host)
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: first)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
        func open(_ page: Int, image id: FyreNodeID) {
            let url = URL(string: "https://app.example/\(page)")!
            let image = FyreSubtreeNode(id: id, kind: .element, tagName: "AsyncImage", attributes: ["src": "photo.png"], children: [
                FyreSubtreeNode(id: id + 1, kind: .element, tagName: "Loading", attributes: ["template": "phase.empty"]),
            ])
            host.emitOps(tabID: session.id, ops: [.resetDocument(FyreDocument(url: url, root: image))])
            host.emitNavigation(FyreNavigationEvent(
                tabID: session.id, kind: .committed, url: url, entryIndex: page, entryKey: "\(page)"
            ))
        }

        open(0, image: 1)
        #expect(await waitUntil { server.requests == [photo] && loading == [2] })
        server.answer(answer, at: photo)
        // The next page comes in place, so a placeholder that is still on the screen would stay there for it.
        #expect(await waitUntil { engine.imageLoader.cachedEntryCount == 1 && !isLoading })
        server.hold(photo)
        open(isReload ? 0 : 1, image: 3)
        // On a busy Mac, the request can be at the server before the placeholder is on the screen.
        let placeholders: [FyreNodeID] = headers["Cache-Control"] == nil ? [2] : [2, 4]
        #expect(await waitUntil { server.requests.count == 2 && loading.count == placeholders.count })
        server.answer(answer, at: photo)
        #expect(await waitUntil { engine.imageLoader.inFlightRequestCount == 0 })
        #expect(loading == placeholders)
        window.close()
        await engine.shutdown()
    }

    @Test("A covered page keeps its images, and asks for none in the name of the page above it")
    func imagesOfCoveredPage() async throws {
        let addresses = ["https://app.example/first.png", "https://shop.example/second.png", "https://app.example/last.png"]
        let server = FileServer(files: Dictionary(uniqueKeysWithValues: addresses.map { ($0, Kind.image.file()) }))
        let host = LocalVMLMockHost()
        for page in ["first", "second"] {
            host.registerRoute("/\(page)", vml: "<NavigationStack><VStack><AsyncImage src='\(page).png'/></VStack></NavigationStack>")
        }
        server.serve(host)
        let engine = FyreEngine(host: host)
        engine.additionalSites = ["https://shop.example"]
        let session = try await engine.openTab(url: first)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
        #expect(await waitUntil { engine.imageLoader.cachedEntryCount == 1 })
        // Then only a view that stays still has the image.
        engine.imageLoader.clearCache()
        session.navigate(to: second, presentationHint: .push)
        #expect(await waitUntil { engine.imageLoader.cachedEntryCount == 1 && session.navigation.activeURL == second })
        session.goBack()
        #expect(await waitUntil { session.navigation.activeURL == first && session.pageURL == first })

        // This request comes after all that the pages have made before.
        let stack = try #require(session.store.navigationContainers.first?.children.first)
        host.emitOps(tabID: session.id, ops: [.insertSubtree(parentID: stack.id, previousSiblingID: nil, node: FyreSubtreeNode(
            id: try #require(host.allocateNodeID(in: session.id)), kind: .element, tagName: "AsyncImage", attributes: ["src": "last.png"]
        ))])
        #expect(await waitUntil { server.requests.last == addresses.last })
        #expect(server.requests == addresses)
        window.close()
        await engine.shutdown()
    }
    #endif
}

/// Which fonts a page can use, and which names Core Text knows them by.
@Suite("Fonts of different sites", .oneAtATime)
@MainActor
struct FontsOfSitesTests {
    private let first = URL(string: "https://app.example/first")!
    private let second = URL(string: "https://shop.example/second")!
    /// All pages are in this tab.
    private let session: FyreTabSession

    init() async throws { session = try await FyreEngine(host: ProgrammaticMockHost()).openTab() }

    /// A font that a page names, and whose file is there at once.
    private func font(_ family: String = "Brand", _ weight: FyreFontWeight = .regular, file: Data) -> FyreFontFacePayload {
        FyreFontFacePayload(tabID: 1, descriptor: FyreFontFaceDescriptor(family: family, weight: weight), data: file)
    }

    /// Registers a font of the app itself.
    private func register(_ file: Data, _ weight: FyreFontWeight = .regular, in registry: FyreFontRegistry) throws {
        registry.bindAlias(for: FyreFontFaceDescriptor(family: "Brand", weight: weight), registered: try registry.registerFont(data: file))
    }

    /// A page that has loaded these fonts one after the other.
    private func load(_ fonts: [FyreFontFacePayload], on page: URL, in registry: FyreFontRegistry) async -> FyrePageFonts {
        let result = FyrePageFonts(registry, in: session)
        for font in fonts {
            result.receive(font, for: page)
            let (family, weight) = (font.descriptor.family, font.descriptor.weight)
            #expect(await waitUntil { result.resolveCustomFont(family: family, weight: weight).matchedWeight })
        }
        return result
    }

    /// How wide `A` is on a page, in thousandths of the size of the font.
    private func width(of family: String, on page: FyrePageFonts) -> Double {
        BoxFont.width(ofFontNamed: page.resolveCustomFont(family: family).coreTextName)
    }

    /// `Verdana` is also the name of a font of the system.
    @Test("Only the page itself can use a font that it has loaded, whatever the font is called", arguments: ["Qeorgia", "Verdana"])
    func fontOfOnePage(name: String) async throws {
        let withoutFont = width(of: name, on: FyrePageFonts(FyreFontRegistry()))
        let registry = FyreFontRegistry()
        let page = await load([font(file: BoxFont.file(named: name))], on: first, in: registry)
        let otherPage = FyrePageFonts(registry)
        for family in ["Brand", "brand", name] {
            #expect(width(of: family, on: page) == 2000)
            #expect(width(of: family, on: otherPage) < 1000)
            #expect(!registry.isRegistered(familyName: family))
        }
        #expect(width(of: name, on: otherPage) == withoutFont)
    }

    @Test("Two sites can have different fonts with the same names")
    func sameNames() async throws {
        let registry = FyreFontRegistry()
        let pages = [
            await load([font(file: BoxFont.file())], on: first, in: registry),
            await load([font(file: BoxFont.file(width: 500))], on: second, in: registry),
        ]
        for family in ["Brand", "Qeorgia"] {
            #expect(pages.map { width(of: family, on: $0) } == [2000, 500])
        }
    }

    @Test("The app holds a font once for each site, also if it has several addresses there")
    func sharedFont() async throws {
        let server = FileServer(files: ["https://cdn.example/1.ttf": BoxFont.file(), "https://cdn.example/2.ttf": BoxFont.file()])
        let host = ProgrammaticMockHost()
        server.serve(host)
        let engine = FyreEngine(host: host)
        let registry = FyreFontRegistry()
        func load(_ name: String, on page: String) async throws -> FyreFontFile {
            let descriptor = FyreFontFaceDescriptor(family: name, sourceURL: URL(string: "https://cdn.example/\(name).ttf"))
            let font = FyreFontFacePayload(tabID: 1, descriptor: descriptor)
            return try await registry.loadFile(for: font, on: .page("https://\(page).example/", of: engine))
        }
        let files = [try await load("1", on: "app"), try await load("2", on: "app"), try await load("1", on: "shop")]
        #expect(files[0].font == files[1].font)
        #expect(files[0].font != files[2].font)
        #expect(registry.registeredFontCount == 2)
        #expect(server.requests.count == 3)
    }

    @Test("`bold()` around a text finds the bold file of the page, and never the one of another site")
    func boldFile() async throws {
        /// How wide SwiftUI draws a bold A.
        func width(on page: FyrePageFonts) -> Int? {
            let name = page.resolveCustomFont(family: "Brand").coreTextName
            return ImageRenderer(content: SwiftUI.HStack {
                SwiftUI.Text("A").font(.custom(name, fixedSize: 20))
            }.bold()).cgImage?.width
        }
        let registry = FyreFontRegistry()
        let otherSite = await load([font(file: BoxFont.file(width: 500))], on: second, in: registry)
        let page = await load([
            font(file: BoxFont.file(width: 1000)), font("Brand", .bold, file: BoxFont.file(isBold: true)),
        ], on: first, in: registry)
        #expect(width(on: page) == 40)
        #expect(width(on: otherSite) == 10)
    }

    /// A site can also have a new version of a font while the app runs.
    @Test("A page can load different files with the same names")
    func sameNamesOnOnePage() async throws {
        let versions = [("Old", 2000), ("New", 500)] as [(String, UInt16)]
        let page = await load(versions.flatMap { family, width in
            [
                font(family, file: BoxFont.file(width: width)),
                font(family, .bold, file: BoxFont.file(width: width, isBold: true)),
            ]
        }, on: first, in: FyreFontRegistry())
        func widths(of family: String) -> [Int?] {
            let names = [FyreFontWeight.regular, .bold].map {
                page.resolveCustomFont(family: family, weight: $0).coreTextName
            }
            return (names.map { SwiftUI.Text("A").font(.custom($0, fixedSize: 20)) }
                + [SwiftUI.Text("A").font(.custom(names[0], fixedSize: 20)).bold()])
                .map { ImageRenderer(content: $0).cgImage?.width }
        }
        for (family, width) in versions {
            #expect(widths(of: family) == Array(repeating: Int(width) / 50, count: 3), "\(family)")
        }
    }

    @Test("A font of the app is there for every page, unless the page has one of the same name")
    func fontOfApp() async throws {
        let registry = FyreFontRegistry()
        try register(BoxFont.file(width: 1500), in: registry)
        for family in ["Brand", "Qeorgia"] {
            #expect(width(of: family, on: FyrePageFonts(registry)) == 1500)
            #expect(registry.isRegistered(familyName: family))
        }
        let page = FyrePageFonts(registry, in: session)
        page.receive(font(file: BoxFont.file()), for: first)
        #expect(await waitUntil { width(of: "Brand", on: page) == 2000 })
        #expect(width(of: "Brand", on: FyrePageFonts(registry)) == 1500)
    }

    @Test("A bold stack finds the bold font of the app, whatever the file says about itself", arguments: [
        BoxFont.file(named: "Boxbold", isBold: true), BoxFont.file(named: "Boxthin"),
    ])
    func boldFontOfApp(bold: Data) throws {
        let registry = FyreFontRegistry()
        defer { registry.unregisterAll() }
        try register(BoxFont.file(named: "Boxthin", width: 1000), in: registry)
        try register(bold, .bold, in: registry)
        let text = SwiftUI.Text("A").font(.custom(registry.resolveCustomFont(family: "Brand").coreTextName, fixedSize: 20))
        #expect([false, true].map { ImageRenderer(content: SwiftUI.HStack { text }.bold($0)).cgImage?.width } == [20, 40])
    }

    @Test("When the app has a new version of its font, a text gets that, also with the same names in the file")
    func newVersionOfFontOfApp() throws {
        let registry = FyreFontRegistry()
        defer { registry.unregisterAll() }
        var names: [String] = []
        // The same version again changes nothing.
        for width in [1000, 500, 500] as [UInt16] {
            try register(BoxFont.file(width: width), in: registry)
            #expect(self.width(of: "Brand", on: FyrePageFonts(registry)) == Double(width))
            names.append(registry.resolveCustomFont(family: "Brand").coreTextName)
        }
        #expect(names[0] != names[1])
        #expect(names[1] == names[2])
    }

    @Test("The files of an app that has ended go away, and those of a running one stay")
    func filesOfEndedApps() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "dev.fyre.crane.fonts")
        // No process has a number that large.
        let ended = folder.appending(path: "99999999-\(UUID().uuidString)")
        let running = folder.appending(path: "\(getpid())-\(UUID().uuidString)")
        for folder in [ended, running] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: running) }
        let font = try FyreFontRegistry().registerFont(data: BoxFont.file())
        #expect(!FileManager.default.fileExists(atPath: ended.path))
        #expect(FileManager.default.fileExists(atPath: running.path))
        #expect(font.fileURL.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == folder.lastPathComponent)
    }

    #if os(macOS)
    @Test("A tab loads the fonts of a page for that page, and draws them only there")
    func fontsOfTab() async throws {
        let host = LocalVMLMockHost()
        for (path, font) in [("/first", "a"), ("/second", "b")] {
            host.registerRoute(path, vml: """
            <vml>
                <head><style>@font-face { font-family: "\(font)"; src: url("https://cdn.example/\(font).ttf"); }</style></head>
                <body><HStack spacing="0">
                    <Text style='font(.custom("a", size: 20))'>A</Text>
                    <HStack style='font(.custom("b", size: 20))'><Text>A</Text></HStack>
                </HStack></body>
            </vml>
            """)
        }
        let addresses = ["https://cdn.example/a.ttf", "https://cdn.example/b.ttf"]
        let server = FileServer(files: [addresses[0]: BoxFont.file(), addresses[1]: BoxFont.file()])
        server.serve(host)
        let engine = FyreEngine(host: host)
        engine.additionalSites = ["https://shop.example"]
        let session = try await engine.openTab(url: first)
        for (page, font) in [(first, "a"), (second, "b")] {
            if page != first { session.navigate(to: page) }
            #expect(await waitUntil { session.pageFiles.fonts?.resolveCustomFont(family: font).matchedAlias == true })
            let root = try #require(session.store.root)
            let width = NSHostingView(rootView: NodeView(node: root).fyreSessionEnvironment(session)).fittingSize.width
            // One letter is 40 points wide. The other one has the font of the system.
            #expect(width > 45 && width < 70)
        }
        #expect(server.requests == addresses)
        await engine.shutdown()
    }

    @Test("The text of a covered page keeps the font of its page")
    func fontOfCoveredPage() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/first", vml: """
        <vml>
            <head><style>@font-face { font-family: "Brand"; src: url("https://cdn.example/font.ttf"); }</style></head>
            <body><NavigationStack>
                <HStack spacing="0" style='font(.custom("Brand", size: 20))'>
                    <Text>A</Text>
                    <Text style='font(.custom("Brand", size: 20))'>A</Text>
                </HStack>
            </NavigationStack></body>
        </vml>
        """)
        host.registerRoute("/second", vml: "<NavigationStack><Text>Second</Text></NavigationStack>")
        let server = FileServer(files: ["https://cdn.example/font.ttf": BoxFont.file()])
        server.serve(host)
        let engine = FyreEngine(host: host)
        engine.additionalSites = ["https://shop.example"]
        let session = try await engine.openTab(url: first)
        #expect(await waitUntil { session.pageFiles.fonts?.resolveCustomFont(family: "Brand").matchedAlias == true })
        let text = try #require(session.store.navigationContainers.first?.children.first { $0.tagName == "HStack" })
        // The next page of the same site has a font with the same name. The one of the other site has none.
        for page in [URL(string: "https://app.example/first?page=2")!, second] {
            session.navigate(to: page, presentationHint: .push)
            #expect(await waitUntil { session.navigation.activeURL == page && session.pageURL == page })
            let view = NodeView(node: text).fyreSessionEnvironment(session)
            // Each letter is 40 points wide.
            #expect(NSHostingView(rootView: view).fittingSize.width == 80)
        }
        #expect(session.pageURL(of: text) == first)
        await engine.shutdown()
    }

    @Test("The file of a font gets its ending from its first bytes, not from its address", arguments: [
        ("STIXGeneral.otf", "ttf"), ("Rockwell.ttc", "otf"), ("Arial.ttf", "otf"),
    ])
    func endings(file: String, wrongEnding: String) async throws {
        let font = try Data(contentsOf: URL(filePath: "/System/Library/Fonts/Supplemental/\(file)"))
        let address = "https://cdn.example/font.\(wrongEnding)"
        let host = ProgrammaticMockHost()
        let server = FileServer(files: [address: font])
        server.serve(host)
        let engine = FyreEngine(host: host)
        let registry = FyreFontRegistry()
        defer { registry.unregisterAll() }
        let descriptor = FyreFontFaceDescriptor(family: "Brand", sourceURL: URL(string: address))
        func load(_ data: Data? = nil, on page: String) async throws -> URL {
            let font = FyreFontFacePayload(tabID: 1, descriptor: descriptor, data: data)
            return try await registry.loadFile(for: font, on: .page("https://\(page).example/", of: engine)).font.fileURL
        }

        // The pages belong to different sites, so each of them has a file of its own, and so does the app.
        let files = [try await load(on: "app"), try await load(font, on: "shop"), try registry.registerFont(data: font).fileURL]
        #expect(files.map(\.pathExtension) == Array(repeating: URL(filePath: file).pathExtension, count: 3))
    }

    @Test("With other names, a font looks the same", arguments: [
        "Arial.ttf", "STIXGeneral.otf", "STIXTwoText.ttf", "KefaIII.ttf", "Rockwell.ttc",
    ])
    func otherNames(file: String) throws {
        // Before macOS 26, the system does not have this font.
        if #unavailable(macOS 26), file == "KefaIII.ttf" { return }
        let font = try Data(contentsOf: URL(filePath: "/System/Library/Fonts/Supplemental/\(file)"))
        let marked = try #require(FyreFontNames.adding("Kram", to: font))
        let faces = try [font, FyreFontNames.replacing("Kram", with: "Mark", in: marked)].map { data in
            let descriptors = try #require(CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor])
            return descriptors.map { CTFontCreateWithFontDescriptor($0, 20, nil) }
        }
        #expect(!faces[0].isEmpty)
        #expect(faces[1].map { CTFontCopyPostScriptName($0) as String } == faces[0].map { "Mark\(CTFontCopyPostScriptName($0))" })
        #expect(faces[1].map { CTFontCopyFamilyName($0) as String } == faces[0].map { "Mark\(CTFontCopyFamilyName($0))" })
        #expect(faces[1].map { CTFontCopyFullName($0) as String } == faces[0].map { "Mark\(CTFontCopyFullName($0))" })
        // Core Text knows by the name of this one how bold it is.
        if file != "KefaIII.ttf" {
            #expect(faces[1].map { CTFontCopyTraits($0) as NSDictionary } == faces[0].map { CTFontCopyTraits($0) as NSDictionary })
        }
        #expect(faces[1].map { CTFontGetBoundingBox($0) } == faces[0].map { CTFontGetBoundingBox($0) })
    }

    @Test("With another weight and slant, a font looks the same", arguments: [
        "Arial.ttf", "Arial Narrow Bold Italic.ttf", "Impact.ttf", "STIXGeneral.otf", "STIXGeneralBol.otf",
    ])
    func otherFace(file: String) throws {
        let data = try Data(contentsOf: URL(filePath: "/System/Library/Fonts/Supplemental/\(file)"))
        func font(_ data: Data) throws -> CTFont {
            CTFontCreateWithFontDescriptor(try #require(CTFontManagerCreateFontDescriptorFromData(data as CFData)), 20, nil)
        }
        let old = try font(data)
        for (weight, style) in [(.regular, .normal), (.bold, .normal), (.regular, .italic)] as [(FyreFontWeight, FyreFontStyle)] {
            let face = FyreFontFace(weight: weight, style: style)
            let new = try font(try #require(FyreFontNames.renaming(data, to: "Copy-Name", in: "Copy", as: face)))
            #expect(CTFontCopyPostScriptName(new) as String == "Copy-Name")
            #expect(CTFontCopyFamilyName(new) as String == "Copy")
            let traits = CTFontGetSymbolicTraits(new)
            #expect(traits.contains(.traitBold) == (weight == .bold))
            #expect(traits.contains(.traitItalic) == (style == .italic))
            #expect(CTFontGetBoundingBox(new) == CTFontGetBoundingBox(old))
            #expect([CTFontGetAscent, CTFontGetDescent, CTFontGetLeading].allSatisfy { $0(new) == $0(old) })
        }
    }

    @Test("In another family, the fonts of a file keep their own names", arguments: ["STIXTwoText.ttf", "Rockwell.ttc"])
    func otherFamily(file: String) throws {
        let data = try Data(contentsOf: URL(filePath: "/System/Library/Fonts/Supplemental/\(file)"))
        let moved = try #require(FyreFontNames.moving(data, to: "Other"))
        let fonts = try [data, moved].map { data in
            let descriptors = try #require(CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor])
            return descriptors.map { CTFontCreateWithFontDescriptor($0, 20, nil) }
        }
        #expect(fonts[0].count > 1)
        #expect(fonts[1].map { CTFontCopyPostScriptName($0) as String } == fonts[0].map { CTFontCopyPostScriptName($0) as String })
        #expect(fonts[1].map { CTFontCopyFamilyName($0) as String } == fonts[0].map { _ in "Other" })
        #expect(fonts[1].map { CTFontCopyTraits($0) as NSDictionary } == fonts[0].map { CTFontCopyTraits($0) as NSDictionary })
    }

    @Test("In a file with several fonts, only the weight and the slant count, and not the names", arguments: [
        ("NotoSansSyriac-Regular.ttf", ["NotoSansSyriac-Regular", "NotoSansSyriac-Regular_Bold", "NotoSansSyriac-Regular"]),
        ("Rockwell.ttc", ["Rockwell-Regular", "Rockwell-Bold", "Rockwell-Italic"]),
        // This one also has wide and narrow fonts, but Core Text says the same width for all.
        ("Skia.ttf", ["Skia-Regular", "Skia-Regular_Bold", "Skia-Regular"]),
    ])
    func fontsInFile(file: String, names: [String]) async throws {
        let registry = FyreFontRegistry()
        let data = try Data(contentsOf: URL(filePath: "/System/Library/Fonts/Supplemental/\(file)"))
        let loaded = try await registry.loadFile(for: font(file: data), on: .page())
        #expect(loaded.font.members.count > 3)
        let faces = [(.regular, .normal), (.bold, .normal), (.regular, .italic)] as [(FyreFontWeight, FyreFontStyle)]
        let entries = faces.map { FyreFontRegistry.entry(for: FyreFontFace(weight: $0, style: $1), in: loaded, among: []) }
        #expect(entries.map { $0?.postScriptName } == names.map { loaded.font.mark + $0 })
    }

    @Test("An invisible copy of a font takes the same space, and shows nothing", arguments: [
        "Arial.ttf", "STIXGeneral.otf", "STIXTwoText.ttf", "Rockwell.ttc",
    ])
    func invisibleCopy(file: String) throws {
        let data = try Data(contentsOf: URL(filePath: "/System/Library/Fonts/Supplemental/\(file)"))
        let descriptors = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor]
        let font = CTFontCreateWithFontDescriptor(try #require(descriptors?.first), 20, nil)
        let bold = FyreFontFace(weight: .bold, style: .normal)
        let copiedFile = FyreInvisibleFont.file(like: font, named: "Copy-Bold", in: "Copy", as: bold)
        let descriptor = CTFontManagerCreateFontDescriptorFromData(try #require(copiedFile) as CFData)
        let copy = CTFontCreateWithFontDescriptor(try #require(descriptor), 20, nil)
        #expect(CTFontCopyPostScriptName(copy) as String == "Copy-Bold")
        #expect(CTFontCopyFamilyName(copy) as String == "Copy")
        #expect(CTFontGetSymbolicTraits(copy).contains(.traitBold))

        func line(_ text: String, _ font: CTFont) -> CTLine {
            let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font]
            return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        }
        for text in ["Orders", "Total: 12,345.67", "AV fi To", "é"] {
            let sizes = [font, copy].map { font in
                var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
                let width = CTLineGetTypographicBounds(line(text, font), &ascent, &descent, &leading)
                return [CGFloat(width), ascent, descent, leading]
            }
            #expect(zip(sizes[0], sizes[1]).allSatisfy { abs($0 - $1) < 0.01 }, "\(text): \(sizes)")
            #expect(!CTLineGetBoundsWithOptions(line(text, font), .useGlyphPathBounds).isEmpty)
            #expect(CTLineGetBoundsWithOptions(line(text, copy), .useGlyphPathBounds).isEmpty, "\(text)")
        }
    }
    #endif

    @Test("A font cannot fill the memory with its names")
    func countlessNames() throws {
        var font = BoxFont.file()
        let table = try #require(font.firstRange(of: Data("name".utf8)))
        font.replaceSubrange((table.upperBound + 4)..<(table.upperBound + 8), with: [0, 0, 2, 0x70])
        #expect(font.count == 0x270)
        // A thousand times the same 60,000 bytes.
        font += [0, 0, 3, 0xE8, 0x2E, 0xE6]
        for _ in 1...1000 { font += [0, 3, 0, 1, 4, 9, 0, 1, 0xEA, 0x60, 0, 0] }
        font += Data(count: 60_000)
        #expect(FyreFontNames.adding("Mark", to: font) == nil)
    }

    @Test("An invisible copy of a font cannot fill the memory")
    func largeTable() throws {
        var file = BoxFont.file()
        let table = try #require(file.firstRange(of: Data("hmtx".utf8)))
        // This table has 5,000,000 bytes, and others could be at the same place.
        file.replaceSubrange((table.upperBound + 8)..<(table.upperBound + 12), with: [0, 0x4C, 0x4B, 0x40])
        file += Data(count: 5_000_000)
        let descriptor = try #require(CTFontManagerCreateFontDescriptorFromData(file as CFData))
        let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
        let bold = FyreFontFace(weight: .bold, style: .normal)
        #expect(FyreInvisibleFont.file(like: font, named: "Copy", in: "Copy", as: bold) == nil)
    }

    @Test("A damaged font does no harm")
    func damagedFonts() {
        let face = FyreFontFace(weight: .bold, style: .italic)
        func change(_ font: Data) -> Bool {
            [
                FyreFontNames.adding("Mark", to: font), FyreFontNames.moving(font, to: "Mark"),
                FyreFontNames.renaming(font, to: "Mark", in: "Mark", as: face),
            ].allSatisfy { $0 != nil }
        }
        let font = BoxFont.file()
        #expect(change(font))
        for index in font.indices {
            _ = change(font.prefix(index))
            for value in [0, 1, 0x7F, 0xFF] as [UInt8] {
                var damaged = font
                damaged[index] = value
                _ = change(damaged)
                if let descriptor = CTFontManagerCreateFontDescriptorFromData(damaged as CFData) {
                    let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
                    _ = FyreInvisibleFont.file(like: font, named: "Mark", in: "Mark", as: face)
                }
                // The same as the first font of a collection.
                _ = change(Data("ttcf".utf8) + [0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 16] + damaged)
            }
        }
    }
}
