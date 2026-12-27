import Foundation
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock

/// What a client asks for when a page needs an image, a font, a 3D model or a video, and what it gets.
@Suite("Files of a page")
struct PageFileTests {
    private final class Client: FyreHostDelegate, Sendable {
        private let events = Mutex<[FyreResourceEvent]>([])
        private let messages = Mutex<[String]>([])

        var received: [FyreResourceEvent] { events.withLock(\.self) }
        var console: [String] { messages.withLock(\.self) }

        func parts(of id: UInt64) -> [FyreResourceEvent.Part] { received.filter { $0.id == id }.map(\.part) }

        func hostDidReceiveResource(_ event: FyreResourceEvent) { events.withLock { $0.append(event) } }
        func hostDidEmitConsole(tabID: FyreTabID, level: FyreConsoleLevel, message: String) { messages.withLock { $0.append(message) } }
        func hostDidEmitCommit(_ commit: RenderCommit) {}
        func hostDidEmitNavigation(_ event: FyreNavigationEvent) {}
        func hostDidRequestDialog(_ request: FyreDialogRequest) {}
        func hostDidFailNavigation(tabID: FyreTabID, url: URL, errorDescription: String) {}
    }

    private let client = Client()

    /// A tab with a page whose server sends these headers.
    private func openPage(in host: LocalVMLMockHost, headers: [String: String] = [:]) async throws -> FyreTabID {
        host.delegate = client
        host.registerDynamicRoute("/") { _ in FyreRouteResponse(headers: headers, body: Data("<Text>Page</Text>".utf8)) }
        return try await host.createTab(initialURL: URL(string: "https://app.example/"), geometry: GeometrySnapshot())
    }

    @Test("A client gets every part of a file as the engine has sent it", arguments: [
        .answer(FyreResourceAnswer(
            url: URL(string: "https://cdn.example/a.png"), status: 206, mimeType: "image/png", size: 12, offset: 4, version: "Grüße 🚀",
            mayBeKept: false
        )),
        .answer(FyreResourceAnswer(url: nil)), .bytes(Data([0x00, 0xFF, 0x80])), .end,
        .failure(.noAnswer), .failure(.notAllowed), .failure(.tooLarge), .failure(.damaged),
    ] as [FyreResourceEvent.Part])
    func events(part: FyreResourceEvent.Part) async throws {
        let host = ProgrammaticMockHost()
        host.delegate = client
        let tabID = try await host.createTab(initialURL: nil, geometry: GeometrySnapshot())
        let event = FyreResourceEvent(id: 7, tabID: tabID, part: part)
        host.emitResource(event)
        #expect(client.received == [event])
        await host.shutdown()
    }

    @Test("The engine asks the server for what the client wants")
    func request() async throws {
        let host = LocalVMLMockHost()
        let requests = Mutex<[FyreRouteRequest]>([])
        let url = try #require(URL(string: "https://app.example/film.mp4"))
        host.registerDynamicRoute("/film.mp4") { request in
            requests.withLock { $0.append(request) }
            guard request.headers["Range"] != nil else { return FyreRouteResponse(status: 304) }
            return FyreRouteResponse(
                status: 206, contentType: "video/mp4", headers: ["Content-Range": "bytes 4-7/12", "ETag": "\"1\""], body: Data("film".utf8)
            )
        }
        let tabID = try await openPage(in: host)
        host.loadResource(tabID: tabID, request: FyreResourceRequest(
            id: 1, nodeID: 0, kind: .video, url: url, accept: "video/mp4", maxBytes: 4, range: .init(offset: 4, length: 4)
        ))
        guard case .answer(let answer) = client.parts(of: 1).first else { return #expect(client.received == []) }
        let version = try #require(answer.version)
        #expect(client.parts(of: 1) == [
            .answer(FyreResourceAnswer(url: url, status: 206, mimeType: "video/mp4", size: 12, offset: 4, version: version)),
            .bytes(Data("film".utf8)), .end,
        ])

