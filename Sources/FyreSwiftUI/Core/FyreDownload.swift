import CryptoKit
import Foundation
import Synchronization
import FyreBridge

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

/// Says which file a loader has. So a page that asks again does not have to load the same file once more.
struct FyreFileVersion: Sendable {
    let digest: SHA256Digest
    /// `false` after `Cache-Control: no-store`. Then the file is only for the page that has asked for it.
    let mayBeKept: Bool
    /// `nil` if nobody can ask a server whether it still has this file.
    let source: FyreFileSource?

    init(of file: Data, mayBeKept: Bool = true) {
        digest = SHA256.hash(data: file)
        self.mayBeKept = mayBeKept
        source = nil
    }

    /// `task` is the download, if the client has loaded the file itself.
    init(of file: Data, from task: URLSessionTask) {
        digest = SHA256.hash(data: file)
        mayBeKept = task.fileMayBeKept
        source = mayBeKept ? FyreFileSource(of: task.response, from: task.currentRequest?.url) : nil
    }
}

extension URLSessionTask {
    /// `false` after `Cache-Control: no-store`.
    var fileMayBeKept: Bool {
        let rules = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Cache-Control")
        return rules?.lowercased().contains("no-store") != true
    }
}

/// Where a file has come from, and how the server there knows it again.
struct FyreFileSource: Equatable, Sendable {
    /// The last address, after all redirects. Another one can have the same tag for another file.
    let url: URL
    let tag: String?
    let date: String?

    init?(of answer: URLResponse?, from url: URL?) {
        guard let url, let answer = answer as? HTTPURLResponse else { return nil }
        func header(_ name: String) -> String? { answer.value(forHTTPHeaderField: name) }
        self.url = url
        tag = header("ETag")
        // `Vary: *` means that more than the request decides which file comes. Then a date could belong to any of them.
        date = header("Vary")?.contains("*") == true ? nil : header("Last-Modified")
        if tag == nil, date == nil { return nil }
    }
}

/// A `URLSession` for each site, with an HTTP cache in memory. From one that all sites share, a page could tell what the
/// others have loaded: it answers at once for a file in the cache, and sooner over a connection that is already open.
final class FyreSiteSessions: Sendable {
    /// The system keeps no file that is larger than a twentieth of this.
    #if os(watchOS)
    private static let cacheSize = 4 * 1024 * 1024
    #else
    private static let cacheSize = 20 * 1024 * 1024
    #endif

    private let configuration: URLSessionConfiguration
    private let delegate: any URLSessionDelegate
    private let sessions = Mutex<[String?: URLSession]>([:])

    init(configuration: URLSessionConfiguration, delegate: any URLSessionDelegate) {
        // The app keeps its own as it is.
        self.configuration = configuration.copy() as? URLSessionConfiguration ?? configuration
        self.delegate = delegate
    }

    /// `page` is the address of a page, or `nil` if the app itself asks.
    subscript(page: URL?) -> URLSession {
        let origin = page?.origin
        return sessions.withLock { sessions in
            if let session = sessions[origin] { return session }
            configuration.urlCache = URLCache(memoryCapacity: Self.cacheSize, diskCapacity: 0)
            // Without a queue the session makes a serial one. Only that keeps the pieces of a download in order.
            let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            sessions[origin] = session
            return session
        }
    }

    /// The same request, but the server only has to send another file than the one of `version`.
    ///
    /// The system asks by itself about a file in its cache, and only when that is no longer good. So the client only asks about
    /// one that is not there, mostly because it is too large.
    func request(_ request: URLRequest, for page: URL?, unlessSameAs version: FyreFileVersion?) -> URLRequest {
        guard let source = version?.source else { return request }
        let cached = self[page].configuration.urlCache?.cachedResponse(for: request)?.response
        let asks = source.url == request.url && source != FyreFileSource(of: cached, from: request.url)
        var request = request
        // Behind a redirect, they are still there from the last address. Another one does not hear of the file.
        request.setValue(asks ? source.tag : nil, forHTTPHeaderField: "If-None-Match")
        request.setValue(asks ? source.date : nil, forHTTPHeaderField: "If-Modified-Since")
        // If the server still has the same file, the system would take the one in its cache for it, which can be an older one.
        request.cachePolicy = asks ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
        return request
    }

    func clearCaches() {
        for session in sessions.withLock({ Array($0.values) }) { session.configuration.urlCache?.removeAllCachedResponses() }
    }

    func invalidateAndCancel() {
        for session in sessions.withLock({ Array($0.values) }) { session.invalidateAndCancel() }
    }
}

extension Error {
    /// Whether the server has answered, but has no file that the client can show. Any other error leaves open what it has.
    var isAnswer: Bool {
        switch self as any Error {
        case FyreImageLoadError.transportFailed, FyreFontRegistrationError.transportFailed: false
        case is FyreImageLoadError, is FyreFontRegistrationError: true
        default: false
        }
    }
}

extension URL {
    /// The scheme, the host and the port of a page. One without a host, such as `about:blank`, stands for itself.
    var origin: String {
        FyreAddress(absoluteString)?.origin ?? absoluteString
    }
}
