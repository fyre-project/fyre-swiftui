import Foundation
import Synchronization
import FyreBridge

extension URLSessionConfiguration {
    /// For the images and fonts of a page. The page chooses the address, so the request carries nothing that would
    /// make it a request of the user.
    static var fyreDownloads: URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 6
        return config
    }
}

/// Loads the images, 3D models and fonts of pages over HTTP, if the app has no fetcher of its own.
///
/// It checks every address and every redirect, takes only an answer with a status of 2xx, and ends a download that gets too
/// large, or that nobody waits for any more.
final class FyreFileFetcher: Sendable {
    /// What is different for the kinds of files.
    struct Kind: Sendable {
        let context: FyreNode.FyreURLContext
        /// The types that the client can use, or `nil` for any.
        let types: String?
        let errors: any FyreFileError.Type

        /// Also for 3D models.
        static let image = Kind(context: .image, types: nil, errors: FyreImageLoadError.self)
        static let font = Kind(
            context: .font,
            types: "font/ttf, font/otf, font/sfnt, font/collection, application/octet-stream;q=0.5",
            errors: FyreFontRegistrationError.self
        )
    }

    /// Weak-referencing `URLSessionDataDelegate` trampoline that breaks the strong
    /// `URLSession -> delegate -> URLSession` retain cycle on custom-configured fetchers.
    private final class DelegateTrampoline: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        weak var owner: FyreFileFetcher?

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            guard let owner else {
                completionHandler(nil)
                return
            }
            owner.handleRedirection(task: task, newRequest: request, completionHandler: completionHandler)
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
        ) {
            guard let owner else {
                completionHandler(.cancel)
                return
            }
            owner.handleResponse(dataTask: dataTask, response: response, completionHandler: completionHandler)
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive data: Data
        ) {
            guard let owner else {
                dataTask.cancel()
                return
            }
            owner.handleData(dataTask: dataTask, data: data)
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didCompleteWithError error: (any Error)?
        ) {
            owner?.handleCompletion(task: task, error: error)
        }

        func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {
            owner?.handleSessionInvalidated()
        }
    }

    private typealias Answer = (data: Data, statusCode: Int?)

    private struct ActiveTransfer {
        let page: URL?
        let maxBytes: Int
        let version: FyreFileVersion?
        var statusCode: Int?
        var data: Data = Data()
        var failure: (any Error)?
        var continuation: CheckedContinuation<Answer, any Error>?
    }

    private let kind: Kind
    private let names: FyreNameLookup
    let sessions: FyreSiteSessions
    private let lock = Mutex<[URLSessionTask: ActiveTransfer]>([:])

    init(_ kind: Kind, configuration: URLSessionConfiguration, names: FyreNameLookup = .system) {
        self.kind = kind
        self.names = names
        let trampoline = DelegateTrampoline()
        self.sessions = FyreSiteSessions(configuration: configuration, delegate: trampoline)
        trampoline.owner = self
    }

    deinit { invalidate() }

    /// Ends all downloads. There can be no others after that.
    func invalidate() {
        sessions.invalidateAndCancel()
        handleSessionInvalidated()
    }

    /// Loads a file for a page. The status is 304 if the server still has the file of `version`.
    func fetch(
        from url: URL, for page: URL?, maxBytes: Int, unlessSameAs version: FyreFileVersion? = nil
    ) async throws -> (data: Data, statusCode: Int?, task: URLSessionTask) {
        guard url.isWebsite else { throw kind.errors.unsupportedScheme(url.scheme?.lowercased() ?? "") }
        guard maxBytes > 0 else { throw kind.errors.tooLarge(limitBytes: 0) }
        guard await FyreNode.canLoad(from: url, on: page, names: names) else { throw kind.errors.refusedAddress }
        try Task.checkCancellation()

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .useProtocolCachePolicy
        request.setValue(kind.types, forHTTPHeaderField: "Accept")
        request = sessions.request(request, for: page, unlessSameAs: version)
        let task = sessions[page].dataTask(with: request)

        let answer: Answer = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let shouldCancelNow: Bool = lock.withLock { transfers in
                    if Task.isCancelled {
                        return true
                    }
                    transfers[task] = ActiveTransfer(
                        page: page,
                        maxBytes: maxBytes,
                        version: version,
                        continuation: continuation
                    )
                    return false
                }
                if shouldCancelNow {
                    task.cancel()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                task.resume()
            }
        } onCancel: {
            let pending: CheckedContinuation<Answer, any Error>? = lock.withLock { transfers in
                guard var entry = transfers.removeValue(forKey: task) else {
                    return nil
                }
                let cont = entry.continuation
                entry.continuation = nil
                return cont
            }
            task.cancel()
            pending?.resume(throwing: CancellationError())
        }
        return (answer.data, answer.statusCode, task)
    }

    /// Loads a file, and says which one it is. If that is still `version`, there is no data.
    func fetchFile(
        from url: URL, for page: URL?, maxBytes: Int, unlessSameAs version: FyreFileVersion?
    ) async throws -> (data: Data, version: FyreFileVersion) {
        let (data, statusCode, task) = try await fetch(from: url, for: page, maxBytes: maxBytes, unlessSameAs: version)
        if statusCode == 304, let version { return (data, version) }
        return (data, FyreFileVersion(of: data, from: task))
    }

    private func handleRedirection(
        task: URLSessionTask,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let transfer = lock.withLock { $0[task] }
        // Without a page, the app itself has asked for the first address.
        let page = transfer?.page ?? task.originalRequest?.url
        Task { [self] in
            let next = await request.checkedRedirect(on: page, context: kind.context, names: names)
            if next == nil {
                lock.withLock { $0[task]?.failure = kind.errors.refusedAddress }
                // Otherwise the redirect itself counts as the answer.
                task.cancel()
            }
            completionHandler(next.map { sessions.request($0, for: transfer?.page, unlessSameAs: transfer?.version) })
        }
    }

    private func handleResponse(
        dataTask: URLSessionDataTask,
        response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        var disposition: URLSession.ResponseDisposition = .allow

        lock.withLock { transfers in
            guard var entry = transfers[dataTask] else {
                disposition = .cancel
                return
            }
            if let http = response as? HTTPURLResponse {
                entry.statusCode = http.statusCode
                if http.statusCode == 304, entry.version != nil {
                    // It is still the same file, so nothing follows.
                    transfers[dataTask] = entry
                    return
                }
                if !(200..<300).contains(http.statusCode) {
                    entry.failure = kind.errors.invalidHTTPStatus(http.statusCode)
                    transfers[dataTask] = entry
                    disposition = .cancel
                    return
                }
            }
            if response.expectedContentLength > 0,
               response.expectedContentLength > Int64(entry.maxBytes) {
                entry.failure = kind.errors.tooLarge(limitBytes: entry.maxBytes)
                transfers[dataTask] = entry
                disposition = .cancel
                return
            }
            if response.expectedContentLength > 0,
               response.expectedContentLength <= Int64(min(entry.maxBytes, 4 * 1024 * 1024)) {
                entry.data.reserveCapacity(Int(response.expectedContentLength))
            }
            transfers[dataTask] = entry
        }

        completionHandler(disposition)
    }

    private func handleData(dataTask: URLSessionDataTask, data: Data) {
        let exceeded: Bool = lock.withLock { transfers in
            guard var entry = transfers[dataTask] else {
                return true
            }
            let projected = entry.data.count.addingReportingOverflow(data.count)
            if projected.overflow || projected.partialValue > entry.maxBytes {
                entry.failure = kind.errors.tooLarge(limitBytes: entry.maxBytes)
                entry.data.removeAll(keepingCapacity: false)
                transfers[dataTask] = entry
                return true
            }
            entry.data.append(data)
            transfers[dataTask] = entry
            return false
        }
        if exceeded {
            dataTask.cancel()
        }
    }

    private func handleCompletion(task: URLSessionTask, error: (any Error)?) {
        let finished: ActiveTransfer? = lock.withLock { transfers in
            transfers.removeValue(forKey: task)
        }
        guard let transfer = finished, let continuation = transfer.continuation else {
            return
        }

        if let explicitFailure = transfer.failure {
            continuation.resume(throwing: explicitFailure)
            return
        }
        if let error {
            if let urlError = error as? URLError, urlError.code == .cancelled {
                continuation.resume(throwing: CancellationError())
            } else {
                continuation.resume(throwing: kind.errors.transportFailed(error.localizedDescription))
            }
            return
        }
        guard !transfer.data.isEmpty || transfer.statusCode == 304 else {
            continuation.resume(throwing: kind.errors.empty)
            return
        }
        continuation.resume(returning: (transfer.data, transfer.statusCode))
    }

    private func handleSessionInvalidated() {
        let pending: [CheckedContinuation<Answer, any Error>] = lock.withLock { transfers in
            let continuations = transfers.values.compactMap(\.continuation)
            transfers.removeAll()
            return continuations
        }
        for continuation in pending {
            continuation.resume(throwing: CancellationError())
        }
    }
}

