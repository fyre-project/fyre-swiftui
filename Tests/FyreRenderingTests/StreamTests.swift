#if !os(watchOS)
import AVFoundation
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// A stream (HLS) in the player of the system. The client gives it the playlists and the keys, and on a Mac also the parts. Elsewhere, the
/// player loads the parts itself. So these tests have to run on every system.
///
/// No film has a sound track, and the player is muted, too.
@MainActor
@Suite("Streams", .oneAtATime)
struct StreamTests {
    /// How the server keeps the film.
    enum Form: CaseIterable { case parts, piecesOfOneFile, encryptedParts, qualities, onePlaylist }

    @Test("A stream plays, and nobody sends a cookie of the app or keeps one of the server", arguments: Form.allCases)
    func plays(form: Form) async throws {
        let site = try await Site(form)
        let cookie = try #require(HTTPCookie(properties: [.name: "session", .value: "secret", .domain: "127.0.0.1", .path: "/"]))
        HTTPCookieStorage.shared.setCookie(cookie)
        defer { HTTPCookieStorage.shared.deleteCookie(cookie) }
        let video = site.play()
        #expect(await waitUntil { video.player.currentTime().seconds > 2.2 }, "\(video.state)")
        #expect(video.player.currentItem?.presentationSize == CGSize(width: 64, height: 64))
        #expect(site.server.requests.filter { $0.contains("session=secret") } == [])
        #expect(HTTPCookieStorage.shared.cookies(for: site.server.url)?.map(\.name) == ["session"])
        let ofPlayer = site.server.requests.filter { $0.contains("AppleCoreMedia") }.map(LocalServer.path)
        #if os(macOS)
        #expect(ofPlayer == [])
        #else
        #expect(ofPlayer.isEmpty == (form == .onePlaylist) && !ofPlayer.contains { $0.hasSuffix(".m3u8") || $0 == "/key" })
        #endif
        #expect(site.failures.all == [])
        site.server.stop()
    }

    @Test("A server can have a stream at any address, and move its files", arguments: ["/film.php", "/film.mp4", "/moved.m3u8"])
    func anyAddress(path: String) async throws {
        let site = try await Site(.parts)
        site.server.change {
            $0.files["/film.php"] = $0.files["/index.m3u8"]
            $0.files["/film.mp4"] = $0.files["/index.m3u8"]
            $0.files["/other/1.m4s"] = $0.files.removeValue(forKey: "/1.m4s")
            $0.redirects = ["/moved.m3u8": "/index.m3u8", "/1.m4s": "/other/1.m4s"]
        }
        let video = site.play(path)
        #expect(await waitUntil { video.player.currentTime().seconds > 2.2 }, "\(video.state)")
        #expect(site.server.paths.contains("/other/1.m4s"))
        site.server.stop()
    }

    @Test("A stream goes on after a part that is missing")
    func missingPart() async throws {
        let site = try await Site(.parts)
        site.server.change { $0.files["/1.m4s"] = nil }
        let video = site.play()
        #expect(await waitUntil { video.player.currentTime().seconds > 3.2 }, "\(video.state)")
        #expect(site.server.paths.contains("/1.m4s"))
        site.server.stop()
    }

    /// Where the player loads the parts itself, nobody can stop a redirect.
    private nonisolated static let refusals: [Refusal] = {
        #if os(macOS)
        [.address, .redirect, .policy]
        #else
        [.address, .policy]
        #endif
    }()

    /// Why a page may not load a part. With an address, it could reach any device in the network of the user: here, the same device has
    /// another name.
    enum Refusal { case address, redirect, policy }

