#if !os(watchOS)
import Foundation
import FyreBridge

/// A file of a stream (HLS).
struct FyreStreamFile: Hashable, Sendable {
    enum Kind: String, Sendable { case playlist, part, key }

    let kind: Kind
    let url: URL

    static let scheme = "fyre-video"
    /// The player asks for this one and gets nothing.
    static let nowhere = "\(scheme)://part/"

    var isKeyOfFairPlay: Bool { kind == .key && url.scheme == "skd" }

    init(_ kind: Kind, at url: URL) {
        self.kind = kind
        self.url = url
    }

    /// Reads an address that ``address`` has made.
    init?(address: URL) {
        let names = address.pathComponents.dropFirst()
        guard address.scheme == Self.scheme, let kind = address.host().flatMap(Kind.init), names.count == 2, let name = names.first,
              let data = Data(base64Encoded: name.replacing("-", with: "+").replacing("_", with: "/")),
              let url = URL(string: String(decoding: data, as: UTF8.self)) else { return nil }
        self.init(kind, at: url)
    }

    /// The player cannot load from this address, so it asks the client.
    var address: URL {
        let name = Data(url.absoluteString.utf8).base64EncodedString().replacing("+", with: "-").replacing("/", with: "_")
        // The player only takes something for a playlist if its address ends like one.
        let end = kind == .playlist ? "index.m3u8" : "file"
        // All of this has only such signs as an address can have.
        return URL(string: "\(Self.scheme)://\(kind)/\(name)/\(end)")!
    }
}

/// A playlist of a stream (HLS), without all that the client does not know. Anybody can write one, and the player would load whatever is in
/// it.
struct FyrePlaylist: Sendable {
    /// Tags with a plain value. Others can hold addresses, such as those of advertisements.
    private static let plainTags: Set<Substring> = [
        "EXTM3U", "EXTINF", "EXT-X-BYTERANGE", "EXT-X-VERSION", "EXT-X-DISCONTINUITY", "EXT-X-PROGRAM-DATE-TIME", "EXT-X-GAP", "EXT-X-BITRATE",
        "EXT-X-ENDLIST", "EXT-X-TARGETDURATION", "EXT-X-MEDIA-SEQUENCE", "EXT-X-DISCONTINUITY-SEQUENCE", "EXT-X-PLAYLIST-TYPE",
        "EXT-X-I-FRAMES-ONLY", "EXT-X-INDEPENDENT-SEGMENTS",
    ]
    /// Tags with a list of attributes, and what is at the address that some of them have.
    private static let tagsWithAttributes: [Substring: FyreStreamFile.Kind] = [
        "EXT-X-KEY": .key, "EXT-X-MAP": .part, "EXT-X-MEDIA": .playlist, "EXT-X-START": .playlist,
        "EXT-X-STREAM-INF": .playlist, "EXT-X-I-FRAME-STREAM-INF": .playlist,
    ]

    private enum Piece: Equatable, Sendable { case text(String), file(FyreStreamFile) }

    /// A line. A quality of the stream is two lines, a tag and its address.
    private struct Entry: Sendable {
        var pieces: [Piece]
        /// How many bits per second a quality needs. `nil` for any other line.
        var need: Double?

        var files: [FyreStreamFile] { pieces.compactMap { if case .file(let file) = $0 { file } else { nil } } }
    }

    private var entries: [Entry] = []

    /// All files that it names, in their order.
    var files: [FyreStreamFile] { entries.flatMap(\.files) }

    /// Whether some of its parts need a key of FairPlay, which only the app itself could get.
    var hasProtectedParts: Bool { files.contains(where: \.isKeyOfFairPlay) }

    /// Whether the part that plays first is one of them. A live stream begins near its end, so there it is only certain if all are.
    var beginsProtected: Bool {
        let beforeFirstPart = entries.prefix { if case .text(let text) = $0.pieces[0] { text.hasPrefix("#") } else { false } }
        let all = entries.flatMap(\.pieces)
        return beforeFirstPart.flatMap(\.files).contains(where: \.isKeyOfFairPlay)
            && (all.contains(.text("#EXT-X-ENDLIST\n")) || !all.contains(.text("METHOD=NONE")))
    }

