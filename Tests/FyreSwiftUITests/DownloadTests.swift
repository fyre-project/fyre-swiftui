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
                _ = try await FyreModelLoader(fetcher: fetcher).model(at: url, for: page).load()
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
        var models = [loader.model(at: url, for: server.url), loader.model(at: url, for: server.url)]

        let file = try await models[0].load()
        #expect(try await models[1].load() == file)
        #expect(server.paths.count == 1)
        #expect(file.pathExtension == ending)
        #expect(UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil)
        #expect(try String(contentsOf: file, encoding: .utf8) == "OK")

        models.removeLast()
        #expect(FileManager.default.fileExists(atPath: file.path))
        models.removeLast()
        #expect(await waitUntil { !FileManager.default.fileExists(atPath: file.path) })
        #expect(try await loader.model(at: url, for: server.url).load() != file)
        #expect(server.paths.count == 2)
    }

    @Test("The download of a model ends when nobody shows it any more")
    func modelNobodyShows() async throws {
        let fetcher = SlowFetcher()
        let loader = FyreModelLoader(fetcher: fetcher)
        let url = try #require(URL(string: "https://app.example/chair.usdz"))
        var models = [loader.model(at: url, for: nil), loader.model(at: url, for: nil)]
        #expect(await waitUntil { fetcher.limits == [FyreModelLoader.maxBytes] })
        models.removeLast()
        #expect(!fetcher.isCancelled)
        models.removeLast()
        #expect(await waitUntil { fetcher.isCancelled })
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
                let registry = FyreFontRegistry(fetcher: fonts, cacheConfiguration: .init(maxDiskBytes: 0))
                load = { try await registry.loadFont(FyreFontFaceDescriptor(family: "Brand", sourceURL: $0), for: $1) }
            case .model:
                let loader = FyreModelLoader(fetcher: images)
                load = { url, page in
                    let model = loader.model(at: url, for: page)
                    _ = try await model.load()
                    return model
                }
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
        let stack = try #require(session.store.navigationStackNodes.first?.children.first)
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

    private func makeRegistry(_ file: Data, folder: URL? = nil) -> (FyreFontRegistry, Fetcher) {
        let fetcher = Fetcher(file)
        let disk = FyreFontCacheConfiguration(cacheDirectory: folder, maxDiskBytes: folder == nil ? 0 : 1_000_000)
        return (FyreFontRegistry(fetcher: fetcher, cacheConfiguration: disk), fetcher)
    }

    /// How wide `A` is on a page, in thousandths of the size of the font.
    private func width(of family: String, on page: URL?, in registry: FyreFontRegistry) -> Double {
        let name = registry.resolveCustomFont(family: family, on: page).coreTextName
        let text = NSAttributedString(string: "A", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(name as CFString, 1000, nil),
        ])
        return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil).rounded()
    }

    /// `Verdana` is also the name of a font of the system.
    @Test("Only the pages of a site can use a font that it has loaded, whatever the font is called", arguments: ["Qeorgia", "Verdana"])
    func fontOfOneSite(name: String) async throws {
        let withoutFont = width(of: name, on: nil, in: FyreFontRegistry())
        let (registry, _) = makeRegistry(BoxFont.file(named: name))
        let font = try await registry.loadFont(FyreFontFaceDescriptor(family: "Brand", sourceURL: address), for: first)
        #expect(font.familyNames == [name])
        #expect(font.postScriptNames == [name])
        for family in ["Brand", "brand", name] {
            #expect(width(of: family, on: first, in: registry) == 2000)
            #expect(width(of: family, on: first.appending(path: "more"), in: registry) == 2000)
            for other in [second, nil] {
                #expect(width(of: family, on: other, in: registry) < 1000)
                #expect(!registry.isRegistered(familyName: family, on: other))
                #expect(registry.loadState(for: family, on: other) == .idle)
            }
        }
        #expect(width(of: name, on: second, in: registry) == withoutFont)
    }

    @Test("Two sites can have different fonts with the same names")
    func sameNames() async throws {
        let registry = FyreFontRegistry()
        for (page, width) in [(first, 2000), (second, 500)] as [(URL, UInt16)] {
            let payload = FyreFontFacePayload(
                tabID: 1, descriptor: FyreFontFaceDescriptor(family: "Brand"), data: BoxFont.file(width: width)
            )
            _ = try await registry.registerFontFace(payload, for: page)
        }
        for family in ["Brand", "Qeorgia"] {
            #expect(width(of: family, on: first, in: registry) == 2000)
            #expect(width(of: family, on: second, in: registry) == 500)
        }
    }

    @Test("The app holds a font once for each site, also if it has several addresses there")
    func sharedFont() async throws {
        let (registry, fetcher) = makeRegistry(BoxFont.file())
        let copy = FyreFontFaceDescriptor(family: "Copy", sourceURL: URL(string: "https://cdn.example/copy.ttf"))
        let descriptor = FyreFontFaceDescriptor(family: "Brand", sourceURL: address)
        async let font = registry.loadFont(descriptor, for: first)
        async let sameFont = registry.loadFont(copy, for: first)
        #expect(try await font == sameFont)
        #expect(registry.registeredFontCount == 1)
        #expect(try await registry.loadFont(descriptor, for: second) != font)
        #expect(registry.registeredFontCount == 2)
        #expect(fetcher.requests.count == 3)
    }

    @Test("`bold()` around a text finds the bold file of the page, and never the one of another site")
    func boldFile() async throws {
        /// How wide SwiftUI draws a bold A.
        func width(on page: URL) -> Int? {
            let name = registry.resolveCustomFont(family: "Brand", on: page).coreTextName
            return ImageRenderer(content: SwiftUI.HStack {
                SwiftUI.Text("A").font(.custom(name, fixedSize: 20))
            }.bold()).cgImage?.width
        }
        let registry = FyreFontRegistry()
        let files = [
            (second, BoxFont.file(width: 500), .regular), (first, BoxFont.file(width: 1000), .regular),
            (first, BoxFont.file(isBold: true), .bold),
        ] as [(URL, Data, FyreFontWeight)]
        for (page, data, weight) in files {
            let descriptor = FyreFontFaceDescriptor(family: "Brand", weight: weight)
            _ = try await registry.registerFontFace(FyreFontFacePayload(tabID: 1, descriptor: descriptor, data: data), for: page)
        }
        #expect(width(on: first) == 40)
        #expect(width(on: second) == 10)
    }

    /// A site can also have a new version of a font while the app runs.
    @Test("A site can load different files with the same names")
    func sameNamesOnOneSite() async throws {
        let registry = FyreFontRegistry()
        let versions = [("Old", 2000), ("New", 500)] as [(String, UInt16)]
        for (family, width) in versions {
            for isBold in [false, true] {
                let descriptor = FyreFontFaceDescriptor(family: family, weight: isBold ? .bold : .regular)
                let data = BoxFont.file(width: width, isBold: isBold)
                _ = try await registry.registerFontFace(FyreFontFacePayload(tabID: 1, descriptor: descriptor, data: data), for: first)
            }
        }
        for (family, width) in versions {
            let names = [FyreFontWeight.regular, .bold].map {
                registry.resolveCustomFont(family: family, weight: $0, on: first).coreTextName
            }
            let widths = (names.map { SwiftUI.Text("A").font(.custom($0, fixedSize: 20)) }
                + [SwiftUI.Text("A").font(.custom(names[0], fixedSize: 20)).bold()])
                .map { ImageRenderer(content: $0).cgImage?.width }
            #expect(widths == Array(repeating: Int(width) / 50, count: 3), "\(family)")
        }
    }

    @Test("A font of the app is there for every page, unless the page has one of the same name")
    func fontOfApp() async throws {
        let (registry, _) = makeRegistry(BoxFont.file(width: 1500))
        try await registry.loadFont(FyreFontFaceDescriptor(family: "Brand", sourceURL: address))
        for family in ["Brand", "Qeorgia"] {
            for page in [first, second, nil] {
                #expect(width(of: family, on: page, in: registry) == 1500)
                #expect(registry.isRegistered(familyName: family, on: page))
            }
        }
        let own = FyreFontFacePayload(tabID: 1, descriptor: FyreFontFaceDescriptor(family: "Brand"), data: BoxFont.file())
        _ = try await registry.registerFontFace(own, for: first)
        #expect(width(of: "Brand", on: first, in: registry) == 2000)
        #expect(width(of: "Brand", on: second, in: registry) == 1500)
    }

    @Test("After a restart, a site only finds its own fonts on the disk")
    func fontsOnDisk() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let descriptor = FyreFontFaceDescriptor(family: "Brand", sourceURL: address)
        let (registry, _) = makeRegistry(BoxFont.file(), folder: folder)
        try await registry.loadFont(descriptor, for: first)

        let (restarted, fetcher) = makeRegistry(BoxFont.file(), folder: folder)
        try await restarted.loadFont(descriptor, for: first)
        #expect(fetcher.requests.isEmpty)
        #expect(width(of: "Brand", on: first, in: restarted) == 2000)
        try await restarted.loadFont(descriptor, for: second)
        #expect(fetcher.requests.map(\.page) == [second])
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
    /// The engine names the fonts of a page before the page itself, when the tab still shows the last one.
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
            session.navigate(to: page)
            #expect(await waitUntil { registry.isRegistered(familyName: font, on: page) })
            let width = NSHostingView(rootView: FyreView(session: session)).fittingSize.width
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
        #expect(await waitUntil { registry.isRegistered(familyName: "Brand", on: first) })
        let text = try #require(session.store.navigationStackNodes.first?.children.first { $0.tagName == "HStack" })
        for page in [first, second] {
            session.navigate(to: page)
            #expect(await waitUntil { session.navigation.activeURL == page && session.pageURL == page })
            let view = NodeView(node: text).fyreSessionEnvironment(session)
            // Each letter is 40 points wide.
            #expect(NSHostingView(rootView: view).fittingSize.width == 80)
        }
        #expect(session.pageURL(of: text) == first)
        await engine.shutdown()
    }

    @Test("A stored font gets its ending from its first bytes, not from its address", arguments: [
        ("STIXGeneral.otf", "ttf"), ("Rockwell.ttc", "otf"), ("Arial.ttf", "otf"),
    ])
    func endings(file: String, wrongEnding: String) async throws {
        let font = try Data(contentsOf: URL(filePath: "/System/Library/Fonts/Supplemental/\(file)"))
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let (registry, _) = makeRegistry(font, folder: folder)
        defer { registry.unregisterAll() }
        let download = FyreFontFaceDescriptor(family: "Brand", sourceURL: URL(string: "https://cdn.example/font.\(wrongEnding)"))
        let written = URL(string: "data:font/\(wrongEnding);base64,\(font.base64EncodedString())")

        // Each page belongs to another site, so each of them stores the font.
        let files = [
            try await registry.loadFont(download, for: first).fileURL,
            try await registry.registerFontFace(FyreFontFacePayload(tabID: 1, descriptor: download, data: font), for: second).fileURL,
            try await registry.loadFont(FyreFontFaceDescriptor(family: "Brand", sourceURL: written)).fileURL,
        ] + (try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
        #expect(files.map(\.pathExtension) == Array(repeating: URL(filePath: file).pathExtension, count: 4))
    }

    @Test("With other names, a font looks the same", arguments: [
        "Arial.ttf", "STIXGeneral.otf", "STIXTwoText.ttf", "KefaIII.ttf", "Rockwell.ttc",
    ])
    func otherNames(file: String) throws {
        // Before macOS 26, the system does not have this font.
        if #unavailable(macOS 26), file == "KefaIII.ttf" { return }
        let font = try Data(contentsOf: URL(filePath: "/System/Library/Fonts/Supplemental/\(file)"))
        let faces = try [font, #require(FyreFontNames.adding("Mark", to: font))].map { data in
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
    let url: URL
    private let listener: NWListener
    private let received: Received

    private final class Received: Sendable {
        let requests = Mutex<[String]>([])
    }

    var requests: [String] { received.requests.withLock(\.self) }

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
            let redirect = redirects[Self.path(in: request)]
            let start = redirect.map { ["HTTP/1.1 302 Found", "Location: \($0)"] } ?? ["HTTP/1.1 200 OK"]
            let head = start + ["Content-Length: \(body.count)", "Connection: close"] + headers + ["", ""]
            return Data(head.joined(separator: "\r\n").utf8) + body
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
                let request = String(decoding: data ?? Data(), as: UTF8.self)
                received.requests.withLock { $0.append(request) }
                connection.send(content: answer(request), completion: .contentProcessed { _ in connection.cancel() })
            }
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