        host.loadResource(tabID: tabID, request: FyreResourceRequest(id: 2, nodeID: 0, kind: .video, url: url, knownVersion: version))
        #expect(client.parts(of: 2).last == .end)
        host.loadResource(tabID: tabID, request: FyreResourceRequest(
            id: 3, nodeID: 0, kind: .video, url: url, maxBytes: 3, range: .init(offset: 4)
        ))
        #expect(client.parts(of: 3).last == .failure(.tooLarge))
        requests.withLock { requests in
            #expect(requests.map(\.accept.rawHeader) == ["video/mp4", "*/*", "*/*"])
            #expect(requests.map { $0.headers["Range"] } == ["bytes=4-7", nil, "bytes=4-"])
            #expect(requests.map { $0.headers["If-None-Match"] } == [nil, "\"1\"", nil])
        }
        await host.shutdown()
    }

    @Test("The server of a page says from where each kind of file can come", arguments: [
        (.image, "img-src"), (.font, "font-src"), (.model, "connect-src"), (.video, "media-src"), (.part, "media-src"),
    ] as [(FyreResourceRequest.Kind, String)])
    func policy(kind: FyreResourceRequest.Kind, directive: String) async throws {
        let host = LocalVMLMockHost()
        let requests = Mutex<[String]>([])
        host.registerDynamicRoute("*") { request in
            requests.withLock { $0.append(request.url.absoluteString) }
            return FyreRouteResponse(contentType: "", headers: ["Access-Control-Allow-Origin": "*"], body: Data("file".utf8))
        }
        let tabID = try await openPage(in: host, headers: ["Content-Security-Policy": "\(directive) https://cdn.example"])
        let page = try #require(host.currentURL(for: tabID))
        let urls = ["https://cdn.example/file", "https://other.example/file"].compactMap(URL.init(string:))
        for (id, url) in zip([1, 2] as [UInt64], urls) {
            host.loadResource(tabID: tabID, request: FyreResourceRequest(id: id, nodeID: 0, kind: kind, url: url))
        }
        // The engine checks each font, and this is none.
        #expect(client.parts(of: 1).last == (kind == .font ? .failure(.damaged) : .end))
        #expect(client.parts(of: 2) == [.failure(.notAllowed)])
        #expect(requests.withLock(\.self) == ["https://cdn.example/file"])
        #expect(client.console.count { $0.contains("https://other.example/file") && $0.contains(directive) } == 1)

        // The same question, but nothing loads.
        #expect(await host.checkResources(tabID: tabID, nodeID: 0, kind: kind, baseURL: page, urls: urls) == [true, false])
        #expect(await host.checkResources(tabID: tabID, nodeID: 99, kind: kind, baseURL: page, urls: urls) == [false, false])
        #expect(requests.withLock(\.count) == 1)
        await host.closeTab(tabID)
        #expect(await host.checkResources(tabID: tabID, nodeID: 0, kind: kind, baseURL: page, urls: urls) == [false, false])
        await host.shutdown()
    }

    @Test("A page can show the websites that its server allows, and the client hears by which rules")
    func website() async throws {
        let host = LocalVMLMockHost()
        let tabID = try await openPage(in: host, headers: [
            "Content-Security-Policy": "default-src 'self'; frame-src https://parcels.example; script-src 'nonce-1a2b'", "Referrer-Policy": "origin",
        ])
        let website = "https://parcels.example/track/42?a=1#map"
        #expect(await host.webFrame(tabID: tabID, nodeID: 0, url: website) == FyreWebFrame(
            url: try #require(URL(string: website)), policy: "frame-src https://parcels.example", referrerPolicy: "origin"
        ))
        #expect(await host.webFrame(tabID: tabID, nodeID: 0, url: "https://other.example/") == nil)
        #expect(client.console.count { $0.contains("https://other.example/") && $0.contains("frame-src") } == 1)
        #expect(await host.webFrame(tabID: tabID, nodeID: 99, url: website) == nil)
        await host.closeTab(tabID)
        #expect(await host.webFrame(tabID: tabID, nodeID: 0, url: website) == nil)
        await host.shutdown()
    }

    @Test("A server can answer later, and hears when nobody needs the file any more")
    func laterAnswer() async throws {
        let host = LocalVMLMockHost()
        let requests = Mutex<[UInt64]>([])
        host.registerDynamicRoute("/logo.png") { request in
            requests.withLock { $0.append(request.id) }
            return .later
        }
        let tabID = try await openPage(in: host)
        let url = try #require(URL(string: "https://app.example/logo.png"))
        for id in [1, 2, 3] as [UInt64] {
            host.loadResource(tabID: tabID, request: FyreResourceRequest(id: id, nodeID: 0, kind: .image, url: url))
        }
        #expect(client.received == [])
        host.cancelResource(id: 2)
        let results = requests.withLock(\.self).enumerated().map { index, id in
            host.sendAnswer(index == 2 ? nil : FyreRouteResponse(contentType: "image/png", body: Data("logo".utf8)), to: id)
        }
        #expect(results == [.sent, .closed, .sent])
        #expect(client.parts(of: 1).suffix(2) == [.bytes(Data("logo".utf8)), .end])
        #expect(client.parts(of: 2) == [])
        #expect(client.parts(of: 3) == [.failure(.noAnswer)])
        await host.shutdown()
    }

    @Test("A tab that is not there any more gets no file")
    func closedTab() async throws {
        let host = LocalVMLMockHost()
        let tabID = try await openPage(in: host)
        await host.closeTab(tabID)
        let url = try #require(URL(string: "https://app.example/logo.png"))
        host.loadResource(tabID: tabID, request: FyreResourceRequest(id: 1, nodeID: 0, kind: .image, url: url))
        #expect(client.received == [FyreResourceEvent(id: 1, tabID: tabID, part: .failure(.noAnswer))])
        await host.shutdown()
    }
}
