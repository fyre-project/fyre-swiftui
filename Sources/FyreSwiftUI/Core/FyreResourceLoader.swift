import CryptoKit
import Foundation
import Synchronization
import FyreBridge

/// The element that needs a file, and its page. The engine decides by that page what the element may have.
struct FyreFileUser: Sendable {
    let tabID: FyreTabID
    let nodeID: FyreNodeID
    /// The address of the page.
    let page: URL?
    /// When the page has begun. It asks again for what the client has from before.
    let pageStart: ContinuousClock.Instant
    let files: FyreResourceLoader

    /// Loads a whole file, and says which one it is. If the server still has the one of `version`, there is no data.
    func load(
        _ file: FyreFileRequest, unlessSameAs version: FyreFileVersion? = nil
    ) async throws -> (data: Data, version: FyreFileVersion) {
        let (parts, continuation) = AsyncStream<FyreResourceEvent.Part>.makeStream()
        let id = files.load(file, for: self, unlessSameAs: version) { _, part in
            continuation.yield(part)
            if part.isLast { continuation.finish() }
        }
        // It can be over before the last part, for example after a status that stands for no file.
        defer { files.cancel(id) }
        var (data, answer) = (Data(), nil as FyreResourceAnswer?)
        for await part in parts {
            switch part {
            case .answer(let new):
                // As in a browser, an image counts whatever the status is.
                guard new.status == 304 || file.kind == .image || (200..<300).contains(new.status) else {
                    throw FyreFileError.status(new.status)
                }
                answer = new
            case .bytes(let bytes):
                data.append(bytes)
            case .end:
                if let version, answer?.status == 304 { return (data, version) }
                guard let answer, !data.isEmpty else { throw FyreFileError.empty }
                return (data, FyreFileVersion(of: data, answer))
            case .failure(.noAnswer):
                throw FyreFileError.noAnswer
            case .failure(.notAllowed):
                throw FyreFileError.notAllowed
            case .failure(.tooLarge):
                throw FyreFileError.tooLarge(limitBytes: file.maxBytes ?? 0)
            case .failure(.damaged):
                throw FyreFileError.unreadable
            }
        }
        throw CancellationError()
    }

    /// Those of these parts of a stream that the page may load, if the player of the system does that itself. They are written in `playlist`.
    func allowed(_ parts: [URL], in playlist: URL) async -> [URL] {
        let answers = await files.host.checkResources(tabID: tabID, nodeID: nodeID, kind: .part, baseURL: playlist, urls: parts)
        return zip(parts, answers).filter(\.1).map(\.0)
    }
}

private extension FyreResourceEvent.Part {
    var isLast: Bool {
        switch self {
        case .answer, .bytes: false
        case .end, .failure: true
        }
    }
}

/// Which file a page needs, and what the client can do with it.
struct FyreFileRequest: Sendable {
    let kind: FyreResourceRequest.Kind
    let url: URL
    let maxBytes: Int?

    init(_ kind: FyreResourceRequest.Kind, at url: URL, maxBytes: Int? = nil) {
        self.kind = kind
        self.url = url
        self.maxBytes = maxBytes
    }

    /// The types that the client can use, as in the header `Accept`.
    var accept: String {
        switch kind {
        case .image: "image/avif, image/webp, image/jxl, image/heic, image/png, image/*;q=0.8, */*;q=0.5"
        case .model: "model/vnd.usdz+zip, model/vnd.reality, */*;q=0.5"
        // The engine writes each font as SFNT, whatever the server has sent.
        case .font, .video, .part: ""
        }
    }
}

/// Loads the images, fonts, 3D models and videos of pages. The engine does that for the client, because only the engine knows what the
/// server of a page allows (client-spec 8.2).
final class FyreResourceLoader: Sendable {
    typealias Receiver = @Sendable (_ id: UInt64, FyreResourceEvent.Part) -> Void

    private struct State {
        var lastID: UInt64 = 0
        var receivers: [UInt64: (tabID: FyreTabID, receive: Receiver)] = [:]
        var isOffline = false
    }

    fileprivate let host: any FyreEngineHost
    private let state = Mutex(State())

    init(_ host: any FyreEngineHost) { self.host = host }

    /// Whether this device has no network, as far as the client knows.
    var isOffline: Bool {
        get { state.withLock(\.isOffline) }
        set { state.withLock { $0.isOffline = newValue } }
    }

