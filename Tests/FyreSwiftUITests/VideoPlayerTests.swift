#if os(macOS)
import AVKit
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// `<VideoPlayer>`. Its videos have no sound track, and the test that plays one mutes it first.
@MainActor
@Suite("Video", .oneAtATime)
struct VideoPlayerTests {
    private static let size = CGSize(width: 320, height: 240)

    /// A server on this computer with a video, and the page that is there, too: only such a page loads over http.
    private func server(
        _ body: Data, type: String = "video/mp4", redirects: [String: String] = [:], ranges: Bool = true
    ) async throws -> LocalServer {
        try await LocalServer(
            headers: ["Content-Type: \(type)", "Set-Cookie: tracking=1; Path=/"], redirects: redirects, body: body, ranges: ranges
        )
    }

    /// The server of the page allows everything that is not against the `policy`.
    private func show(
        _ vml: String, at page: URL, policy: String = "", colorScheme: ColorScheme = .light
    ) async throws -> (FyreTabSession, HostedWindow<FyreView>) {
        let host = LocalVMLMockHost()
        host.registerNetwork()
        host.registerDynamicRoute("/page") { _ in
            FyreRouteResponse(headers: ["Content-Security-Policy": policy], body: Data(vml.utf8))
        }
        let session = try await FyreEngine(host: host).openTab(url: page)
        let window = HostedWindow(FyreView(session: session), size: Self.size, colorScheme: colorScheme)
        #expect(await waitUntil { window.hasAppeared && session.store.root != nil })
        return (session, window)
    }

    private func close(_ session: FyreTabSession, _ window: HostedWindow<FyreView>) async {
        window.close()
        await session.engine.shutdown()
    }

    /// The view of AVKit that SwiftUI's `VideoPlayer` shows.
    private func playerView(in view: NSView) -> AVPlayerView? {
        view as? AVPlayerView ?? view.subviews.lazy.compactMap { playerView(in: $0) }.first
    }

    private func player(in window: HostedWindow<FyreView>) -> AVPlayer? {
        playerView(in: window.hosting)?.player
    }

    private func readyPlayer(in window: HostedWindow<FyreView>) async throws -> AVPlayer {
        #expect(await waitUntil { player(in: window)?.currentItem?.status == .readyToPlay })
        return try #require(player(in: window))
    }

    private func isTold(_ words: String, in session: FyreTabSession) -> Bool {
        session.debugDiagnostics.contains { $0.code == "FYRE-ATTR-001" && $0.message.contains(words) }
    }