    @Test("A stream has no part that its page may not load, and the page hears the address", arguments: refusals)
    func refusedPart(refusal: Refusal) async throws {
        let site = try await Site(.parts, allowedPath: refusal == .policy ? "/index.m3u8" : nil)
        let other = try await Site(.parts)
        let address = "http://localhost:\(other.server.url.port ?? 0)/0.m4s"
        site.server.change {
            if refusal == .redirect { $0.redirects = ["/0.m4s": address] }
            if refusal == .address { $0.files["/index.m3u8"] = Site.playlist([address, address]) }
        }
        let video = site.play()
        let refused = refusal == .policy ? site.server.url.appending(path: "head.mp4").absoluteString : address
        #expect(await waitUntil { site.session.debugDiagnostics.contains { $0.message.contains(refused) } })
        #expect(await waitUntil { video.player.currentItem?.status == .failed }, "\(video.state)")
        #expect(site.failures.all == [])
        #expect(other.server.requests == [])
        if refusal == .policy { #expect(Set(site.server.paths) == ["/index.m3u8"]) }
        site.server.stop()
        other.server.stop()
    }

    @Test("A stream goes on when the network is there again")
    func lostNetwork() async throws {
        let site = try await Site(.parts)
        site.server.change { $0.isReachable = false }
        let video = site.play()
        #expect(await waitUntil { site.server.connections > 1 })
        site.server.change { $0.isReachable = true }
        #expect(await waitUntil { video.player.currentTime().seconds > 2.2 }, "\(video.state)")
        #expect(site.failures.all == [])
        site.server.stop()
    }

    @Test("A live stream goes on with what comes later, and nobody loads it any more when the element lets go of it")
    func live() async throws {
        let site = try await Site(.parts, seconds: 8)
        func show(_ count: Int) {
            site.server.change { $0.files["/index.m3u8"] = Site.playlist((0..<count).map { "\($0).m4s" }, isLive: true) }
        }
        show(4)
        var video: FyreVideo? = site.play()
        #expect(await waitUntil { video.map { $0.player.currentTime().seconds > 1 } == true })
        show(8)
        #expect(await waitUntil { video.map { $0.player.currentTime().seconds > 5 } == true })
        weak let loader = (video?.player.currentItem?.asset as? AVURLAsset)?.resourceLoader.delegate
        #expect(loader != nil)
        video = nil
        #expect(await waitUntil { loader == nil })
        site.server.stop()
    }

    /// The player of a simulator never asks for such a key, and plays the parts as they are.
    @Test("A stream with FairPlay says why it does not play, and nobody loads its parts")
    func protected() async throws {
        let site = try await Site(.parts)
        site.server.change { $0.files["/index.m3u8"] = Site.playlist(["0.m4s"], key: Site.fairPlayKey) }
        let video = site.play()
        #expect(await waitUntil { site.failures.all.first == "protected" })
        #expect(await waitUntil { video.player.currentItem?.status == .failed }, "\(video.state)")
        #expect(site.server.paths.filter { $0 != "/index.m3u8" } == [])
        site.server.stop()
    }

    /// The player of a Mac asks for all keys as soon as it has the playlist, and gives up without them. So nothing of the beginning plays.
    @Test("A page also hears of FairPlay if only a later part of the stream needs it")
    func protectedLater() async throws {
        let site = try await Site(.parts)
        site.server.change { $0.files["/index.m3u8"] = Site.playlist(["0.m4s\n\(Site.fairPlayKey)", "1.m4s"]) }
        let video = site.play()
        #expect(await waitUntil { site.failures.all.first == "protected" }, "\(video.state)")
        site.server.stop()
    }
}

private extension FyreVideo {
    var state: String {
        let item = player.currentItem
        let events = item?.errorLog()?.events.map { "\($0.errorDomain) \($0.errorStatusCode)" } ?? []
        return "at \(player.currentTime().seconds), \(item?.status.rawValue ?? -1), waits for \(player.reasonForWaitingToPlay?.rawValue ?? "nothing"), \(events)"
    }
}

@MainActor
private final class Failures {
    /// The names of the errors that the page hears.
    var all: [String] = []
}

/// A server with a film that is a stream.
@MainActor
private final class Site {
    let server: LocalServer
    let session: FyreTabSession
    let failures = Failures()
    /// Without one, the player does not go on with a stream.
    private var layer: AVPlayerLayer?