/// Why there is no file. Images and fonts have errors of their own, which say the same.
protocol FyreFileError: Error {
    static func unsupportedScheme(_ scheme: String) -> Self
    static var refusedAddress: Self { get }
    static func invalidHTTPStatus(_ status: Int) -> Self
    static func tooLarge(limitBytes: Int) -> Self
    static var empty: Self { get }
    static func transportFailed(_ message: String) -> Self
}

extension FyreImageLoadError: FyreFileError {
    static func tooLarge(limitBytes: Int) -> Self { .responseTooLarge(limitBytes: limitBytes) }
    static var empty: Self { .emptyResponse }
}

extension FyreFontRegistrationError: FyreFileError {
    static func tooLarge(limitBytes: Int) -> Self { .dataTooLarge(limitBytes: limitBytes) }
    static var empty: Self { .emptyData }
}

/// Default `URLSession`-backed ``FyreImageResourceFetcher`` enforcing `http`/`https` allowlisting, a check of
/// every redirect, HTTP 2xx status validation, streaming byte caps, and prompt task cancellation.
public final class FyreDefaultImageFetcher: FyreImageResourceFetcher, Sendable {
    private static let shared = FyreFileFetcher(.image, configuration: .fyreDownloads)

    let files: FyreFileFetcher

    public init() { files = Self.shared }