    /// `receive` gets each part of the file on a thread of the engine, and that can begin before this function returns. The number that
    /// comes back is for ``cancel(_:)``.
    func load(
        _ file: FyreFileRequest,
        for user: FyreFileUser,
        range: FyreResourceRequest.Range? = nil,
        unlessSameAs version: FyreFileVersion? = nil,
        receive: @escaping Receiver
    ) -> UInt64 {
        let id = state.withLock { state in
            state.lastID += 1
            state.receivers[state.lastID] = (user.tabID, receive)
            return state.lastID
        }
        host.loadResource(tabID: user.tabID, request: FyreResourceRequest(
            id: id, nodeID: user.nodeID, kind: file.kind, url: file.url, accept: file.accept,
            maxBytes: file.maxBytes.map(UInt64.init), knownVersion: version?.name, range: range
        ))
        return id
    }

    func cancel(_ id: UInt64) {
        guard state.withLock({ $0.receivers.removeValue(forKey: id) }) != nil else { return }
        host.cancelResource(id: id)
    }

    /// The engine has the next part of a file.
    func receive(_ event: FyreResourceEvent) {
        let receiver = state.withLock { state in
            event.part.isLast ? state.receivers.removeValue(forKey: event.id) : state.receivers[event.id]
        }
        receiver?.receive(event.id, event.part)
    }

    /// Ends all files of a tab that closes, or those of all tabs. The engine says nothing more about them.
    func close(_ tabID: FyreTabID? = nil) {
        let ended = state.withLock { state in
            let ended = state.receivers.filter { tabID == nil || $0.value.tabID == tabID }
            for id in ended.keys { state.receivers[id] = nil }
            return ended
        }
        for (id, receiver) in ended { receiver.receive(id, .failure(.noAnswer)) }
    }
}

/// Why a page does not get a file.
enum FyreFileError: Error, LocalizedError, Sendable, Equatable {
    case noAnswer
    /// The page may not load it. The console of the engine says why.
    case notAllowed
    case status(Int)
    case tooLarge(limitBytes: Int)
    case empty
    /// It is no image, for example.
    case unreadable

    var errorDescription: String? {
        switch self {
        case .noAnswer: "The server does not answer."
        case .notAllowed: "The page may not load this file."
        case .status(let status): "The server has answered with the status \(status)."
        case .tooLarge(let limitBytes): "The file has more than \(limitBytes) bytes."
        case .empty: "The file is empty."
        case .unreadable: "The app cannot read this file."
        }
    }
}

extension Error {
    /// Whether it is certain that there is no file to show. Without an answer, nobody knows what the server has.
    var isAnswer: Bool {
        (self as? FyreFileError).map { $0 != .noAnswer } ?? (self is FyreFontRegistrationError)
    }
}

/// Says which file a loader has. So a page that asks again does not have to load the same file once more.
struct FyreFileVersion: Sendable {
    let digest: SHA256Digest
    /// What the server calls it. `nil` if nobody can ask whether it still has this file.
    let name: String?
    /// `false` after `Cache-Control: no-store`. Then the file is only for the page that has asked for it.
    let mayBeKept: Bool

    init(of file: Data, _ answer: FyreResourceAnswer) {
        digest = SHA256.hash(data: file)
        (name, mayBeKept) = (answer.version, answer.mayBeKept)
    }
}

/// What a loader keeps a file under: its address, and the origin of the page that has asked for it.
///
/// For a page of another origin, it is as if nobody had loaded the file. Otherwise that page could find out what the
/// user has open, or show a file that its own request would not get.
struct FyreDownload: Hashable, Sendable {
    let url: URL
    let origin: String?

    /// `page` is the address of the page, or `nil` if the app itself asks.
    init(_ url: URL, for page: URL?) {
        self.url = url
        origin = page?.origin
    }
}

/// What the elements of one page wait for together. Another page asks for itself, because its server can allow something else.
struct FyreFileWait: Hashable, Sendable {
    let download: FyreDownload
    /// `nil` on a screen of the app.
    private let tabID: FyreTabID?
    private let pageStart: ContinuousClock.Instant?

    init(_ url: URL, for user: FyreFileUser?) {
        download = FyreDownload(url, for: user?.page)
        (tabID, pageStart) = (user?.tabID, user?.pageStart)
    }
}

extension URL {
    /// The scheme, the host and the port of a page. One without a host, such as `about:blank`, stands for itself.
    var origin: String {
        FyreAddress(absoluteString)?.origin ?? absoluteString
    }
}