    /// With `allowedPath`, that is all that the page may load.
    init(_ form: StreamTests.Form, seconds: Int = 4, allowedPath: String? = nil) async throws {
        let (head, parts) = try await SilentFilm.parts(seconds: seconds)
        let names = parts.indices.map { "\($0).m4s" }
        var files = ["/head.mp4": head]
        for (name, part) in zip(names, parts) { files["/\(name)"] = part }
        switch form {
        case .parts: files["/index.m3u8"] = Self.playlist(names)
        case .piecesOfOneFile:
            files = ["/film.mp4": parts.reduce(head, +)]
            let pieces = parts.enumerated().map { "#EXT-X-BYTERANGE:\($1.count)\($0 == 0 ? "@\(head.count)" : "")\nfilm.mp4" }
            files["/index.m3u8"] = Self.playlist(pieces, head: "URI=\"film.mp4\",BYTERANGE=\"\(head.count)@0\"")
        case .encryptedParts:
            let (key, start) = (Data(1...16), Data(count: 16))
            for (name, part) in zip(names, parts) { files["/\(name)"] = SilentFilm.encrypted(part, key: key, start: start) }
            files["/key"] = key
            files["/index.m3u8"] = Self.playlist(names, key: "#EXT-X-KEY:METHOD=AES-128,URI=\"key\",IV=0x\(String(repeating: "0", count: 32))")
        case .qualities:
            files["/index.m3u8"] = Data("""
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=100000,RESOLUTION=64x64
            low.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=200000,RESOLUTION=64x64
            high.m3u8
            """.utf8)
            files["/low.m3u8"] = Self.playlist(names)
            files["/high.m3u8"] = Self.playlist(names)
        case .onePlaylist:
            // The addresses in it hold everything else: a quality, its key, and the parts.
            func address(_ data: Data, _ type: String = "") -> String { "data:\(type);base64,\(data.base64EncodedString())" }
            let (key, start) = (Data(1...16), Data(count: 16))
            let quality = Self.playlist(
                parts.map { address(SilentFilm.encrypted($0, key: key, start: start), "video/mp4") },
                head: "URI=\"\(address(head, "video/mp4"))\"",
                key: "#EXT-X-KEY:METHOD=AES-128,URI=\"\(address(key))\",IV=0x\(String(repeating: "0", count: 32))"
            )
            files = ["/index.m3u8": Data("""
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=100000,RESOLUTION=64x64
            \(address(quality, "application/vnd.apple.mpegurl"))
            """.utf8)]
        }
        server = try await LocalServer(headers: ["Set-Cookie: tracking=1; Path=/"], ranges: true)
        server.change { [files] in $0.files = files }
        let host = LocalVMLMockHost()
        host.registerNetwork()
        let policy = allowedPath.map { [url = server.url] in "media-src \(url.absoluteString)\($0)" } ?? ""
        host.registerDynamicRoute("/page") { _ in
            FyreRouteResponse(headers: ["Content-Security-Policy": policy], body: Data("<Text>Film</Text>".utf8))
        }
        session = try await FyreEngine(host: host).openTab(url: server.url.appending(path: "page"))
    }

    static let fairPlayKey = #"#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://film",KEYFORMAT="com.apple.streamingkeydelivery""#

    static func playlist(_ parts: [String], head: String = "URI=\"head.mp4\"", key: String? = nil, isLive: Bool = false) -> Data {
        let start = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:1", "#EXT-X-MAP:\(head)"] + (key.map { [$0] } ?? [])
        return Data((start + parts.map { "#EXTINF:1,\n\($0)" } + (isLive ? [] : ["#EXT-X-ENDLIST"])).joined(separator: "\n").utf8)
    }

    func play(_ path: String = "/index.m3u8") -> FyreVideo {
        let user = FyreFileUser(tabID: session.id, nodeID: 0, page: server.url, pageStart: .now, files: session.engine.files)
        let video = FyreVideo(url: server.url.appending(path: path), user: user, source: .parts) { [failures] in failures.all.append("\($0)") }
        layer = AVPlayerLayer(player: video.player)
        layer?.frame = CGRect(x: 0, y: 0, width: 64, height: 64)
        video.player.isMuted = true
        video.player.play()
        return video
    }
}
#endif
