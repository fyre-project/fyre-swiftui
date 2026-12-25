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
