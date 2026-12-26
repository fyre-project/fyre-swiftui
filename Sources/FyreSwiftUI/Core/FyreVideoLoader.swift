#if !os(watchOS)
import AVFoundation
import Foundation
import FyreBridge
import UniformTypeIdentifiers

/// Answers what `AVPlayer` asks for: a video in one file, or the files of a stream (HLS). By itself, the player would load from every
/// address, also from one in the network of the user, and with the cookies of the app.
///
/// ``FyreVideoFiles`` loads the files, and ``grant(_:to:)`` decides who loads the parts of a stream.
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

    /// What passes when a phone changes its network, or when a server is busy.
    private static let passingErrors: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
    ]

    /// Something that the player waits for. Only the queue of the loader uses it.
    private final class Wish: @unchecked Sendable {
        let request: AVAssetResourceLoadingRequest
        /// Which file of a stream it is, or `nil` for a video in one file.
        let file: FyreStreamFile?
        /// What has come of a file of a stream. The bytes of any other video go to the player at once.
        var data = Data()
        /// The last address of the file, after all redirects.
        var address: URL?
        var losses = 0

        init(_ request: AVAssetResourceLoadingRequest, _ file: FyreStreamFile?) { (self.request, self.file) = (request, file) }
    }

    private let url: URL
    private let files: FyreVideoFiles
    private let onFailure: @Sendable (FyreVideoError) -> Void
    /// Everything happens on this queue: what the player asks, and the news of the files.
    private let queue = DispatchQueue(label: "dev.fyre.video")
    private var wishes: [URLSessionTask: Wish] = [:]
    /// The page hears only once of a server that it may not load from.
    private var refusedServers: Set<URL> = []
    /// How many parts in a row were not there.
    private var missingParts = 0

    init(url: URL, page: URL?, names: FyreNameLookup, onFailure: @escaping @Sendable (FyreVideoError) -> Void) {
        self.url = url
        files = FyreVideoFiles(of: url, for: page, names: names, on: queue)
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

    /// Ends all connections.
    func stop() {
        queue.async { [self] in
            wishes = [:]
            files.stop()
        }
    }

    // MARK: - The player

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
    ) -> Bool {
        let file = request.request.url.flatMap(FyreStreamFile.init(address:))
        // An address in a playlist can also lead nowhere.
        guard !files.isStopped, file != nil || request.request.url == Self.film else { return false }
        load(Wish(request, file))
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        for (task, wish) in wishes where wish.request === request { drop(task) }
    }

    private func load(_ wish: Wish) {
        let range = switch wish.file?.kind {
        case nil: Self.range(of: wish.request.dataRequest)
        // For a piece of a file, the player says so itself.
        case .part: wish.request.request.value(forHTTPHeaderField: "Range")
        case .playlist, .key: String?.none
        }
        var task: URLSessionTask?
        task = files.load(wish.file?.url ?? url, range: range) { [weak self] news in
            guard let self, let task, !files.isStopped else { return }
            if let file = wish.file { hear(news, of: file, for: wish, task) } else { hear(news, ofFilmFor: wish.request, task) }
        }
        if let task { wishes[task] = wish }
    }

    /// Nobody waits for it any more.
    private func drop(_ task: URLSessionTask) {
        files.cancel(task)
        wishes[task] = nil
    }

    private static func range(of request: AVAssetResourceLoadingDataRequest?) -> String {
        guard let request else { return "bytes=0-1" }
        let last = request.requestsAllDataToEndOfResource ? "" : "\(request.requestedOffset + Int64(request.requestedLength) - 1)"
        return "bytes=\(request.requestedOffset)-\(last)"
    }

    /// Ends what cannot come. The player shows that it cannot play the video, and the page hears why if its author can change that.
    private func fail(_ task: URLSessionTask, _ request: AVAssetResourceLoadingRequest, saying error: FyreVideoError? = nil) {
        drop(task)
        request.finishLoading(with: URLError(.badServerResponse))
        if let error { onFailure(error) }
    }

    private func tellRefusal(of address: URL) {
        if refusedServers.insert(address.server).inserted { onFailure(.refusedAddress(address)) }
    }

    // MARK: - A video in one file

    private func hear(_ news: FyreVideoFiles.News, ofFilmFor request: AVAssetResourceLoadingRequest, _ task: URLSessionTask) {
        switch news {
        case .answer(let answer):
            let offset = request.dataRequest?.requestedOffset ?? 0
            if Self.streamTypes.contains(answer.mimeType?.lowercased() ?? "") {
                fail(task, request, saying: .stream)
            } else if answer.statusCode == 200 {
                fail(task, request, saying: .noByteRanges)
            } else if answer.statusCode == 206, let length = Self.length(in: answer, from: offset) {
                guard let information = request.contentInformationRequest else { return }
                information.contentType = Self.contentType(of: answer.mimeType)
                information.contentLength = length
                information.isByteRangeAccessSupported = true
            } else {
                fail(task, request)
            }
        case .bytes(let data):
            // A server can also call the list of a stream a video.
            if request.dataRequest?.currentOffset == 0, data.starts(with: Data("#E".utf8)) {
                fail(task, request, saying: .stream)
            } else {
                request.dataRequest?.respond(with: data)
            }
        case .end(let error):
            drop(task)
            if let error { request.finishLoading(with: error) } else { request.finishLoading() }
        case .refused(let address):
            fail(task, request)
            tellRefusal(of: address)
        }
    }

    /// The size of the whole video, from `Content-Range: bytes 0-1/5000`. `nil` if the part starts elsewhere.
    private static func length(in response: HTTPURLResponse, from offset: Int64) -> Int64? {
        guard let range = response.value(forHTTPHeaderField: "Content-Range"), range.hasPrefix("bytes \(offset)-") else {
            return nil
        }
        return range.split(separator: "/").last.flatMap { Int64($0) }
    }

    /// The type of the video as the system knows it, or MP4 if the server calls it something else.
    private static func contentType(of mimeType: String?) -> String {
        if let mimeType, let type = UTType(mimeType: mimeType),
           type.conforms(to: .audiovisualContent), !type.conforms(to: .playlist) {
            return type.identifier
        }
        return UTType.mpeg4Movie.identifier
    }

    // MARK: - A stream

    private func hear(_ news: FyreVideoFiles.News, of file: FyreStreamFile, for wish: Wish, _ task: URLSessionTask) {
        switch news {
        case .answer(let answer):
            wish.address = answer.url
            let isPiece = task.originalRequest?.value(forHTTPHeaderField: "Range") != nil
            if answer.statusCode == (isPiece ? 206 : 200) { return }
            if isPiece, answer.statusCode == 200 { return fail(task, wish.request, saying: .noByteRanges) }
            drop(task)
            // Only an error of the server can pass.
            tryAgain(wish, most: answer.statusCode >= 500 ? 3 : 0, after: URLError(.badServerResponse))
        case .bytes(let data):
            wish.data.append(data)
            if wish.data.count > Self.maxStreamFileBytes { fail(task, wish.request, saying: .streamFileTooLarge) }
        case .end(let error):
            drop(task)
            if let error {
                let code = (error as? URLError)?.code ?? .unknown
                // Without a network, it goes on until there is one. Otherwise it ends after about a minute.
                tryAgain(wish, most: code == .notConnectedToInternet ? .max : Self.passingErrors.contains(code) ? 15 : 0, after: error)
            } else if file.kind == .playlist {
                let playlist = FyrePlaylist(String(decoding: wish.data, as: UTF8.self), from: wish.address ?? file.url)
                // The player of a simulator never asks for the key.
                if playlist.hasProtectedParts { onFailure(.protected) }
                if playlist.beginsProtected { fail(task, wish.request) } else { grant(playlist, to: wish) }
            } else {
                missingParts = 0
                give(wish.data, to: wish)
            }
        case .refused(let address):
            fail(task, wish.request)
            // This is the address of a key for FairPlay.
            if address.scheme == "skd" { onFailure(.protected) } else { tellRefusal(of: address) }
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
            guard let self, !wish.request.isCancelled else { return }
            load(wish)
        }
    }

    private func grant(_ playlist: FyrePlaylist, to wish: Wish) {
        Task { [self] in
            let text = if Self.loadsParts {
                await sortedForLine(playlist).text { $0.address.absoluteString }
            } else {
                await checked(playlist)
            }
            queue.async { [self] in
                if !files.isStopped, !wish.request.isCancelled { give(Data(text.utf8), to: wish) }
            }
        }
    }

    /// The playlist for a player that loads the parts itself. It gets the address of each part from which the page may load.
    ///
    /// Nobody can check where a server sends the player on to from there. That can also be an address in the network of the user, but the page
    /// never sees the answer. A browser checks this, too. The player only chooses the right quality if it loads the parts itself.
    private func checked(_ playlist: FyrePlaylist) async -> String {
        // There can be thousands of parts, but only on a few servers.
        let parts = playlist.files.filter { $0.kind == .part }.map { ($0.url.server, $0.url) }
        var refused: Set<URL> = []
        for (server, part) in Dictionary(parts, uniquingKeysWith: { first, _ in first }) where await !files.mayLoad(from: part) {
            refused.insert(server)
            queue.async { [self] in tellRefusal(of: part) }
        }
        return playlist.text { file in
            guard file.kind == .part else { return file.address.absoluteString }
            return refused.contains(file.url.server) ? FyreStreamFile.nowhere : file.url.absoluteString
        }
    }

    /// The playlist for a player that gets the parts from the client. It only sees parts that are complete, so it does not know how fast the
    /// line is. It goes down to a lower quality when they come too late, but it never goes up.
    private func sortedForLine(_ playlist: FyrePlaylist) async -> FyrePlaylist {
        guard let best = playlist.bestQuality else { return playlist }
        let list = await files.sample(best.url)
        let parts = FyrePlaylist(String(decoding: list.data, as: UTF8.self), from: list.address).files.filter { $0.kind == .part }
        // If the line is too slow even for the list, the lowest quality comes first.
        var speed = 0.0
        // The first part can be the small head that all others need.
        if let part = parts.dropFirst().first ?? parts.first { speed = await files.sample(part.url).speed }
        return playlist.sorted(for: speed)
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

private extension URL {
    /// The address without its path. A page may load everything from a server, or nothing.
    var server: URL { URL(string: "/", relativeTo: self)?.absoluteURL ?? self }
}
#endif
