import CoreText
import Foundation
import Network
import SwiftUI
import Synchronization
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// What images, fonts and models do on the network, with a real connection.
@Suite("Downloads", .oneAtATime)
@MainActor
struct DownloadTests {
    enum Kind: CaseIterable {
        case image, font, model

        /// With `names`, these are the only servers in the world.
        func download(from url: URL, for page: URL?, names: [String: [String]]? = nil) async throws {
            let lookup = names.map { names in FyreNameLookup { names[$0] ?? [] } } ?? .system
            switch self {
            case .image:
                _ = try await FyreDefaultImageFetcher(configuration: .fyreDownloads, names: lookup)
                    .fetchImageData(from: url, for: page, maxBytes: 100)
            case .font:
                _ = try await FyreDefaultFontFetcher(configuration: .fyreDownloads, names: lookup)
                    .fetchFontData(from: url, for: page, maxBytes: 100)
            case .model:
                let fetcher = FyreDefaultImageFetcher(configuration: .fyreModelDownloads, names: lookup)
                _ = try await FyreModelLoader(fetcher: fetcher).loadModel(from: url, for: page)
            }
        }

        /// The error that says that a page may not load from an address.
        var refusal: String {
            switch self {
            case .image, .model: "\(FyreImageLoadError.refusedAddress)"
            case .font: "\(FyreFontRegistrationError.refusedAddress)"
            }
        }
    }

