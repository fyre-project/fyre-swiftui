#if !os(watchOS)
import AVFoundation
import Foundation
import FyreBridge
import UniformTypeIdentifiers

/// Answers what `AVPlayer` asks for: a video in one file, or the files of a stream (HLS). By itself, the player would load past the rules of
/// the page, and with the cookies of the app.
///
/// The files come from the engine. If the player loads the parts of a stream itself, it hears of those from ``checked(_:from:)``.
final class FyreVideoLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    /// Whether the client loads the parts of a stream for the player. If the player does that itself, it knows how fast the line is, and which
    /// quality fits.
    ///
    /// But on a Mac, it sends the cookies of the app along with each part, and keeps those of the server in the app.
    static let loadsParts: Bool = {
        #if os(macOS)
        true
        #else
        // An iPad app on a Mac has the player of the Mac.
        ProcessInfo.processInfo.isMacCatalystApp
        #endif
    }()

    private static let streamTypes: Set<String> = [
        "application/vnd.apple.mpegurl", "application/x-mpegurl", "audio/mpegurl", "audio/x-mpegurl",
    ]
    /// The largest file of a stream that the client loads. The memory has to hold a few of them at a time.
    private static let maxStreamFileBytes = 50 * 1024 * 1024
    /// Where the player gets a video in one file. For an address that it cannot load by itself, it asks this loader.
    private static let film = URL(string: "\(FyreStreamFile.scheme):/video")!

    /// Something that the player waits for. Only the queue of the loader uses it.
    private final class Wish: @unchecked Sendable {
        let request: AVAssetResourceLoadingRequest
        /// Which file of a stream it is, or `nil` for a video in one file.
        let file: FyreStreamFile?
        /// Which bytes the player wants, or `nil` for the whole file.
        let range: FyreResourceRequest.Range?
        /// What has come of a file of a stream. The bytes of any other video go to the player at once.
        var data = Data()
        /// The last address of the file, after all redirects.
        var address: URL?
        /// What the client still does with a playlist before the player gets it.
        var work: Task<Void, Never>?
        var losses = 0

        init(_ request: AVAssetResourceLoadingRequest, _ file: FyreStreamFile?) {
            (self.request, self.file) = (request, file)
            range = switch file?.kind {
            case nil: FyreResourceRequest.Range(of: request.dataRequest)
            // For a piece of a file, the player says so itself.
            case .part: request.request.value(forHTTPHeaderField: "Range").flatMap(FyreResourceRequest.Range.init(header:))
            case .playlist, .key: nil
            }
        }
    }

    private let url: URL
    private let user: FyreFileUser
    private let names: FyreNameLookup
    private let onFailure: @Sendable (FyreVideoError) -> Void
    /// Everything happens on this queue: what the player asks, and what the engine says.
    private let queue = DispatchQueue(label: "dev.fyre.video")
    /// By the numbers of their downloads.
    private var wishes: [UInt64: Wish] = [:]
    /// What the server has said about a video in one file when the player has asked for its first part.
    private var firstAnswer: FyreResourceAnswer?
    /// The page hears only once of a server that is in the network of the user.
    private var refusedServers: Set<String> = []
    /// How many parts in a row were not there.
    private var missingParts = 0
    private var isStopped = false

    init(url: URL, user: FyreFileUser, names: FyreNameLookup = .system, onFailure: @escaping @Sendable (FyreVideoError) -> Void) {
        self.url = url
        self.user = user
        self.names = names
        self.onFailure = onFailure
    }

    /// The asset for the player. It reaches the video only through this loader, and follows no reference to elsewhere. The player has to
    /// know from the start whether it is a stream.
    func asset(isStream: Bool = false) -> AVURLAsset {
        let asset = AVURLAsset(
            url: isStream ? FyreStreamFile(.playlist, at: url).address : Self.film,
            options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue]
        )
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    /// Ends all downloads.
    func stop() {
        queue.async { [self] in
            isStopped = true
            for id in wishes.keys { drop(id) }
        }
    }

    // MARK: - The player

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
    ) -> Bool {
        let file = request.request.url.flatMap(FyreStreamFile.init(address:))
        // An address in a playlist can also lead nowhere.
        guard !isStopped, file != nil || request.request.url == Self.film else { return false }
        load(Wish(request, file))
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        for (id, wish) in wishes where wish.request === request { drop(id) }
    }

    private func load(_ wish: Wish) {
        let address = wish.file?.url ?? url
        let maxBytes = wish.file == nil ? nil : Self.maxStreamFileBytes
        let file = FyreFileRequest(address == url ? .video : .part, at: address, maxBytes: maxBytes)
        let id = user.files.load(file, for: user, range: wish.range) { [weak self] id, part in
            guard let self else { return }
            queue.async { self.hear(part, of: id) }
        }
        wishes[id] = wish
    }

    private func hear(_ part: FyreResourceEvent.Part, of id: UInt64) {
        guard let wish = wishes[id] else { return }
        if let file = wish.file { hear(part, of: file, for: wish, id) } else { hear(part, ofFilmFor: wish.request, id) }
    }

    /// Nobody waits for it any more.
    private func drop(_ id: UInt64) {
        wishes.removeValue(forKey: id)?.work?.cancel()
        user.files.cancel(id)
    }

    /// Ends what cannot come. The player shows that it cannot play the video, and the page hears why if its author can change that.
    private func fail(_ id: UInt64, _ request: AVAssetResourceLoadingRequest, saying error: FyreVideoError? = nil) {
        drop(id)
        request.finishLoading(with: URLError(.badServerResponse))
        if let error { onFailure(error) }
    }

    // MARK: - A video in one file

    private func hear(_ part: FyreResourceEvent.Part, ofFilmFor request: AVAssetResourceLoadingRequest, _ id: UInt64) {
        switch part {
        case .answer(let answer):
            let first = firstAnswer ?? answer
            firstAnswer = first
            if Self.streamTypes.contains(answer.mimeType) {
                fail(id, request, saying: .stream)
            } else if answer.status == 200 {
                fail(id, request, saying: .noByteRanges)
            } else if answer.status == 206, let size = answer.size, answer.offset == UInt64(request.dataRequest?.requestedOffset ?? 0),
                      // The server can get another film while this one plays.
                      size == first.size, answer.version == first.version {
                guard let information = request.contentInformationRequest else { return }
                information.contentType = Self.contentType(of: answer.mimeType)
                information.contentLength = Int64(clamping: size)
                information.isByteRangeAccessSupported = true
            } else {
                fail(id, request)
            }
        case .bytes(let data):
            // A server can also call the list of a stream a video.
            if request.dataRequest?.currentOffset == 0, data.starts(with: Data("#E".utf8)) {
                fail(id, request, saying: .stream)
            } else {
                request.dataRequest?.respond(with: data)
            }
        case .end:
            drop(id)
            request.finishLoading()
        case .failure:
            drop(id)
            request.finishLoading(with: URLError(.networkConnectionLost))
        }
    }

    /// The type of the video as the system knows it, or MP4 if the server calls it something else.
    private static func contentType(of mimeType: String) -> String {
        if let type = UTType(mimeType: mimeType), type.conforms(to: .audiovisualContent), !type.conforms(to: .playlist) {
            return type.identifier
        }
        return UTType.mpeg4Movie.identifier
    }

    // MARK: - A stream

    private func hear(_ part: FyreResourceEvent.Part, of file: FyreStreamFile, for wish: Wish, _ id: UInt64) {
        switch part {
        case .answer(let answer):
            wish.address = answer.url
            if answer.status == (wish.range == nil ? 200 : 206), answer.offset == wish.range?.offset ?? 0 { return }
            if answer.status == 200 { return fail(id, wish.request, saying: .noByteRanges) }
            drop(id)
            // Only an error of the server can pass.
            tryAgain(wish, most: answer.status >= 500 ? 3 : 0, after: URLError(.badServerResponse))
        case .bytes(let data):
            wish.data.append(data)
        case .end where file.kind == .playlist:
            let address = wish.address ?? file.url
            let playlist = FyrePlaylist(String(decoding: wish.data, as: UTF8.self), from: address)
            // The player of a simulator never asks for the key.
            if playlist.hasProtectedParts { onFailure(.protected) }
            if playlist.beginsProtected { fail(id, wish.request) } else { grant(playlist, from: address, to: wish, id) }
        case .end:
            drop(id)
            missingParts = 0
            give(wish.data, to: wish)
        case .failure(.noAnswer):
            drop(id)
            // Without a network, it goes on until there is one. Otherwise it ends after about a minute.
            tryAgain(wish, most: user.files.isOffline ? .max : 15, after: URLError(.networkConnectionLost))
        case .failure(.tooLarge):
            fail(id, wish.request, saying: .streamFileTooLarge)
        case .failure(.notAllowed), .failure(.damaged):
            // The console of the engine says why.
            fail(id, wish.request)
        }
    }

    /// Loads a file once more a bit later, as the player does by itself.
    private func tryAgain(_ wish: Wish, most: Int, after error: any Error) {
        guard wish.losses < most else {
            guard wish.file?.kind == .part, missingParts < 3 else { return wish.request.finishLoading(with: error) }
            // The player goes on after an empty part, as it does by itself after one that is missing.
            missingParts += 1
            return give(Data(), to: wish)
        }
        wish.losses += 1
        wish.data = Data()
        queue.asyncAfter(deadline: .now() + .seconds(min(wish.losses, 4))) { [weak self] in
            guard let self, !isStopped, !wish.request.isCancelled else { return }
            load(wish)
        }
    }

    /// Gives the player a playlist, unless it does not want it any more by then.
    private func grant(_ playlist: FyrePlaylist, from address: URL, to wish: Wish, _ id: UInt64) {
        wish.work = Task { [self] in
            let text = if Self.loadsParts {
                await sortedForLine(playlist).text { $0.address.absoluteString }
            } else {
                await checked(playlist, from: address)
            }
            queue.async { [self] in
                guard wishes[id] != nil else { return }
                drop(id)
                give(Data(text.utf8), to: wish)
            }
        }
    }

    /// The playlist for a player that loads the parts itself. It only hears of those that the page may load.
    ///
    /// Nobody can check where a server sends the player on to from there. That can also be an address in the network of the user, but the page
    /// never sees the answer. A browser checks this, too. The player only chooses the right quality if it loads the parts itself.
    func checked(_ playlist: FyrePlaylist, from address: URL) async -> String {
        let parts = await user.allowed(playlist.files.filter { $0.kind == .part }.map(\.url), in: address)
        var allowed = Set(parts)
        // There can be thousands of parts, but only on a few servers. A part can also be in its address itself.
        for (server, parts) in Dictionary(grouping: parts.filter { !$0.isDataURL }, by: { $0.host() ?? "" })
        where await !names.mayLoad(from: server, on: [user.page?.host()].compactMap(\.self)) {
            allowed.subtract(parts)
            queue.async { [self] in
                if refusedServers.insert(server).inserted { onFailure(.refusedAddress(parts[0])) }
            }
        }
        return playlist.text { file in
            guard file.kind == .part else { return file.address.absoluteString }
            return allowed.contains(file.url) ? file.url.absoluteString : FyreStreamFile.nowhere
        }
    }

    /// The playlist for a player that gets the parts from the client. It only sees parts that are complete, so it does not know how fast the
    /// line is. It goes down to a lower quality when they come too late, but it never goes up.
    private func sortedForLine(_ playlist: FyrePlaylist) async -> FyrePlaylist {
        guard let best = playlist.bestQuality else { return playlist }
        let list = await sample(best.url)
        let parts = FyrePlaylist(String(decoding: list.data, as: UTF8.self), from: list.address).files.filter { $0.kind == .part }
        // If the line is too slow even for the list, the lowest quality comes first.
        var speed = 0.0
        // The first part can be the small head that all others need.
        if let part = parts.dropFirst().first ?? parts.first { speed = await sample(part.url).speed }
        return playlist.sorted(for: speed)
    }

    /// Loads a file, but only for a second, or 5 MB of it. `speed` is how many bits have come per second, without the time until the server
    /// has answered. `address` is the last one, after all redirects.
    private func sample(_ url: URL) async -> (data: Data, address: URL, speed: Double) {
        let (parts, continuation) = AsyncStream<FyreResourceEvent.Part>.makeStream()
        let id = user.files.load(FyreFileRequest(.part, at: url), for: user) { _, part in continuation.yield(part) }
        defer { user.files.cancel(id) }
        queue.asyncAfter(deadline: .now() + .seconds(1)) { continuation.finish() }
        var (data, address, begin) = (Data(), url, ContinuousClock.now)
        loading: for await part in parts {
            switch part {
            case .answer(let answer) where answer.status == 200: (address, begin) = (answer.url ?? url, .now)
            case .bytes(let bytes) where data.count < 5_000_000: data.append(bytes)
            default: break loading
            }
        }
        return (data, address, Double(data.count) * 8 / ((ContinuousClock.now - begin) / .seconds(1)))
    }

    private func give(_ data: Data, to wish: Wish) {
        let request = wish.request
        guard wish.file?.kind != .part else {
            // The player takes no part from its delegate, but it goes where that sends it. So the address has the part in it. Apple only
            // speaks of HTTP addresses there, so `StreamTests` have to watch this.
            request.redirect = URL(string: "data:application/octet-stream;base64,\(data.base64EncodedString())").map { URLRequest(url: $0) }
            request.response = request.request.url.flatMap { HTTPURLResponse(url: $0, statusCode: 302, httpVersion: nil, headerFields: nil) }
            return request.finishLoading()
        }
        if let information = request.contentInformationRequest {
            let isKey = wish.file?.kind == .key
            information.contentType = isKey ? "com.apple.streamingkeydelivery.contentkey" : UTType.m3uPlaylist.identifier
            information.contentLength = Int64(data.count)
            information.isByteRangeAccessSupported = true
        }
        if let wanted = request.dataRequest {
            let rest = data.dropFirst(Int(clamping: wanted.requestedOffset))
            wanted.respond(with: wanted.requestsAllDataToEndOfResource ? rest : rest.prefix(wanted.requestedLength))
        }
        request.finishLoading()
    }
}

private extension FyreResourceRequest.Range {
    init(of request: AVAssetResourceLoadingDataRequest?) {
        self.init(
            offset: UInt64(request?.requestedOffset ?? 0),
            length: request?.requestsAllDataToEndOfResource == true ? nil : UInt64(request?.requestedLength ?? 2)
        )
    }

    /// Reads a header such as `bytes=0-99`.
    init?(header: String) {
        guard let ends = header.wholeMatch(of: /bytes=(\d+)-(\d*)/), let first = UInt64(ends.1) else { return nil }
        self.init(offset: first, length: UInt64(ends.2).map { $0 < first ? 1 : $0 - first + 1 })
    }
}
#endif