    @Test("A video comes in parts through the engine, and plays once the user presses play")
    func comesInParts() async throws {
        let server = try await server(silentVideo())
        defer { server.stop() }
        let cookie = try #require(HTTPCookie(properties: [
            .name: "session", .value: "secret", .domain: "127.0.0.1", .path: "/",
        ]))
        HTTPCookieStorage.shared.setCookie(cookie)
        defer { HTTPCookieStorage.shared.deleteCookie(cookie) }
        let (session, window) = try await show(#"<VideoPlayer url="film.mp4" />"#, at: server.url.appending(path: "page"))

        let player = try await readyPlayer(in: window)
        #expect(player.rate == 0)
        player.isMuted = true
        player.play()
        #expect(await waitUntil { player.currentTime().seconds > 0.2 })
        player.pause()

        #expect(!server.requests.isEmpty)
        #expect(server.paths.filter { $0 != "/film.mp4" } == [])
        #expect(server.requests.filter { !$0.contains("Range: bytes=") } == [])
        #expect(server.requests.filter { $0.lowercased().contains("cookie:") } == [])
        #expect(HTTPCookieStorage.shared.cookies(for: server.url)?.map(\.name) == ["session"])
        await close(session, window)
    }

    @Test("A video follows a redirect only to an address that it may have, too")
    func checksRedirects() async throws {
        let video = try await silentVideo()
        let other = try await server(video)
        defer { other.stop() }
        // Here, the same computer has another name. A page could reach any device of the network this way.
        let server = try await server(video, redirects: [
            "/moved.mp4": "/film.mp4", "/away.mp4": "http://localhost:\(other.url.port ?? 0)/film.mp4",
        ])
        defer { server.stop() }

        let (session, window) = try await show(#"<VideoPlayer url="moved.mp4" />"#, at: server.url.appending(path: "page"))
        _ = try await readyPlayer(in: window)
        #expect(server.paths.contains("/film.mp4"))
        await close(session, window)

        let (second, secondWindow) = try await show(#"<VideoPlayer url="away.mp4" />"#, at: server.url.appending(path: "page"))
        #expect(await waitUntil { second.debugDiagnostics.contains { $0.message.contains("away.mp4 is not loaded") } })
        #expect(await waitUntil { player(in: secondWindow)?.currentItem?.status == .failed })
        #expect(other.requests == [])
        await close(second, secondWindow)
    }

    @Test("A video has the rules of an image, and no data address", arguments: [
        "https://192.168.1.1/film.mp4", "http://video.example/film.mp4", "data:video/mp4;base64,AAAA", "file:///film.mp4",
    ])
    func refused(address: String) async throws {
        let page = try #require(URL(string: "https://app.example/page"))
        let (session, window) = try await show(#"<VideoPlayer url="\#(address)" />"#, at: page)
        #expect(await waitUntil { session.debugDiagnostics.contains { $0.code == "FYRE-ATTR-001" } })
        #expect(player(in: window) == nil)
        await close(session, window)
    }

    @Test("A video that the server of the page forbids is not loaded, and the page hears why")
    func forbidden() async throws {
        let server = try await server(silentVideo())
        defer { server.stop() }
        let (session, window) = try await show(
            #"<VideoPlayer url="film.mp4" />"#, at: server.url.appending(path: "page"), policy: "media-src 'none'"
        )
        #expect(await waitUntil { player(in: window)?.currentItem?.status == .failed })
        #expect(session.debugDiagnostics.count { $0.message.contains("media-src") } == 1)
        #expect(server.requests == [])
        await close(session, window)
    }

    @Test("A video ends when its server has another one by now")
    func changedVideo() async throws {
        let server = try await server(silentVideo())
        defer { server.stop() }
        server.change { $0.headers.append("ETag: \"1\"") }
        server.hold()
        let (session, window) = try await show(#"<VideoPlayer url="film.mp4" />"#, at: server.url.appending(path: "page"))
        // This is the first part, and the next one is of the other video.
        #expect(await waitUntil { server.requests.count == 1 })
        server.change { $0.headers = $0.headers.map { $0.replacing("ETag: \"1\"", with: "ETag: \"2\"") } }
        server.release()
        #expect(await waitUntil { player(in: window)?.currentItem?.status == .failed })
        await close(session, window)
    }

    /// On a Mac, the client loads the parts itself. Everywhere else, `StreamTests` play such a stream.
    @Test("A player that loads the parts of a stream itself only hears of those that the page may load")
    func partsForPlayer() async throws {
        let list = try #require(URL(string: "https://cdn.example/films/index.m3u8"))
        let (session, window) = try await show(
            #"<VideoPlayer url="film.mp4" />"#, at: #require(URL(string: "https://app.example/page")),
            policy: "media-src https://cdn.example/films/ https://router.example"
        )
        let user = try #require(session.store.root.flatMap { FyreControlHelpers.fileUser($0, in: session) })
        let names = FyreNameLookup { [$0 == "router.example" ? "192.168.1.1" : "203.0.113.7"] }
        let failures = Failures()
        let loader = FyreVideoLoader(url: list, user: user, names: names) { error in Task { @MainActor in failures.all.append(error) } }
        let parts = ["1.ts", "/other/2.ts", "https://other.example/3.ts", "https://router.example/4.ts", "https://router.example/5.ts"]
        let playlist = FyrePlaylist("#EXTM3U\n" + parts.map { "#EXTINF:1,\n\($0)\n" }.joined(), from: list)
        let text = await loader.checked(playlist, from: list)
        #expect(text.split(separator: "\n").filter { !$0.hasPrefix("#") } == ["https://cdn.example/films/1.ts"] + Array(
            repeating: Substring(FyreStreamFile.nowhere), count: 4
        ))
        // The engine says why the page may not load the second and the third one.
        #expect(await waitUntil { ["cdn.example/other/2.ts", "other.example/3.ts"].allSatisfy { part in
            session.debugDiagnostics.contains { $0.message.contains(part) && $0.message.contains("media-src") }
        } })
        let fourth = try #require(URL(string: parts[3]))
        #expect(await waitUntil { failures.all == [.refusedAddress(fourth)] })
        await close(session, window)
    }

    @Test("A server that sends no parts of a file is asked once or twice, and the page hears why")
    func withoutRanges() async throws {
        let server = try await server(silentVideo(), ranges: false)
        defer { server.stop() }
        let (session, window) = try await show(#"<VideoPlayer url="film.mp4" />"#, at: server.url.appending(path: "page"))
        #expect(await waitUntil { isTold("byte ranges", in: session) })
        #expect(await waitUntil { player(in: window)?.currentItem?.status == .failed })
        #expect(server.requests.count <= 2)
        await close(session, window)
    }

    /// `StreamTests` play them in all their forms.
    @Test("A stream (HLS) is ready to play, whatever its server calls it", arguments: [
        ("index.m3u8", "application/vnd.apple.mpegurl"), ("index.php", "application/x-mpegurl"),
        // A server can also call a list of a stream a video.
        ("film.mp4", "video/mp4"),
    ])
    func streams(path: String, type: String) async throws {
        let film = try await SilentFilm.parts(seconds: 1)
        let server = try await server(Data(), type: type)
        defer { server.stop() }
        server.change {
            $0.files = ["/head.mp4": film.head, "/part.m4s": film.parts[0], "/\(path)": Data("""
            #EXTM3U
            #EXT-X-VERSION:7
            #EXT-X-TARGETDURATION:1
            #EXT-X-MAP:URI="head.mp4"
            #EXTINF:1,
            part.m4s
            #EXT-X-ENDLIST
            """.utf8)]
        }
        let (session, window) = try await show(#"<VideoPlayer url="\#(path)" />"#, at: server.url.appending(path: "page"))
        _ = try await readyPlayer(in: window)
        #expect(server.paths.contains("/part.m4s"))
        #expect(!isTold("video", in: session))
        await close(session, window)
    }

    /// The player gets the parts from the client here, so it cannot see how fast the line is.
    @Test("On a Mac, a stream begins with the best quality that the line can do")
    func quality() async throws {
        let film = try await SilentFilm.parts(seconds: 3)
        let server = try await server(Data())
        defer { server.stop() }
        server.change {
            // The line to this computer can do that at any time.
            $0.files["/index.m3u8"] = Data("""
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=1000,RESOLUTION=64x64
            low/index.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=2000,RESOLUTION=64x64
            high/index.m3u8
            """.utf8)
            for quality in ["low", "high"] {
                let parts = film.parts.indices.map { "#EXTINF:1,\n\($0).m4s\n" }.joined()
                let list = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:1\n#EXT-X-MAP:URI=\"head.mp4\"\n\(parts)#EXT-X-ENDLIST\n"
                $0.files["/\(quality)/index.m3u8"] = Data(list.utf8)
                $0.files["/\(quality)/head.mp4"] = film.head
                for (number, part) in film.parts.enumerated() { $0.files["/\(quality)/\(number).m4s"] = part }
            }
        }
        let (session, window) = try await show(#"<VideoPlayer url="index.m3u8" />"#, at: server.url.appending(path: "page"))
        _ = try await readyPlayer(in: window)
        #expect(await waitUntil { server.paths.contains("/high/2.m4s") })
        #expect(server.paths.filter { $0.hasPrefix("/low/") && $0.hasSuffix(".m4s") } == [])
        await close(session, window)
    }

    @Test("A screen for offline, loading or errors loads no video")
    func lifecycleScreen() async throws {
        let server = try await server(silentVideo())
        defer { server.stop() }
        let video = server.url.appending(path: "film.mp4").absoluteString
        let template = #"<VStack template="disconnected" presentation="replace"><VideoPlayer url="\#(video)" /></VStack>"#
        let host = ProgrammaticMockHost()
        let registry = FyreElementRegistry.standard()
        let engine = FyreEngine(host: host, registry: registry, lifecycleTemplateStore: FyreLifecycleTemplateStore(
            bundledTemplates: try FyreLifecycleTemplateSet(vml: template, host: host, registry: registry), cacheDirectory: nil
        ))
        let session = try await engine.openTab()
        host.emitConnectionState(tabID: session.id, state: .disconnected(reason: nil))
        #expect(await waitUntil { session.connectionState == .disconnected(reason: nil) })
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { playerView(in: window.hosting) != nil })
        #expect(await waitUntilStill { server.requests.count } == 0)
        #expect(player(in: window)?.currentItem == nil)
        window.close()
        await engine.shutdown()
    }

    @Test("A video stops, and its connection ends, when the element or its address goes")
    func goes() async throws {
        let server = try await server(silentVideo())
        defer { server.stop() }
        let (session, window) = try await show(
            #"<VStack><VideoPlayer id="video" url="film.mp4" /></VStack>"#, at: server.url.appending(path: "page")
        )
        let first = try await readyPlayer(in: window)
        let video = try #require(session.store.root?.descendant(withID: "video"))
        session.store.apply(RenderCommit(
            tabID: session.id, sequence: session.store.lastSequence + 1,
            ops: [.setAttribute(nodeID: video.id, name: "url", value: "other.mp4")]
        ))
        #expect(await waitUntil { player(in: window) != nil && player(in: window) !== first })
        #expect(await waitUntil { first.currentItem == nil })

        let second = try await readyPlayer(in: window)
        #expect(server.paths.contains("/other.mp4"))
        session.store.apply(RenderCommit(
            tabID: session.id, sequence: session.store.lastSequence + 1, ops: [.removeNode(nodeID: video.id)]
        ))
        #expect(await waitUntil { second.currentItem == nil })
        await close(session, window)
    }

    @Test("A video stays as it is while another page covers its page")
    func covered() async throws {
        let server = try await server(silentVideo())
        defer { server.stop() }
        let host = LocalVMLMockHost()
        host.registerNetwork()
        host.registerRoute("/page", vml: #"<NavigationStack><VideoPlayer url="film.mp4" /></NavigationStack>"#)
        host.registerRoute("/next", vml: "<NavigationStack><Text>Next</Text></NavigationStack>")
        let session = try await FyreEngine(host: host).openTab(url: server.url.appending(path: "page"))
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        let first = try await readyPlayer(in: window)
        session.navigate(to: server.url.appending(path: "next"), presentationHint: .push)
        #expect(await waitUntil { session.navigation.activeURL?.lastPathComponent == "next" })
        session.goBack()
        #expect(await waitUntil { session.pageURL?.lastPathComponent == "page" && player(in: window) != nil })
        #expect(player(in: window) === first)
        #expect(first.currentItem?.status == .readyToPlay)
        await close(session, window)
    }

    @Test("A video plays on when a page comes in place that has it, too")
    func playsOn() async throws {
        let server = try await server(silentVideo())
        defer { server.stop() }
        let host = LocalVMLMockHost()
        host.registerNetwork()
        for name in ["page", "next"] { host.registerRoute("/\(name)", vml: "<VStack><Text>\(name)</Text><VideoPlayer url='film.mp4' /></VStack>") }
        let session = try await FyreEngine(host: host).openTab(url: server.url.appending(path: "page"))
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        let first = try await readyPlayer(in: window)
        // At its end, it would stop.
        first.actionAtItemEnd = .none
        first.isMuted = true
        first.play()
        session.navigate(to: server.url.appending(path: "next"))
        #expect(await waitUntil { session.pageURL?.lastPathComponent == "next" && session.store.root?.textContent == "next" })
        _ = await waitUntilStill { player(in: window).map(ObjectIdentifier.init) }
        #expect(player(in: window) === first && first.rate == 1)
        first.pause()
        await close(session, window)
    }

    /// AppKit shows the controls of a player some time after its window and fades them out later, and a part of them can stay for a while. They
    /// lie over the children, so this only compares the view of the player in which the children are.
    @Test("The children lie over the video as in SwiftUI", arguments: [ColorScheme.light, .dark])
    func overlay(colorScheme: ColorScheme) async throws {
        let vml = "<VideoPlayer><Text style='foregroundStyle(.red)'>Live</Text></VideoPlayer>"
        let page = try #require(URL(string: "https://app.example/page"))
        let (session, window) = try await show(vml, at: page, colorScheme: colorScheme)
        let stock = HostedWindow(
            AVKit.VideoPlayer(player: nil) { Text("Live").foregroundStyle(.red) }, size: Self.size, colorScheme: colorScheme
        )
        /// The children, and where they are in the window.
        func children(in window: HostedWindow<some View>, expected: Drawing? = nil) async -> (drawing: Drawing?, place: NSRect?) {
            window.ignoreSafeArea()
            var place: NSRect?
            let drawing = await settledDrawing(expected: expected) {
                guard let player = playerView(in: window.hosting), let children = player.contentOverlayView else { return nil }
                player.controlsStyle = .none
                window.layout()
                guard let bitmap = children.bitmapImageRepForCachingDisplay(in: children.bounds) else { return nil }
                children.cacheDisplay(in: children.bounds, to: bitmap)
                place = children.convert(children.bounds, to: nil)
                return bitmap.cgImage.flatMap { Drawing($0, scale: window.window.backingScaleFactor) }
            }
            return (drawing, place)
        }
        let expected = await children(in: stock), text = try #require(expected.drawing)
        #expect(!text.isBlank)
        let actual = await children(in: window, expected: text)
        #expect(actual.drawing?.looksLike(text) == true && actual.place == expected.place)
        stock.close()
        await close(session, window)
    }

    @Test("VoiceOver reads a video and what lies over it as in SwiftUI", arguments: [false, true])
    func accessibility(hasVideo: Bool) async throws {
        let video = try await silentVideo()
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mp4")
        try video.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = try await server(video)
        defer { server.stop() }
        func read(_ elements: [AccessibilityElement]) -> [String] {
            elements.flatMap(\.all).map { "\($0.role) \($0.label ?? "")" }
        }

        let stockPlayer = hasVideo ? AVPlayer(url: file) : nil
        let stock = HostedWindow(AVKit.VideoPlayer(player: stockPlayer) { Text("Live") }, size: Self.size)
        if let stockPlayer { #expect(await waitUntil { stockPlayer.currentItem?.status == .readyToPlay }) }
        let expected = await waitUntilStill { read(stock.accessibilityElements) }
        stock.close()

        let url = hasVideo ? "film.mp4" : ""
        let (session, window) = try await show(
            #"<VideoPlayer url="\#(url)"><Text>Live</Text></VideoPlayer>"#, at: server.url.appending(path: "page")
        )
        if hasVideo { _ = try await readyPlayer(in: window) }
        #expect(await waitUntil { read(window.accessibilityElements) == expected }, "\(expected ?? [])")
        await close(session, window)
    }

    // MARK: - The watch

    @Test("On the watch, the whole video comes first, and its file goes with the player")
    func wholeVideo() async throws {
        let server = try await server(silentVideo(), ranges: false)
        defer { server.stop() }
        let (session, window) = try await show("<Text>Film</Text>", at: server.url.appending(path: "page"))
        let user = try #require(session.store.root.flatMap { FyreControlHelpers.fileUser($0, in: session) })
        var video: FyreVideo? = FyreVideo(
            url: server.url.appending(path: "film.mp4"), user: user, source: .whole(maxBytes: FyreVideo.maxWatchBytes)
        ) { _ in }
        let player = try #require(video?.player)
        #expect(await waitUntil { player.currentItem?.status == .readyToPlay })
        let file = try #require((player.currentItem?.asset as? AVURLAsset)?.url)
        // It is where the next start of the app removes what an ended run has left.
        #expect(file.pathComponents.contains("dev.fyre.crane.files") && FileManager.default.fileExists(atPath: file.path))

        video = nil
        #expect(await waitUntil { player.currentItem == nil && !FileManager.default.fileExists(atPath: file.path) })
        await close(session, window)
    }

    @Test("On the watch, a video that is too large or a stream says why", arguments: [
        (Data(count: 2_000), FyreVideoError.tooLarge), (Data("#EXTM3U\n".utf8), FyreVideoError.stream),
    ])
    func wholeVideoRefused(body: Data, error: FyreVideoError) async throws {
        let server = try await server(body, ranges: false)
        defer { server.stop() }
        let (session, window) = try await show("<Text>Film</Text>", at: server.url.appending(path: "page"))
        let user = try #require(session.store.root.flatMap { FyreControlHelpers.fileUser($0, in: session) })
        let failures = Failures()
        let video = FyreVideo(url: server.url.appending(path: "film.mp4"), user: user, source: .whole(maxBytes: 1_000)) { failures.all.append($0) }
        #expect(await waitUntil { failures.all == [error] })
        #expect(video.player.currentItem == nil)
        await close(session, window)
    }

    @MainActor
    private final class Failures {
        var all: [FyreVideoError] = []
    }

    private func silentVideo() async throws -> Data { try await SilentFilm.mp4() }
}
#endif