    @Test("A download sends no cookie of the app, and keeps none for later", arguments: Kind.allCases)
    func sharesNoCookies(kind: Kind) async throws {
        let server = try await LocalServer(headers: ["Set-Cookie: tracking=1; Path=/"])
        defer { server.stop() }
        let cookie = try #require(HTTPCookie(properties: [
            .name: "session", .value: "secret", .domain: "127.0.0.1", .path: "/",
        ]))
        HTTPCookieStorage.shared.setCookie(cookie)
        defer { HTTPCookieStorage.shared.deleteCookie(cookie) }

        try await kind.download(from: server.url.appending(path: "first"), for: server.url)
        try await kind.download(from: server.url.appending(path: "second"), for: server.url)

        #expect(server.requests.count == 2)
        #expect(server.requests.filter { $0.lowercased().contains("cookie:") } == [])
        #expect(HTTPCookieStorage.shared.cookies(for: server.url)?.map(\.name) == ["session"])
    }

    @Test("A download follows a redirect only to an address that is allowed, too", arguments: Kind.allCases)
    func checksRedirects(kind: Kind) async throws {
        let target = try await LocalServer()
        defer { target.stop() }
        let server = try await LocalServer(redirects: [
            "/moved": "/other",
            // Here, the same server has another name. A page could reach any device in the network of the user this way.
            "/away": "http://localhost:\(target.url.port ?? 0)/",
            "/twice": "/away",
            "/file": "file:///etc/hosts",
            "/data": "data:image/png;base64,AA==",
            "/router": "https://router.example/reboot.png",
        ])
        defer { server.stop() }
        let names = ["router.example": ["192.168.1.1"]]

        try await kind.download(from: server.url.appending(path: "moved"), for: server.url, names: names)
        #expect(server.paths == ["/moved", "/other"])
        for path in ["away", "twice", "data", "router"] {
            let error = await #expect(throws: (any Error).self, "\(path)") {
                try await kind.download(from: server.url.appending(path: path), for: server.url, names: names)
            }
            #expect(error.map { "\($0)" } == kind.refusal, "\(path)")
        }
        // The system already refuses this one by itself.
        await #expect(throws: (any Error).self) {
            try await kind.download(from: server.url.appending(path: "file"), for: server.url, names: names)
        }
        #expect(target.paths == [])
    }

    @Test("A page loads nothing from a server whose name leads into the network of the user", arguments: Kind.allCases, [
        ["192.168.1.1"], ["203.0.113.7", "10.0.0.1"], ["127.0.0.1"], ["::1"], ["fd00::1"], ["fe80::1%en0"],
        ["::ffff:192.168.1.1"],
    ])
    func checksNames(kind: Kind, addresses: [String]) async throws {
        let url = try #require(URL(string: "https://router.example/reboot.png"))
        for page in [URL(string: "https://app.example/"), nil] {
            let error = await #expect(throws: (any Error).self) {
                try await kind.download(from: url, for: page, names: ["router.example": addresses])
            }
            #expect(error.map { "\($0)" } == kind.refusal)
        }
    }

    @Test("A page loads from its own server, and from one on the Internet", arguments: Kind.allCases)
    func allowsNames(kind: Kind) async throws {
        let server = try await LocalServer()
        defer { server.stop() }
        try await kind.download(from: server.url, for: server.url, names: ["127.0.0.1": ["127.0.0.1"]])
        // Nothing can stand in for a real server on the Internet, so this one only says that it is there.
        let page = URL(string: "https://app.example/")
        try await kind.download(from: server.url, for: page, names: ["127.0.0.1": ["203.0.113.7", "2001:db8::7"]])
        // A proxy can know a name that the system does not.
        try await kind.download(from: server.url, for: page, names: [:])
        #expect(server.paths.count == 3)
    }

    /// A company often has its pages on one server and its images on another, both in its own network.
    @Test("A page from the network of the user loads from there, too", arguments: Kind.allCases, [
        (["10.0.0.5"], ["10.0.0.9"], true), (["fd00::5"], ["192.168.1.9"], true), (["127.0.0.1"], ["10.0.0.9"], true),
        (["127.0.0.1"], ["::1"], true), (["10.0.0.5"], ["127.0.0.1"], false), (["10.0.0.5", "203.0.113.7"], ["10.0.0.9"], false),
        ([], ["10.0.0.9"], false),
    ])
    func allowsNamesInCompany(kind: Kind, _ addresses: (page: [String], server: [String], isAllowed: Bool)) async throws {
        let server = try await LocalServer()
        defer { server.stop() }
        let page = URL(string: "https://app.example/")
        try? await kind.download(
            from: server.url, for: page, names: ["app.example": addresses.page, "127.0.0.1": addresses.server]
        )
        #expect(server.paths.count == (addresses.isAllowed ? 1 : 0))
    }

    @Test("The file of a model is there for as long as somebody shows it, and only its ending comes from the address", arguments: [
        ("chair.usdz", "usdz"), ("Chair.REALITY?v=2", "reality"), ("chair", "usdz"), ("chair.usdz/..%2Fchair.html", "usdz"),
    ])
    func modelFile(address: String, ending: String) async throws {
        let server = try await LocalServer()
        defer { server.stop() }
        let url = try #require(URL(string: server.url.absoluteString + "/" + address))
        let loader = FyreModelLoader()
        var models = [
            try await loader.loadModel(from: url, for: server.url), try await loader.loadModel(from: url, for: server.url),
        ]
        let file = models[0].file
        #expect(models[1].file == file)
        #expect(server.paths.count == 1)
        #expect(file.pathExtension == ending)
        #expect(UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil)
        #expect(try String(contentsOf: file, encoding: .utf8) == "OK")

        models.removeLast()
        #expect(FileManager.default.fileExists(atPath: file.path))
        models.removeLast()
        #expect(await waitUntil { !FileManager.default.fileExists(atPath: file.path) })
        #expect(try await loader.loadModel(from: url, for: server.url).file != file)
        #expect(server.paths.count == 2)
    }

    @Test("The download of a model ends when nobody waits for it any more")
    func modelNobodyWaitsFor() async throws {
        let fetcher = SlowFetcher()
        let loader = FyreModelLoader(fetcher: fetcher)
        let url = try #require(URL(string: "https://app.example/chair.usdz"))
        let waiting = (1...2).map { _ in Task { try await loader.loadModel(from: url, for: nil) } }
        #expect(await waitUntil { fetcher.limits == [FyreModelLoader.maxBytes] })
        waiting[0].cancel()
        _ = await waiting[0].result
        #expect(!fetcher.isCancelled)
        waiting[1].cancel()
        #expect(await waitUntil { fetcher.isCancelled })
    }

    @Test("Each page asks for a model once, and keeps the one of the page before if its file is the same or nobody answers")
    func modelOfNextPage() async throws {
        let address = "https://app.example/chair.usdz"
        let url = try #require(URL(string: address))
        let page = URL(string: "https://app.example/")
        let server = FileServer(files: [address: Data("Chair".utf8)])
        let loader = FyreModelLoader(fetcher: server)
        let model = try await loader.loadModel(from: url, for: page)

        for count in 2...3 {
            let start = ContinuousClock.now
            #expect(try await loader.loadModel(from: url, for: page, since: start) === model)
            #expect(try await loader.loadModel(from: url, for: page, since: start) === model)
            #expect(server.requests.count == count)
        }

        server.fail(with: FyreImageLoadError.transportFailed("No connection"), at: address)
        let start = ContinuousClock.now
        await #expect(throws: FyreImageLoadError.transportFailed("No connection")) {
            try await loader.loadModel(from: url, for: page, since: start)
        }
        #expect(loader.modelInUse(from: url, for: page) === model)
        #expect(try await loader.loadModel(from: url, for: page, since: start) === model)
        #expect(server.requests.count == 4)
    }

    @Test("Until the server has answered, a page has the model of the page before, and then the new one or none")
    func changedModel() async throws {
        let address = "https://app.example/chair.usdz"
        let url = try #require(URL(string: address))
        let page = URL(string: "https://app.example/")
        let server = FileServer(files: [address: Data("Chair".utf8)])
        let loader = FyreModelLoader(fetcher: server)
        let model = try await loader.loadModel(from: url, for: page)

        server.hold(address)
        let loading = Task { try await loader.loadModel(from: url, for: page, since: .now) }
        #expect(await waitUntil { server.requests.count == 2 })
        #expect(loader.modelInUse(from: url, for: page) === model)
        server.deliver(Data("Table".utf8), at: address)
        let newModel = try await loading.value
        #expect(loader.modelInUse(from: url, for: page) === newModel)
        #expect(try String(contentsOf: newModel.file, encoding: .utf8) == "Table")
        #expect(try String(contentsOf: model.file, encoding: .utf8) == "Chair")

        server.fail(with: FyreImageLoadError.invalidHTTPStatus(404), at: address)
        await #expect(throws: FyreImageLoadError.invalidHTTPStatus(404)) {
            try await loader.loadModel(from: url, for: page, since: .now)
        }
        #expect(loader.modelInUse(from: url, for: page) == nil)
        withExtendedLifetime((model, newModel)) {}
    }

    @Test("All images from one server share a question about its name")
    func asksOnce() async {
        let questions = Mutex(0)
        let (answer, answering) = AsyncStream<Never>.makeStream()
        let names = FyreNameLookup { _ in
            questions.withLock { $0 += 1 }
            for await _ in answer {}
            return ["203.0.113.7"]
        }
        var waiting = 0
        let images = (1...100).map { _ in
            Task {
                waiting += 1
                return await names.addresses(of: "cdn.example")
            }
        }
        #expect(await waitUntil { waiting == 100 })
        answering.finish()
        for image in images { #expect(await image.value == ["203.0.113.7"]) }
        #expect(questions.withLock(\.self) == 1)
    }

    @Test("The system says where a name leads")
    func asksTheSystem() async {
        #expect(await FyreNameLookup.system.addresses(of: "localhost").contains("127.0.0.1"))
        #expect(await FyreNameLookup.system.addresses(of: "192.168.1.1") == ["192.168.1.1"])
    }
}

