import Foundation
import Network
import Synchronization
import Testing
import FyreSwiftUI
import FyreTestSupport

/// What images and fonts do on the network, with a real connection.
@Suite("Downloads", .oneAtATime)
@MainActor
struct DownloadTests {
    enum Kind: CaseIterable {
        case image, font

        func download(from url: URL) async throws {
            switch self {
            case .image: _ = try await FyreDefaultImageFetcher().fetchImageData(from: url, maxBytes: 100)
            case .font: _ = try await FyreDefaultFontFetcher().fetchFontData(from: url, maxBytes: 100)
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

        try await kind.download(from: server.url.appending(path: "first"))
        try await kind.download(from: server.url.appending(path: "second"))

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
        ])
        defer { server.stop() }

        try await kind.download(from: server.url.appending(path: "moved"))
        #expect(server.paths == ["/moved", "/other"])
        for path in ["away", "twice", "file", "data"] {
            await #expect(throws: (any Error).self, "\(path)") {
                try await kind.download(from: server.url.appending(path: path))
            }
        }
        #expect(target.paths == [])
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
