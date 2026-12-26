import Foundation
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// What an app gets from the network when it has no other engine.
@Suite("Network of the mock engine", .oneAtATime)
@MainActor
struct MockNetworkTests {
    /// A page that asks for images.
    @MainActor
    private struct Page {
        let engine: FyreEngine
        private let session: FyreTabSession
        private let user: FyreFileUser

        init(at address: URL, network: (LocalVMLMockHost) -> MockNetwork = { MockNetwork(host: $0) }) async throws {
            let host = LocalVMLMockHost()
            host.registerRoute(address.absoluteString, vml: "<Text>Page</Text>")
            host.registerNetwork(network(host))
            engine = FyreEngine(host: host)
            session = try await engine.openTab(url: address)
            user = .page(address.absoluteString, in: session.id, of: engine)
        }

        func load(_ address: URL) async throws -> Data { try await user.load(FyreFileRequest(.image, at: address)).data }
    }

    /// All servers that are not on this computer.
    private static let internet: URLSessionConfiguration = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Internet.self]
        return configuration
    }()

    @Test("A request says what the client can use, and nothing of what has come before")
    func headers() async throws {
        let server = try await LocalServer(headers: ["Set-Cookie: tracking=1; Path=/", "Cache-Control: max-age=3600"])
        defer { server.stop() }
        let cookie = try #require(HTTPCookie(properties: [.name: "session", .value: "secret", .domain: "127.0.0.1", .path: "/"]))
        HTTPCookieStorage.shared.setCookie(cookie)
        defer { HTTPCookieStorage.shared.deleteCookie(cookie) }

        let page = try await Page(at: server.url.appending(path: "page"))
        for _ in 1...2 { #expect(try await page.load(server.url.appending(path: "logo.png")) == Data("OK".utf8)) }
        #expect(server.paths == ["/logo.png", "/logo.png"])
        #expect(server.requests.allSatisfy { $0.contains("Accept: image/") && $0.contains("Accept-Encoding: identity") })
        #expect(server.requests.filter { $0.lowercased().contains("cookie:") } == [])
        #expect(HTTPCookieStorage.shared.cookies(for: server.url)?.map(\.name) == ["session"])
    }

    @Test("A server whose name leads into the network of the user only gets requests from a page that comes from there", arguments: [
        (site: "app", isAllowed: false), (site: "intranet", isAllowed: true),
    ], ["https://router.example/logo.png", "https://cdn.example/moved.png"])
    func names(_ page: (site: String, isAllowed: Bool), address: String) async throws {
        Internet.requests.withLock { $0 = [] }
        let addresses = ["router.example": "192.168.1.1", "intranet.example": "192.168.1.2"]
        let names = FyreNameLookup { [addresses[$0] ?? "203.0.113.7"] }
        let app = try await Page(at: #require(URL(string: "https://\(page.site).example/"))) {
            MockNetwork(host: $0, configuration: Self.internet, names: names)
        }
        let file = try? await app.load(#require(URL(string: address)))
        #expect(file == (page.isAllowed ? Data("OK".utf8) : nil))
        #expect(Internet.requests.withLock { $0.contains("https://router.example/logo.png") } == page.isAllowed)
        await app.engine.shutdown()
    }

    @Test("A page does not get the first part of a file whose connection breaks")
    func brokenConnection() async throws {
        let page = try await Page(at: #require(URL(string: "https://app.example/"))) {
            MockNetwork(host: $0, configuration: Self.internet, names: FyreNameLookup { _ in [] })
        }
        #expect(try await page.load(#require(URL(string: "https://cdn.example/logo.png"))) == Data("OK".utf8))
        await #expect(throws: FyreFileError.noAnswer) { try await page.load(#require(URL(string: "https://cdn.example/broken.png"))) }
        await page.engine.shutdown()
    }

    @Test("The engine checks where each redirect leads")
    func redirects() async throws {
        let server = try await LocalServer(redirects: ["/moved": "/other", "/data": "data:image/png,OK"])
        defer { server.stop() }
        let page = try await Page(at: server.url.appending(path: "page"))
        #expect(try await page.load(server.url.appending(path: "moved")) == Data("OK".utf8))
        await #expect(throws: FyreFileError.notAllowed) { try await page.load(server.url.appending(path: "data")) }
        #expect(server.paths == ["/moved", "/other", "/data"])
    }

    /// It would have neither its scripts nor its cookies.
    @Test("No page comes from the network, and the developer hears why")
    func pages() async throws {
        let server = try await LocalServer(headers: ["Content-Type: \(FyreMediaType.swiftUIVML)"], body: Data("<Text>Page</Text>".utf8))
        defer { server.stop() }
        let page = server.url.appending(path: "page")
        let host = LocalVMLMockHost()
        host.registerNetwork()
        let engine = FyreEngine(host: host)
        var messages: [String] = []
        let token = FyreDiagnostics.addObserver { messages.append($0.message) }
        defer { FyreDiagnostics.removeObserver(token) }
        let session = try await engine.openTab(url: page)
        #expect(await waitUntil { session.lastFailedNavigationURL == page })
        #expect(!session.hasRenderedBody)
        #expect(await waitUntil { messages.contains { $0.contains(page.absoluteString) && $0.contains("needs Crane") } })
        #expect(server.requests == [])
        await engine.shutdown()
    }

    @Test("The network goes with the engine")
    func end() async throws {
        weak var network: MockNetwork?
        weak var host: LocalVMLMockHost?
        do {
            let page = try await Page(at: #require(URL(string: "https://app.example/"))) { newHost in
                let newNetwork = MockNetwork(host: newHost, configuration: Self.internet, names: FyreNameLookup { _ in [] })
                (network, host) = (newNetwork, newHost)
                return newNetwork
            }
            #expect(try await page.load(#require(URL(string: "https://cdn.example/logo.png"))) == Data("OK".utf8))
            await page.engine.shutdown()
        }
        #expect(await waitUntil { network == nil && host == nil })
    }
}

/// Answers every request, and remembers it. The file `moved.png` is on another server, and the connection breaks in `broken.png`.
private final class Internet: URLProtocol {
    static let requests = Mutex<[String]>([])

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        Self.requests.withLock { $0.append(url.absoluteString) }
        let isMoved = url.lastPathComponent == "moved.png"
        guard let answer = HTTPURLResponse(
            url: url, statusCode: isMoved ? 302 : 200, httpVersion: nil,
            headerFields: isMoved ? ["Location": "https://router.example/logo.png"] : [:]
        ) else { return }
        client?.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("OK".utf8))
        if url.lastPathComponent == "broken.png" {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        } else {
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}