/// What a page gets of the files that pages of other sites have loaded.
@Suite("Downloads of different sites", .oneAtATime)
@MainActor
struct DownloadsOfSitesTests {
    enum Kind: CaseIterable {
        case image, font, model

        /// A file that the loader accepts.
        var file: Data {
            switch self {
            case .image, .model: Self.pixel
            case .font: BoxFont.file()
            }
        }

        private static let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
    }

    /// One loader that all pages of an app share.
    @MainActor
    private final class Loader {
        private let load: @MainActor (URL, URL) async throws -> Any
        private var files: [Any] = []

        init(
            of kind: Kind,
            images: any FyreImageResourceFetcher = FyreDefaultImageFetcher(),
            fonts: any FyreFontResourceFetcher = FyreDefaultFontFetcher()
        ) {
            switch kind {
            case .image:
                let loader = FyreImageLoader(fetcher: images)
                load = { try await loader.loadImage(from: $0, for: $1) }
            case .font:
                let registry = FyreFontRegistry(fetcher: fonts)
                load = { url, page in
                    let font = FyreFontFaceDescriptor(family: "Brand", sourceURL: url)
                    return try await registry.loadFile(for: FyreFontFacePayload(tabID: 1, descriptor: font), on: page)
                }
            case .model:
                let loader = FyreModelLoader(fetcher: images)
                load = { try await loader.loadModel(from: $0, for: $1) }
            }
        }