    public convenience init(configuration: URLSessionConfiguration) {
        self.init(configuration: configuration, names: .system)
    }

    init(configuration: URLSessionConfiguration, names: FyreNameLookup) {
        files = FyreFileFetcher(.image, configuration: configuration, names: names)
    }

    /// Cancels any in-flight tasks and invalidates the underlying custom `URLSession`.
    /// No-op for instances backed by the shared default session.
    public func invalidate() {
        if files !== Self.shared { files.invalidate() }
    }

    /// Forgets the files that it has loaded.
    func clearCache() { files.sessions.clearCaches() }

    public func fetchImageData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreImageFetchResponse {
        let answer = try await files.fetch(from: url, for: page, maxBytes: maxBytes)
        return FyreImageFetchResponse(data: answer.data, statusCode: answer.statusCode, mayBeKept: answer.task.fileMayBeKept)
    }
}

/// Default `URLSession`-backed ``FyreFontResourceFetcher`` with the same rules as ``FyreDefaultImageFetcher``.
public final class FyreDefaultFontFetcher: FyreFontResourceFetcher, Sendable {
    private static let shared = FyreFileFetcher(.font, configuration: .fyreDownloads)

    let files: FyreFileFetcher

    public init() { files = Self.shared }

    public convenience init(configuration: URLSessionConfiguration) {
        self.init(configuration: configuration, names: .system)
    }

    init(configuration: URLSessionConfiguration, names: FyreNameLookup) {
        files = FyreFileFetcher(.font, configuration: configuration, names: names)
    }

    /// Cancels any in-flight tasks and invalidates the underlying custom `URLSession`.
    /// No-op for instances backed by the shared default session.
    public func invalidate() {
        if files !== Self.shared { files.invalidate() }
    }

    /// Forgets the files that it has loaded.
    func clearCache() { files.sessions.clearCaches() }

    public func fetchFontData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreFontFetchResponse {
        let answer = try await files.fetch(from: url, for: page, maxBytes: maxBytes)
        return FyreFontFetchResponse(data: answer.data, statusCode: answer.statusCode, mayBeKept: answer.task.fileMayBeKept)
    }
}

extension FyreImageResourceFetcher {
    /// Loads a file, and says which one it is. If that is still `version`, there can be no data.
    ///
    /// Only the client's own fetcher asks the server that. Any other one has a cache for this.
    func fetchFile(
        from url: URL, for page: URL?, maxBytes: Int, unlessSameAs version: FyreFileVersion?
    ) async throws -> (data: Data, version: FyreFileVersion) {
        if let files = (self as? FyreDefaultImageFetcher)?.files {
            return try await files.fetchFile(from: url, for: page, maxBytes: maxBytes, unlessSameAs: version)
        }
        let answer = try await fetchImageData(from: url, for: page, maxBytes: maxBytes)
        return (answer.data, FyreFileVersion(of: answer.data, mayBeKept: answer.mayBeKept))
    }
}

extension FyreFontResourceFetcher {
    /// The same for a font.
    func fetchFile(
        from url: URL, for page: URL?, maxBytes: Int, unlessSameAs version: FyreFileVersion?
    ) async throws -> (data: Data, version: FyreFileVersion) {
        if let files = (self as? FyreDefaultFontFetcher)?.files {
            return try await files.fetchFile(from: url, for: page, maxBytes: maxBytes, unlessSameAs: version)
        }
        let answer = try await fetchFontData(from: url, for: page, maxBytes: maxBytes)
        return (answer.data, FyreFileVersion(of: answer.data, mayBeKept: answer.mayBeKept))
    }
}
