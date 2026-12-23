import Foundation
import Network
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
        case image, model

        /// A file that the loader accepts.
        var file: Data {
            switch self {
            case .image, .model: Self.pixel
            }
        }

        private static let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
    }

    /// One loader that all pages of an app share.
    @MainActor
    private final class Loader {
        private let load: @MainActor (URL, URL) async throws -> Any
        private var files: [Any] = []

        init(of kind: Kind, fetcher: any FyreImageResourceFetcher = FyreDefaultImageFetcher()) {
            switch kind {
            case .image:
                let loader = FyreImageLoader(fetcher: fetcher)
                load = { try await loader.loadImage(from: $0, for: $1) }
            case .model:
                let loader = FyreModelLoader(fetcher: fetcher)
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
        let loader = Loader(of: kind, fetcher: fetcher)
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
        let names = ["127.0.0.1": ["127.0.0.1"], "app.example": ["203.0.113.7"]]
        let fetcher = FyreDefaultImageFetcher(configuration: .fyreDownloads, names: FyreNameLookup { names[$0] ?? [] })
        let loader = Loader(of: kind, fetcher: fetcher)
        try await loader.show(server.url, on: server.url)
        await #expect(throws: FyreImageLoadError.refusedAddress) {
            try await loader.show(server.url, on: try #require(URL(string: "https://app.example/")))
        }
        #expect(server.paths.count == 1)
    }

    #if os(macOS)
    private let first = URL(string: "https://app.example/first")!
    private let second = URL(string: "https://shop.example/second")!

    private static func document(_ url: URL, image: String) -> FyreDocument {
        FyreDocument(url: url, root: FyreSubtreeNode(id: 1, kind: .element, tagName: "VStack", children: [
            FyreSubtreeNode(id: 2, kind: .element, tagName: "AsyncImage", attributes: ["src": image]),
        ]))
    }

    /// The new page can be on the screen before the client hears of the navigation.
    @Test("An image is loaded for the page that shows it, also when that page takes the place of another one")
    func imageOfNewPage() async throws {
        let fetcher = Fetcher(Kind.image.file)
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, imageLoader: FyreImageLoader(fetcher: fetcher))
        let session = try await engine.openTab(url: first)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
        for page in [first, second] {
            host.emitOps(tabID: session.id, ops: [.resetDocument(Self.document(page, image: "https://cdn.example/logo.png"))])
            #expect(await waitUntil { fetcher.requests.last?.page == page })
        }
        #expect(fetcher.requests.map(\.page) == [first, second])
        window.close()
        await engine.shutdown()
    }

    @Test("The page below another one keeps its images, and asks for none in the name of the other")
    func imagesOfPageBelow() async throws {
        let fetcher = Fetcher(Kind.image.file)
        let host = LocalVMLMockHost()
        host.registerRoute("/first", vml: "<VStack><AsyncImage src='first.png'/><AsyncImage src='//cdn.example/logo.png'/></VStack>")
        host.registerRoute("/second", vml: "<VStack><AsyncImage src='second.png'/></VStack>")
        let engine = FyreEngine(host: host, imageLoader: FyreImageLoader(fetcher: fetcher))
        engine.additionalSites = ["https://shop.example"]
        let session = try await engine.openTab(url: first)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
        #expect(await waitUntil { fetcher.requests.count == 2 })
        session.navigate(to: second)
        #expect(await waitUntil { fetcher.requests.contains { $0.url.lastPathComponent == "second.png" } })
        session.goBack()
        #expect(await waitUntil { session.navigation.activeURL == first && session.pageURL == first })
        // This request comes after all that the pages have made before.
        let root = try #require(session.store.root)
        host.emitOps(tabID: session.id, ops: [.insertSubtree(parentID: root.id, previousSiblingID: nil, node: FyreSubtreeNode(
            id: try #require(host.allocateNodeID(in: session.id)), kind: .element, tagName: "AsyncImage", attributes: ["src": "last.png"]
        ))])
        #expect(await waitUntil { fetcher.requests.contains { $0.url.lastPathComponent == "last.png" } })
        #expect(Set(fetcher.requests.map { "\($0.page?.host() ?? "") \($0.url)" }) == [
            "app.example https://app.example/first.png", "app.example https://cdn.example/logo.png",
            "shop.example https://shop.example/second.png", "app.example https://app.example/last.png",
        ])
        #expect(fetcher.requests.count == 4)
        window.close()
        await engine.shutdown()
    }
    #endif
}

/// Answers every request with the same file, and remembers who has asked for what.
private final class Fetcher: FyreImageResourceFetcher {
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
        asked.withLock { $0.append((url, page)) }
        _ = await waitUntil { !self.isHeld.withLock(\.self) }
        return FyreImageFetchResponse(data: file)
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