        /// The page keeps showing the file.
        func show(_ url: URL, on page: URL) async throws {
            files.append(try await load(url, page))
        }
    }

    @Test("Each site asks the server itself, and the pages of one site ask once", arguments: Kind.allCases)
    func asksForEachSite(kind: Kind) async throws {
        let server = try await LocalServer(headers: ["Cache-Control: max-age=3600"], body: kind.file)
        defer { server.stop() }
        let loader = Loader(of: kind)
        // All of them come from the host of the server, so they may load from there.
        let sites = ["http://127.0.0.1:1", "http://127.0.0.1:2", "https://127.0.0.1:1"]
        for (index, site) in sites.enumerated() {
            for path in ["/", "/news?day=1#top"] {
                try await loader.show(server.url, on: try #require(URL(string: site + path)))
                #expect(server.paths.count == index + 1)
            }
        }
    }

    /// Without an engine, the client brings a fetcher of its own.
    @Test("The server can say that a file is still the same, but no site notices that another one has loaded it", arguments: Kind.allCases)
    func fetcherWithoutEngine(kind: Kind) async throws {
        let server = try await LocalServer(headers: ["ETag: \(LocalServer.tag)"], body: kind.file)
        defer { server.stop() }
        let models = FyreModelLoader()
        func fetch(for page: String) async throws -> Data {
            let page = URL(string: page)
            switch kind {
            case .image:
                return try await FyreDefaultImageFetcher().fetchImageData(from: server.url, for: page, maxBytes: 10_000).data
            case .font:
                return try await FyreDefaultFontFetcher().fetchFontData(from: server.url, for: page, maxBytes: 10_000).data
            case .model:
                let model = try await models.loadModel(from: server.url, for: page)
                return try withExtendedLifetime(model) { try Data(contentsOf: model.file) }
            }
        }
        // The system saves a file a moment after it has come.
        for _ in 1...1000 where server.requests.last?.contains("If-None-Match") != true {
            #expect(try await fetch(for: "http://127.0.0.1:1/") == kind.file)
        }
        #expect(server.requests.last?.contains("If-None-Match") == true)

        let connections = server.connections
        #expect(try await fetch(for: "http://127.0.0.1:2/") == kind.file)
        #expect(server.requests.last?.contains("If-None-Match") == false)
        #expect(server.connections == connections + 1)

        FyreEngine(host: ProgrammaticMockHost()).handleMemoryPressure(.warning)
        // Only on an Apple Vision Pro, the engine has a loader for models.
        models.clearCache()
        #expect(try await fetch(for: "http://127.0.0.1:1/") == kind.file)
        #expect(server.requests.last?.contains("If-None-Match") == false)
    }

    @Test("Pages that ask at the same time only share the download of their own site", arguments: Kind.allCases)
    func asksAtTheSameTime(kind: Kind) async throws {
        let fetcher = Fetcher(kind.file, isHeld: true)
        let loader = Loader(of: kind, images: fetcher, fonts: fetcher)
        let url = try #require(URL(string: "https://cdn.example/file"))
        let pages = ["https://a.example/1", "https://b.example/1", "https://a.example/2", "https://b.example/2"]
            .compactMap(URL.init(string:))
        let downloads = pages.map { page in Task { try await loader.show(url, on: page) } }
        #expect(await waitUntil { fetcher.requests.count >= 2 })
        fetcher.release()
        for download in downloads { try await download.value }
        #expect(Set(fetcher.requests.map { $0.page?.host() }) == ["a.example", "b.example"])
        #expect(fetcher.requests.count == 2)
    }

    @Test("A page does not get a file of the user's network that a page from there has loaded", arguments: Kind.allCases)
    func keepsNetworkOfUser(kind: Kind) async throws {
        let server = try await LocalServer(body: kind.file)
        defer { server.stop() }
        let addresses = ["127.0.0.1": ["127.0.0.1"], "app.example": ["203.0.113.7"]]
        let names = FyreNameLookup { addresses[$0] ?? [] }
        let loader = Loader(
            of: kind,
            images: FyreDefaultImageFetcher(configuration: .fyreDownloads, names: names),
            fonts: FyreDefaultFontFetcher(configuration: .fyreDownloads, names: names)
        )
        try await loader.show(server.url, on: server.url)
        let error = await #expect(throws: (any Error).self) {
            try await loader.show(server.url, on: try #require(URL(string: "https://app.example/")))
        }
        #expect(error is FyreFontRegistrationError || error is FyreImageLoadError)
        #expect(error.map { "\($0)" } == "refusedAddress")
        #expect(server.paths.count == 1)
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
        let fetcher = Fetcher(Kind.image.file)
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, imageLoader: FyreImageLoader(fetcher: fetcher))
        let session = try await engine.openTab(url: first)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
        for (id, page) in [(1, first), (2, second)] as [(FyreNodeID, URL)] {
            host.emitOps(tabID: session.id, ops: [.resetDocument(Self.document(page, id: id, image: "https://cdn.example/logo.png"))])
            if page == first {
                host.emitNavigation(FyreNavigationEvent(tabID: session.id, kind: .committed, url: page))
            }
            #expect(await waitUntil { fetcher.requests.last?.page == page })
        }
        #expect(fetcher.requests.map(\.page) == [first, second])
        #expect(session.navigation.activeURL == first)

        // The address also stays with the page when another one covers it.
        let node = try #require(session.store.root)
        host.emitOps(tabID: session.id, ops: [.resetDocument(Self.document(first, id: 3, image: "https://cdn.example/logo.png"))])
        #expect(await waitUntil { session.pageURL == first })
        #expect(session.pageURL(of: node) == second)
        window.close()
        await engine.shutdown()
    }

