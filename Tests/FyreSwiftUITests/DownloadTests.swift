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

/// Answers every request on this computer with "OK" or a redirect, and remembers what was asked.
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

    init(headers: [String] = [], redirects: [String: String] = [:]) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let received = Received()
        let answer: @Sendable (String) -> String = { request in
            let redirect = redirects[Self.path(in: request)]
            let start = redirect.map { ["HTTP/1.1 302 Found", "Location: \($0)"] } ?? ["HTTP/1.1 200 OK"]
            return (start + ["Content-Length: 2", "Connection: close"] + headers + ["", "OK"]).joined(separator: "\r\n")
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
                let request = String(decoding: data ?? Data(), as: UTF8.self)
                received.requests.withLock { $0.append(request) }
                connection.send(content: Data(answer(request).utf8), completion: .contentProcessed { _ in connection.cancel() })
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
