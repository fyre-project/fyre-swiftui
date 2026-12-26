import Foundation
import Testing
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// The playlists of a stream (HLS), as the system's player gets them from the client. `StreamTests` play whole streams.
@Suite("Playlists", .oneAtATime)
struct PlaylistTests {
    private static let film = URL(string: "https://video.example/films/1/index.m3u8")!

    /// The lines for the player, each address with its kind.
    private func read(_ playlist: String) -> [String] {
        FyrePlaylist(playlist, from: Self.film).text { "<\($0.kind) \($0.url.absoluteString)>" }.split(separator: "\n").map(String.init)
    }

    @Test("A list of qualities keeps all that the player chooses by, and leads to other playlists")
    func qualities() {
        #expect(read("""
        #EXTM3U
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="sound",NAME="English, with // comments",LANGUAGE="en",DEFAULT=YES,URI="audio/en.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=900000,CODECS="avc1.4d400b,mp4a.40.2",RESOLUTION=640x360,AUDIO="sound"
        ../high.m3u8?key=1

        #EXT-X-STREAM-INF:BANDWIDTH=300000
        https://other.example/low.m3u8
        #EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=90000,URI="/frames.m3u8"
        """) == [
            "#EXTM3U",
            "#EXT-X-INDEPENDENT-SEGMENTS",
            "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"sound\",NAME=\"English, with // comments\",LANGUAGE=\"en\",DEFAULT=YES,"
                + "URI=\"<playlist https://video.example/films/1/audio/en.m3u8>\"",
            "#EXT-X-STREAM-INF:BANDWIDTH=900000,CODECS=\"avc1.4d400b,mp4a.40.2\",RESOLUTION=640x360,AUDIO=\"sound\"",
            "<playlist https://video.example/films/high.m3u8?key=1>",
            "#EXT-X-STREAM-INF:BANDWIDTH=300000",
            "<playlist https://other.example/low.m3u8>",
            "#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=90000,URI=\"<playlist https://video.example/frames.m3u8>\"",
        ])
    }

    @Test("For the speed of a line, the best quality that fits comes first, and then the next lower ones", arguments: [
        (0.0, ["low", "middle", "high"]), (600, ["low", "middle", "high"]), (625, ["middle", "low", "high"]), (.infinity, ["high", "middle", "low"]),
    ])
    func sorted(speed: Double, expected: [String]) throws {
        let playlist = FyrePlaylist("""
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=500,RESOLUTION=640x360
        middle.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=900
        high.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=200
        low.m3u8
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="sound",URI="sound.m3u8"
        """, from: Self.film)
        #expect(playlist.bestQuality?.url.lastPathComponent == "high.m3u8")
        let lines = playlist.sorted(for: speed).text { $0.url.deletingPathExtension().lastPathComponent }.split(separator: "\n").map(String.init)
        #expect(lines.filter { !$0.hasPrefix("#") } == expected)
        // Each one keeps what the list says about it.
        let middle = try #require(lines.firstIndex(of: "#EXT-X-STREAM-INF:BANDWIDTH=500,RESOLUTION=640x360"))
        #expect(lines[middle + 1] == "middle" && lines.count == 8)
    }

    @Test("A list with one quality, or with none, needs no sample of the line", arguments: ["#EXT-X-STREAM-INF:BANDWIDTH=500\na.m3u8\n", "#EXTINF:2,\na.ts\n"])
    func oneQuality(line: String) {
        #expect(FyrePlaylist("#EXTM3U\n\(line)", from: Self.film).bestQuality == nil)
    }

    @Test("A list of parts keeps their times, their pieces and their keys")
    func parts() {
        #expect(read("""
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-TARGETDURATION:6
        #EXT-X-KEY:METHOD=AES-128,URI="key.bin",IV=0x01
        #EXT-X-MAP:URI="film.mp4",BYTERANGE="700@0"
        #EXTINF:6.006,The first part #EXT-X-STREAM-INF:
        #EXT-X-BYTERANGE:1000@700
        film.mp4
        #EXT-X-DISCONTINUITY
        #EXT-X-PROGRAM-DATE-TIME:2026-12-25T14:54:23.031+08:00
        #EXTINF:2,
        other.ts
        #EXT-X-ENDLIST
        """) == [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-TARGETDURATION:6",
            "#EXT-X-KEY:METHOD=AES-128,URI=\"<key https://video.example/films/1/key.bin>\",IV=0x01",
            "#EXT-X-MAP:URI=\"<part https://video.example/films/1/film.mp4>\",BYTERANGE=\"700@0\"",
            "#EXTINF:6.006,",
            "#EXT-X-BYTERANGE:1000@700",
            "<part https://video.example/films/1/film.mp4>",
            "#EXT-X-DISCONTINUITY",
            "#EXT-X-PROGRAM-DATE-TIME:2026-12-25T14:54:23.031+08:00",
            "#EXTINF:2,",
            "<part https://video.example/films/1/other.ts>",
            "#EXT-X-ENDLIST",
        ])
    }

    @Test("The player gets no tag that the client does not know, and no other address", arguments: [
        #"#EXT-X-DATERANGE:ID="ad",CLASS="com.apple.hls.interstitial",X-ASSET-URI="https://ads.example/ad.m3u8""#,
        #"#EXT-X-SESSION-DATA:DATA-ID="title",URI="https://ads.example/data.json""#,
        // It only says earlier which keys the parts need.
        #"#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES,URI="skd://film",KEYFORMAT="com.apple.streamingkeydelivery""#,
        #"#EXT-X-CONTENT-STEERING:SERVER-URI="https://ads.example/steering""#,
        #"#EXT-X-PART:DURATION=0.3,URI="part.mp4""#,
        #"#EXT-X-PRELOAD-HINT:TYPE=PART,URI="part.mp4""#,
        #"#EXT-X-RENDITION-REPORT:URI="https://ads.example/other.m3u8""#,
        #"#EXT-X-SERVER-CONTROL:CAN-BLOCK-RELOAD=YES,PART-HOLD-BACK=1"#,
        "# https://ads.example/comment",
        // A quotation mark that nobody closes.
        #"#EXT-X-MAP:URI="https://ads.example/init.mp4"#,
    ])
    func unknownTags(line: String) {
        #expect(read("#EXTM3U\n\(line)\n#EXTINF:2,\na.ts\n") == ["#EXTM3U", "#EXTINF:2,", "<part https://video.example/films/1/a.ts>"])
    }

    @Test("No text of the server gets through as an address of its own")
    func hiddenAddresses() {
        let address = "https://ads.example/ad.m3u8"
        for end in ["\n", "\r", "\r\n", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}"] {
            let playlist = "#EXTM3U\n#EXTINF:2,title\(end)\(address)\n#EXT-X-VERSION:3 \(address)\n#EXT-X-START:TIME-OFFSET=1,X-AD=\"\(address)\"\n"
            let text = FyrePlaylist(playlist, from: Self.film).text { _ in "address" }
            #expect(!text.contains("ads.example") && text.hasSuffix("#EXT-X-START:TIME-OFFSET=1\n"))
        }
    }

    private static let lines = [
        "fairplay": #"#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://film",KEYFORMAT="com.apple.streamingkeydelivery""#,
        "widevine": #"#EXT-X-KEY:METHOD=SAMPLE-AES-CTR,URI="data:text/plain;base64,AAAA",KEYFORMAT="urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed""#,
        "aes": #"#EXT-X-KEY:METHOD=AES-128,URI="key.bin""#, "none": "#EXT-X-KEY:METHOD=NONE", "part": "#EXTINF:2,\na.ts", "end": "#EXT-X-ENDLIST",
    ]

    /// An advertisement before the film often has no protection. It plays, as in a browser.
    @Test("A stream fails at once if the part that plays first needs FairPlay", arguments: [
        ("fairplay part end", true, true), ("fairplay widevine part end", true, true), ("fairplay part none part end", true, true),
        ("part fairplay part end", true, false), ("aes part end", false, false),
        // A live stream begins with one of its last parts.
        ("fairplay part part", true, true), ("fairplay part none part", true, false),
    ])
    func protection(names: String, hasProtectedParts: Bool, beginsProtected: Bool) {
        let lines = names.split(separator: " ").compactMap { Self.lines[String($0)] }
        let playlist = FyrePlaylist("#EXTM3U\n#EXT-X-MAP:URI=\"head.mp4\"\n" + lines.joined(separator: "\n"), from: Self.film)
        #expect(playlist.hasProtectedParts == hasProtectedParts && playlist.beginsProtected == beginsProtected)
    }

    @Test("What leads nowhere stays in its place, so that the other parts keep their times")
    func brokenAddress() {
        #expect(read("#EXTM3U\n#EXTINF:2,\nhttps://\n#EXTINF:3,\nb.ts\n") == [
            "#EXTM3U", "#EXTINF:2,", FyreStreamFile.nowhere, "#EXTINF:3,", "<part https://video.example/films/1/b.ts>",
        ])
    }

    @Test("An address of ours leads back to the file, whatever that one looks like")
    func ownAddress() throws {
        let url = try #require(URL(string: "https://video.example/%C3%A4/film%20one.m3u8?token=\(String(repeating: "?a+/=~", count: 400))&x=1#t"))
        for kind in [FyreStreamFile.Kind.playlist, .part, .key] {
            #expect(FyreStreamFile(address: FyreStreamFile(kind, at: url).address) == FyreStreamFile(kind, at: url))
        }
        #expect(URL(string: FyreStreamFile.nowhere).flatMap(FyreStreamFile.init(address:)) == nil)
    }
}