    @Test("A covered page keeps its images, and asks for none in the name of the page above it")
    func imagesOfCoveredPage() async throws {
        let fetcher = Fetcher(Kind.image.file)
        let host = LocalVMLMockHost()
        for page in ["first", "second"] {
            host.registerRoute("/\(page)", vml: "<NavigationStack><VStack><AsyncImage src='\(page).png'/></VStack></NavigationStack>")
        }
        let engine = FyreEngine(host: host, imageLoader: FyreImageLoader(fetcher: fetcher))
        engine.additionalSites = ["https://shop.example"]
        let session = try await engine.openTab(url: first)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
        #expect(await waitUntil { engine.imageLoader.cachedEntryCount == 1 })
        // Then only a view that stays still has the image.
        engine.imageLoader.clearCache()
        session.navigate(to: second)
        #expect(await waitUntil { engine.imageLoader.cachedEntryCount == 1 && session.navigation.activeURL == second })
        session.goBack()
        #expect(await waitUntil { session.navigation.activeURL == first && session.pageURL == first })

        // This request comes after all that the pages have made before.
        let stack = try #require(session.store.navigationContainers.first?.children.first)
        host.emitOps(tabID: session.id, ops: [.insertSubtree(parentID: stack.id, previousSiblingID: nil, node: FyreSubtreeNode(
            id: try #require(host.allocateNodeID(in: session.id)), kind: .element, tagName: "AsyncImage", attributes: ["src": "last.png"]
        ))])
        #expect(await waitUntil { fetcher.requests.contains { $0.url.lastPathComponent == "last.png" } })
        #expect(fetcher.requests.map { "\($0.page?.host() ?? "") \($0.url)" } == [
            "app.example https://app.example/first.png", "shop.example https://shop.example/second.png",
            "app.example https://app.example/last.png",
        ])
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
    private let address = URL(string: "https://cdn.example/font.ttf")!

    private func makeRegistry(_ file: Data) -> (FyreFontRegistry, Fetcher) {
        let fetcher = Fetcher(file)
        return (FyreFontRegistry(fetcher: fetcher), fetcher)
    }

    /// A font that a page names. Without a `file`, it is at the `address`.
    private func font(_ family: String = "Brand", _ weight: FyreFontWeight = .regular, file: Data? = nil) -> FyreFontFacePayload {
        let descriptor = FyreFontFaceDescriptor(family: family, sourceURL: address, weight: weight)
        return FyreFontFacePayload(tabID: 1, descriptor: descriptor, data: file)
    }

    /// A page that has loaded these fonts one after the other.
    private func load(_ fonts: [FyreFontFacePayload], on page: URL, in registry: FyreFontRegistry) async -> FyrePageFonts {
        let result = FyrePageFonts(registry)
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
        let (registry, _) = makeRegistry(BoxFont.file(named: name))
        let page = await load([font()], on: first, in: registry)
        let otherPage = FyrePageFonts(registry)
        for family in ["Brand", "brand", name] {
            #expect(width(of: family, on: page) == 2000)
            #expect(width(of: family, on: otherPage) < 1000)
            #expect(!registry.isRegistered(familyName: family))
            #expect(registry.loadState(for: family) == .idle)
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
        let (registry, fetcher) = makeRegistry(BoxFont.file())
        let copy = FyreFontFaceDescriptor(family: "Copy", sourceURL: URL(string: "https://cdn.example/copy.ttf"))
        let page = await load([font(), FyreFontFacePayload(tabID: 1, descriptor: copy)], on: first, in: registry)
        #expect(page.resolveCustomFont(family: "Brand") == page.resolveCustomFont(family: "Copy"))
        #expect(registry.registeredFontCount == 1)

        let otherSite = await load([font()], on: second, in: registry)
        #expect(otherSite.resolveCustomFont(family: "Brand") != page.resolveCustomFont(family: "Brand"))
        #expect(registry.registeredFontCount == 2)
        #expect(fetcher.requests.count == 3)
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
        let (registry, _) = makeRegistry(BoxFont.file(width: 1500))
        try await registry.loadFont(font().descriptor)
        for family in ["Brand", "Qeorgia"] {
            #expect(width(of: family, on: FyrePageFonts(registry)) == 1500)
            #expect(registry.isRegistered(familyName: family))
        }
        let page = FyrePageFonts(registry)
        page.receive(font(file: BoxFont.file()), for: first)
        #expect(await waitUntil { width(of: "Brand", on: page) == 2000 })
        #expect(width(of: "Brand", on: FyrePageFonts(registry)) == 1500)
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
        let (registry, fetcher) = makeRegistry(BoxFont.file())
        let engine = FyreEngine(host: host, fontRegistry: registry)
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
        #expect(fetcher.requests.map { "\($0.page?.host() ?? "") \($0.url.lastPathComponent)" } == ["app.example a.ttf", "shop.example b.ttf"])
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
        let (registry, _) = makeRegistry(BoxFont.file())
        let engine = FyreEngine(host: host, fontRegistry: registry)
        engine.additionalSites = ["https://shop.example"]
        let session = try await engine.openTab(url: first)
        #expect(await waitUntil { session.pageFiles.fonts?.resolveCustomFont(family: "Brand").matchedAlias == true })
        let text = try #require(session.store.navigationContainers.first?.children.first { $0.tagName == "HStack" })
        // The next page of the same site has a font with the same name. The one of the other site has none.
        for page in [URL(string: "https://app.example/first?page=2")!, second] {
            session.navigate(to: page)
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
        let (registry, _) = makeRegistry(font)
        defer { registry.unregisterAll() }
        func payload(_ address: String, _ data: Data? = nil) -> FyreFontFacePayload {
            let descriptor = FyreFontFaceDescriptor(family: "Brand", sourceURL: URL(string: address))
            return FyreFontFacePayload(tabID: 1, descriptor: descriptor, data: data)
        }
        let download = "https://cdn.example/font.\(wrongEnding)"
        let written = "data:font/\(wrongEnding);base64,\(font.base64EncodedString())"

        // The pages belong to different sites, so each of them has a file of its own, and so does the app.
        let files = [
            try await registry.loadFile(for: payload(download), on: first).font.fileURL,
            try await registry.loadFile(for: payload(download, font), on: second).font.fileURL,
            try await registry.loadFont(payload(written).descriptor).fileURL,
        ]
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

    @Test("A damaged font does no harm")
    func damagedFonts() {
        let font = BoxFont.file()
        #expect(FyreFontNames.adding("Mark", to: font) != nil)
        for index in font.indices {
            _ = FyreFontNames.adding("Mark", to: font.prefix(index))
            for value in [0, 1, 0x7F, 0xFF] as [UInt8] {
                var damaged = font
                damaged[index] = value
                _ = FyreFontNames.adding("Mark", to: damaged)
                // The same as the first font of a collection.
                _ = FyreFontNames.adding("Mark", to: Data("ttcf".utf8) + [0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 16] + damaged)
            }
        }
    }
}

/// Answers every request with the same file, and remembers who has asked for what.
private final class Fetcher: FyreImageResourceFetcher, FyreFontResourceFetcher {
    typealias Request = (url: URL, page: URL?)

    private let file: Data
    private let asked = Mutex<[Request]>([])
    private let isHeld: Mutex<Bool>

    var requests: [Request] { asked.withLock(\.self) }

    /// With `isHeld`, no answer comes before `release()`.
    init(_ file: Data, isHeld: Bool = false) {
        self.file = file
        self.isHeld = Mutex(isHeld)
    }

    func release() { isHeld.withLock { $0 = false } }

    func fetchImageData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreImageFetchResponse {
        await answer(url, for: page)
        return FyreImageFetchResponse(data: file)
    }

    func fetchFontData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreFontFetchResponse {
        await answer(url, for: page)
        return FyreFontFetchResponse(data: file)
    }

    private func answer(_ url: URL, for page: URL?) async {
        asked.withLock { $0.append((url, page)) }
        _ = await waitUntil { !self.isHeld.withLock(\.self) }
    }
}

/// Never answers.
private final class SlowFetcher: FyreImageResourceFetcher {
    private let asked = Mutex<[Int]>([])
    private let cancelled = Mutex(false)

    var limits: [Int] { asked.withLock(\.self) }
    var isCancelled: Bool { cancelled.withLock(\.self) }

    func fetchImageData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreImageFetchResponse {
        asked.withLock { $0.append(maxBytes) }
        for await _ in AsyncStream<Never>.makeStream().stream {}
        cancelled.withLock { $0 = true }
        throw CancellationError()
    }
}

/// Answers every request on this computer with `body` or a redirect, and remembers what was asked.
private final class LocalServer: Sendable {
    /// Names what is in the file, for a client that asks whether it is still the same.
    static let tag = "\"1\""

    let url: URL
    private let listener: NWListener
    private let received: Received

    private final class Received: Sendable {
        let requests = Mutex<[String]>([])
        let connections = Mutex(0)
    }

    var requests: [String] { received.requests.withLock(\.self) }

    /// How many connections there have been. They stay open.
    var connections: Int { received.connections.withLock(\.self) }

    /// The path of each request.
    var paths: [String] { requests.map(Self.path) }

    private static func path(in request: String) -> String {
        request.split(separator: " ").dropFirst().first.map(String.init) ?? ""
    }

    init(headers: [String] = [], redirects: [String: String] = [:], body: Data = Data("OK".utf8)) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let received = Received()
        let answer: @Sendable (String) -> Data = { request in
            if request.contains("If-None-Match: \(Self.tag)") {
                return Data((["HTTP/1.1 304 Not Modified"] + headers + ["", ""]).joined(separator: "\r\n").utf8)
            }
            let redirect = redirects[Self.path(in: request)]
            let start = redirect.map { ["HTTP/1.1 302 Found", "Location: \($0)"] } ?? ["HTTP/1.1 200 OK"]
            let head = start + ["Content-Length: \(body.count)"] + headers + ["", ""]
            return Data(head.joined(separator: "\r\n").utf8) + body
        }
        @Sendable func serve(_ connection: NWConnection) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
                guard let data else { return connection.cancel() }
                let request = String(decoding: data, as: UTF8.self)
                received.requests.withLock { $0.append(request) }
                connection.send(content: answer(request), completion: .contentProcessed { _ in serve(connection) })
            }
        }
        listener.newConnectionHandler = { connection in
            received.connections.withLock { $0 += 1 }
            connection.start(queue: .global())
            serve(connection)
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready: continuation.resume(returning: listener?.port?.rawValue ?? 0)
                case let .failed(error): continuation.resume(throwing: error)
                default: return
                }
                listener?.stateUpdateHandler = nil
            }
            listener.start(queue: .global())
        }
        self.listener = listener
        self.received = received
        url = URL(string: "http://127.0.0.1:\(port)")!
    }

    func stop() { listener.cancel() }
}