    /// The quality that needs the fastest line. `nil` if there are not several.
    var bestQuality: FyreStreamFile? {
        let qualities = entries.filter { $0.need != nil }
        return qualities.count < 2 ? nil : qualities.max { $0.need ?? 0 < $1.need ?? 0 }?.files.last
    }

    /// Reads a playlist that has come from `url`.
    init(_ playlist: String, from url: URL) {
        func piece(_ address: Substring, _ kind: FyreStreamFile.Kind) -> Piece {
            FyreAddress(String(address), relativeTo: url).map { .file(FyreStreamFile(kind, at: $0.url)) } ?? .text(FyreStreamFile.nowhere)
        }
        let lines = playlist.split(whereSeparator: \.isNewline)
        // In a list of qualities, each address is another playlist.
        let kind: FyreStreamFile.Kind = lines.contains { $0.hasPrefix("#EXT-X-STREAM-INF:") } ? .playlist : .part
        for line in lines {
            guard line.hasPrefix("#") else {
                let address = [piece(line, kind), .text("\n")]
                if let last = entries.indices.last, entries[last].need != nil, entries[last].files.isEmpty {
                    entries[last].pieces += address
                } else {
                    entries.append(Entry(pieces: address))
                }
                continue
            }
            let tag = line.dropFirst().prefix { $0 != ":" }
            let value = line.dropFirst(tag.count + 2)
            if Self.plainTags.contains(tag) {
                // The title of a part ends here, too.
                let plain = value.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || ":.+-@".contains($0)) }
                entries.append(Entry(pieces: [.text("#\(tag)" + (plain.isEmpty ? "" : ":\(plain)") + (tag == "EXTINF" ? ",\n" : "\n"))]))
            } else if let kind = Self.tagsWithAttributes[tag], let attributes = Self.attributes(in: value) {
                var pieces = [Piece.text("#\(tag):")]
                // An attribute that the client does not know could hold an address, too. A name is only for people.
                for (index, (name, value)) in attributes.filter({ $0.name == "URI" || $0.name == "NAME" || !$0.value.contains("//") }).enumerated() {
                    pieces.append(.text(index == 0 ? "" : ","))
                    pieces += name == "URI" ? [.text("URI=\""), piece(value.unquoted, kind), .text("\"")] : [.text("\(name)=\(value)")]
                }
                let need = attributes.first { $0.name == "BANDWIDTH" }.flatMap { Double($0.value) } ?? 0
                entries.append(Entry(pieces: pieces + [.text("\n")], need: tag == "EXT-X-STREAM-INF" ? need : nil))
            }
        }
    }

    /// The same list for a line with so many bits per second. The player begins with the first quality, so that is the best one that fits. The
    /// next lower ones follow, in case the player cannot show it.
    func sorted(for speed: Double) -> FyrePlaylist {
        // A line is not always as fast as in the moment when somebody has measured it.
        func fits(_ entry: Entry) -> Bool { entry.need.map { $0 <= speed * 0.8 } == true }
        let qualities = entries.filter { $0.need != nil }.sorted { $0.need ?? 0 < $1.need ?? 0 }
        var playlist = self
        playlist.entries = entries.filter { $0.need == nil } + qualities.filter(fits).reversed() + qualities.filter { !fits($0) }
        return playlist
    }

    /// The playlist for the player, with this `address` for each file.
    func text(address: (FyreStreamFile) -> String) -> String {
        entries.flatMap(\.pieces).map { piece in
            switch piece {
            case .text(let text): text
            case .file(let file): address(file)
            }
        }.joined()
    }

    /// `nil` if it is not a list of attributes to its end.
    private static func attributes(in text: Substring) -> [(name: Substring, value: Substring)]? {
        var (rest, attributes) = (text, [(name: Substring, value: Substring)]())
        while let attribute = rest.prefixMatch(of: /([A-Z0-9-]+)=("[^"]*"|[^",]*)(?:,\s*|$)/) {
            attributes.append((attribute.1, attribute.2))
            rest = rest[attribute.range.upperBound...]
        }
        return rest.isEmpty ? attributes : nil
    }
}

private extension Substring {
    var unquoted: Substring { hasPrefix("\"") ? dropFirst().dropLast() : self }
}
#endif
