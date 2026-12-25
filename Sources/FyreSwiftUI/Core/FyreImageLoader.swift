import CoreGraphics
import Foundation
import ImageIO
import os
import SwiftUI
import Synchronization
import FyreBridge

extension URL {
    /// Whether the address is `data:...`, which holds the content itself.
    var isDataURL: Bool {
        scheme?.lowercased() == "data"
    }
}

extension Task where Failure == any Error {
    /// Like `value`, but a caller that is cancelled does not wait for the end of this task.
    var valueUnlessCancelled: Success {
        get async throws {
            let values = AsyncThrowingStream<Success, any Error> { continuation in
                Task<Void, Never>.detached {
                    do {
                        continuation.yield(try await value)
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
            }
            for try await value in values { return value }
            throw _Concurrency.CancellationError()
        }
    }
}

/// Errors raised while fetching or decoding remote images through ``FyreImageLoader``.
public enum FyreImageLoadError: Error, LocalizedError, Sendable, Equatable {
    case unsupportedScheme(String)
    /// A page may not load from this address, or from the one that the server has redirected to.
    case refusedAddress
    case invalidHTTPStatus(Int)
    case responseTooLarge(limitBytes: Int)
    case emptyResponse
    case decodeFailed
    case transportFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedScheme(let scheme):
            return "Unsupported image URL scheme '\(scheme)'."
        case .refusedAddress:
            return "The image has an address that is not allowed."
        case .invalidHTTPStatus(let status):
            return "Image request failed with HTTP status \(status)."
        case .responseTooLarge(let limitBytes):
            return "Image response exceeded the maximum allowed size (\(limitBytes) bytes)."
        case .emptyResponse:
            return "Image response was empty."
        case .decodeFailed:
            return "Unable to decode image data."
        case .transportFailed(let message):
            return message
        }
    }
}

/// Decoded, thread-safe CoreGraphics image ready for zero-copy SwiftUI presentation.
public struct FyreDecodedImage: @unchecked Sendable {
    public let cgImage: CGImage
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let byteCost: Int

    public init(cgImage: CGImage) {
        self.cgImage = cgImage
        self.pixelWidth = cgImage.width
        self.pixelHeight = cgImage.height
        let computed = cgImage.bytesPerRow.multipliedReportingOverflow(by: cgImage.height)
        self.byteCost = computed.overflow ? Int.max : max(0, computed.partialValue)
    }

    /// Converts the decoded bitmap into a `SwiftUI.Image` at the requested display scale.
    public func swiftUIImage(scale: CGFloat) -> SwiftUI.Image {
        let safeScale = (scale.isFinite && scale > 0) ? scale : 1.0
        return SwiftUI.Image(decorative: cgImage, scale: safeScale, orientation: .up)
    }
}

/// Cache and decoding safety limits for ``FyreImageLoader``.
public struct FyreImageLoaderConfiguration: Sendable, Equatable {
    public var maxEntries: Int
    public var maxMemoryBytes: Int
    public var maxDownloadBytes: Int
    public var maxPixelDimension: Int

    public static var `default`: FyreImageLoaderConfiguration {
        #if os(watchOS)
        return FyreImageLoaderConfiguration(
            maxEntries: 16,
            maxMemoryBytes: 16 * 1024 * 1024,
            maxDownloadBytes: 8 * 1024 * 1024,
            maxPixelDimension: 1024
        )
        #else
        return FyreImageLoaderConfiguration(
            maxEntries: 64,
            maxMemoryBytes: 64 * 1024 * 1024,
            maxDownloadBytes: 20 * 1024 * 1024,
            maxPixelDimension: 4096
        )
        #endif
    }

    public init(
        maxEntries: Int,
        maxMemoryBytes: Int,
        maxDownloadBytes: Int,
        maxPixelDimension: Int
    ) {
        self.maxEntries = max(0, maxEntries)
        self.maxMemoryBytes = max(0, maxMemoryBytes)
        self.maxDownloadBytes = max(1, maxDownloadBytes)
        self.maxPixelDimension = max(1, maxPixelDimension)
    }
}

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

/// Default `URLSession`-backed ``FyreImageResourceFetcher`` enforcing `http`/`https` allowlisting, a check of
/// every redirect, HTTP 2xx status validation, streaming byte caps, and prompt task cancellation.
public final class FyreDefaultImageFetcher: FyreImageResourceFetcher, Sendable {
    private static let sharedClient = StreamingClient(configuration: .fyreDownloads, ownsSession: false, names: .system)

    private let client: StreamingClient
    private let ownsClient: Bool

    internal var debugStreamingClientForTesting: AnyObject { client }

    public init() {
        self.client = Self.sharedClient
        self.ownsClient = false
    }

    public convenience init(configuration: URLSessionConfiguration) {
        self.init(configuration: configuration, names: .system)
    }

    init(configuration: URLSessionConfiguration, names: FyreNameLookup) {
        self.client = StreamingClient(configuration: configuration, ownsSession: true, names: names)
        self.ownsClient = true
    }

    deinit {
        if ownsClient {
            client.invalidate()
        }
    }

    /// Cancels any in-flight tasks and invalidates the underlying custom `URLSession`.
    /// No-op for instances backed by the shared default session.
    public func invalidate() {
        guard ownsClient else { return }
        client.invalidate()
    }

    /// Forgets the files that it has loaded.
    func clearCache() { client.sessions.clearCaches() }

    public func fetchImageData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreImageFetchResponse {
        try await fetch(from: url, for: page, maxBytes: maxBytes, unlessSameAs: nil).response
    }

    /// The status is 304 if the server still has the file of `version`.
    fileprivate func fetch(
        from url: URL, for page: URL?, maxBytes: Int, unlessSameAs version: FyreFileVersion?
    ) async throws -> (response: FyreImageFetchResponse, task: URLSessionTask) {
        guard url.isWebsite else {
            throw FyreImageLoadError.unsupportedScheme(url.scheme?.lowercased() ?? "")
        }
        guard maxBytes > 0 else {
            throw FyreImageLoadError.responseTooLarge(limitBytes: 0)
        }
        return try await client.fetch(url: url, for: page, maxBytes: maxBytes, unlessSameAs: version)
    }

    /// Weak-referencing `URLSessionDataDelegate` trampoline that breaks the strong
    /// `URLSession -> delegate -> URLSession` retain cycle on custom-configured fetchers.
    private final class DelegateTrampoline: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        weak var owner: StreamingClient?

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

    /// Streaming `URLSession` controller that enforces `maxBytes` incrementally per received chunk
    /// without per-byte async overhead or unbounded memory growth.
    private final class StreamingClient: @unchecked Sendable {
        private struct ActiveTransfer {
            let page: URL?
            let maxBytes: Int
            let version: FyreFileVersion?
            var statusCode: Int?
            var data: Data = Data()
            var failure: (any Error)?
            var continuation: CheckedContinuation<FyreImageFetchResponse, any Error>?
        }

        private let lock = Mutex<[URLSessionTask: ActiveTransfer]>([:])
        private let ownsSession: Bool
        let sessions: FyreSiteSessions
        private let names: FyreNameLookup

        init(configuration: URLSessionConfiguration, ownsSession: Bool, names: FyreNameLookup) {
            self.ownsSession = ownsSession
            self.names = names
            let trampoline = DelegateTrampoline()
            self.sessions = FyreSiteSessions(configuration: configuration, delegate: trampoline)
            trampoline.owner = self
        }

        deinit {
            if ownsSession {
                invalidate()
            }
        }

        func invalidate() {
            guard ownsSession else { return }
            sessions.invalidateAndCancel()
            handleSessionInvalidated()
        }

        func fetch(
            url: URL, for page: URL?, maxBytes: Int, unlessSameAs version: FyreFileVersion?
        ) async throws -> (response: FyreImageFetchResponse, task: URLSessionTask) {
            guard await FyreNode.canLoad(from: url, on: page, names: names) else { throw FyreImageLoadError.refusedAddress }
            try Task.checkCancellation()

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.cachePolicy = .useProtocolCachePolicy
            request = sessions.request(request, for: page, unlessSameAs: version)
            let task = sessions[page].dataTask(with: request)

            let response: FyreImageFetchResponse = try await withTaskCancellationHandler {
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
                let pending: CheckedContinuation<FyreImageFetchResponse, any Error>? = lock.withLock { transfers in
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
            return (response, task)
        }

        func handleRedirection(
            task: URLSessionTask,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            let transfer = lock.withLock { $0[task] }
            // Without a page, the app itself has asked for the first address.
            let page = transfer?.page ?? task.originalRequest?.url
            Task { [self] in
                let next = await request.checkedRedirect(on: page, context: .image, names: names)
                if next == nil {
                    lock.withLock { $0[task]?.failure = FyreImageLoadError.refusedAddress }
                    // Otherwise the redirect itself counts as the answer.
                    task.cancel()
                }
                completionHandler(next.map { sessions.request($0, for: transfer?.page, unlessSameAs: transfer?.version) })
            }
        }

        func handleResponse(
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
                        entry.failure = FyreImageLoadError.invalidHTTPStatus(http.statusCode)
                        transfers[dataTask] = entry
                        disposition = .cancel
                        return
                    }
                }
                if response.expectedContentLength > 0,
                   response.expectedContentLength > Int64(entry.maxBytes) {
                    entry.failure = FyreImageLoadError.responseTooLarge(limitBytes: entry.maxBytes)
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

        func handleData(dataTask: URLSessionDataTask, data: Data) {
            let exceeded: Bool = lock.withLock { transfers in
                guard var entry = transfers[dataTask] else {
                    return true
                }
                let projected = entry.data.count.addingReportingOverflow(data.count)
                if projected.overflow || projected.partialValue > entry.maxBytes {
                    entry.failure = FyreImageLoadError.responseTooLarge(limitBytes: entry.maxBytes)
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

        func handleCompletion(task: URLSessionTask, error: (any Error)?) {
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
                    continuation.resume(throwing: FyreImageLoadError.transportFailed(error.localizedDescription))
                }
                return
            }
            guard !transfer.data.isEmpty || transfer.statusCode == 304 else {
                continuation.resume(throwing: FyreImageLoadError.emptyResponse)
                return
            }
            continuation.resume(returning: FyreImageFetchResponse(data: transfer.data, statusCode: transfer.statusCode))
        }

        func handleSessionInvalidated() {
            let pending: [CheckedContinuation<FyreImageFetchResponse, any Error>] = lock.withLock { transfers in
                let continuations = transfers.values.compactMap(\.continuation)
                transfers.removeAll()
                return continuations
            }
            for continuation in pending {
                continuation.resume(throwing: CancellationError())
            }
        }
    }
}

extension FyreImageResourceFetcher {
    /// Loads a file, and says which one it is. If that is still `version`, there can be no data.
    ///
    /// Only the client's own fetcher asks the server that. Any other one has a cache for this.
    func fetchFile(
        from url: URL, for page: URL?, maxBytes: Int, unlessSameAs version: FyreFileVersion?
    ) async throws -> (data: Data, version: FyreFileVersion) {
        guard let fetcher = self as? FyreDefaultImageFetcher else {
            let data = try await fetchImageData(from: url, for: page, maxBytes: maxBytes).data
            return (data, FyreFileVersion(of: data))
        }
        let (response, task) = try await fetcher.fetch(from: url, for: page, maxBytes: maxBytes, unlessSameAs: version)
        if response.statusCode == 304, let version { return (response.data, version) }
        return (response.data, FyreFileVersion(of: response.data, from: task))
    }
}

/// Bounded, off-main-actor image loader with request coalescing, `ImageIO` decoding,
/// pixel-dimension capping, and deterministic LRU + memory-budget eviction.
///
/// Synchronous cache reads (`cachedImage(from:for:)`) allow `<AsyncImage>` views to render cached
/// bitmaps on the very first frame without flicker, while misses coalesce concurrent callers
/// onto a single off-main-actor fetch + `CGImageSource` decode.
///
/// The server says how long an image is good for, and only the fetcher knows what it has said. So each page asks for its
/// images again, and shows those that the loader still has in the meantime.
///
/// Pages of different origins share neither images nor downloads, only the limits for the memory.
public final class FyreImageLoader: Sendable {
    private struct CacheEntry: Sendable {
        let image: FyreDecodedImage
        /// Which file it is from.
        let version: FyreFileVersion
        /// When the server was asked last, and has answered or not.
        var time = ContinuousClock.now
        let byteCost: Int
        var lastAccessTick: UInt64
    }

    /// An image that the loader has no more room for. As long as a view shows it, other pages can have it, too.
    private struct EvictedImage: Sendable {
        weak var image: CGImage?
        let version: FyreFileVersion
        var time: ContinuousClock.Instant
    }

    private struct InFlightEntry: Sendable {
        let id: UUID
        let task: Task<FyreDecodedImage, any Error>
        var activeWaiters: Int
    }

    private struct State: Sendable {
        var entries: [FyreDownload: CacheEntry] = [:]
        var evicted: [FyreDownload: EvictedImage] = [:]
        /// With more, the loader looks which of them nobody has any more.
        var maxEvicted = 100
        var totalBytes: Int = 0
        var accessTick: UInt64 = 0
        var inFlight: [FyreDownload: InFlightEntry] = [:]

        mutating func nextTick() -> UInt64 {
            accessTick &+= 1
            return accessTick
        }

        /// With `start`, an image that is older does not count, unless it is in the address itself.
        mutating func image(from download: FyreDownload, since start: ContinuousClock.Instant? = nil) -> FyreDecodedImage? {
            guard let known = known(download) else { return nil }
            if let start, known.time < start, !download.url.isDataURL { return nil }
            let tick = nextTick()
            entries[download]?.lastAccessTick = tick
            return known.image
        }

        /// The image that somebody still has, which file it is from, and when the server was asked last.
        func known(
            _ download: FyreDownload
        ) -> (image: FyreDecodedImage, version: FyreFileVersion, time: ContinuousClock.Instant)? {
            if let entry = entries[download] { return (entry.image, entry.version, entry.time) }
            guard let old = evicted[download], let image = old.image else { return nil }
            return (FyreDecodedImage(cgImage: image), old.version, old.time)
        }

        mutating func remove(_ download: FyreDownload) -> CacheEntry? {
            evicted[download] = nil
            guard let entry = entries.removeValue(forKey: download) else { return nil }
            totalBytes = max(0, totalBytes - entry.byteCost)
            return entry
        }

        /// Only remembers the image for as long as somebody else has it.
        mutating func evict(
            _ image: FyreDecodedImage, from download: FyreDownload, version: FyreFileVersion, time: ContinuousClock.Instant = .now
        ) {
            // Such an address is as large as its image, and there is no server to ask.
            guard !download.url.isDataURL else { return }
            evicted[download] = EvictedImage(image: image.cgImage, version: version, time: time)
            // Not each time, because a page can have thousands of images.
            guard evicted.count > maxEvicted else { return }
            evicted = evicted.filter { $0.value.image != nil }
            maxEvicted = max(100, 2 * evicted.count)
        }
    }

    public let configuration: FyreImageLoaderConfiguration

    private let fetcher: any FyreImageResourceFetcher
    private let state: Mutex<State>

    public init(
        fetcher: any FyreImageResourceFetcher = FyreDefaultImageFetcher(),
        configuration: FyreImageLoaderConfiguration = .default
    ) {
        self.fetcher = fetcher
        self.configuration = configuration
        self.state = Mutex(State())
    }

    /// Returns an image synchronously if a page of the same origin as `page` has loaded it, updating LRU recency.
    ///
    /// Without a page, it is one that the app itself has loaded.
    public func cachedImage(from url: URL, for page: URL?) -> FyreDecodedImage? {
        state.withLock { $0.image(from: FyreDownload(url, for: page)) }
    }

    /// The same for a page that has begun at `start`. An image that nobody may keep has to have come since then.
    func cachedImage(from url: URL, for page: URL?, since start: ContinuousClock.Instant?) -> FyreDecodedImage? {
        let download = FyreDownload(url, for: page)
        return state.withLock { state in
            let mayBeOlder = state.known(download)?.version.mayBeKept == true
            return state.image(from: download, since: mayBeOlder ? nil : start)
        }
    }

    /// Number of decoded images currently retained in the in-memory LRU cache.
    public var cachedEntryCount: Int {
        state.withLock { $0.entries.count }
    }

    /// Total bytes of decoded bitmaps and `data:` addresses currently retained in the in-memory LRU cache.
    public var cachedByteCount: Int {
        state.withLock { $0.totalBytes }
    }

    /// Number of images currently being fetched or decoded.
    public var inFlightRequestCount: Int {
        state.withLock { $0.inFlight.count }
    }

    /// Number of callers sharing the in-flight request of a page for `url`.
    func waiterCount(from url: URL, for page: URL?) -> Int {
        state.withLock { $0.inFlight[FyreDownload(url, for: page)]?.activeWaiters ?? 0 }
    }

    /// Removes all cached images immediately (called on system memory pressure and engine shutdown).
    public func clearCache() {
        (fetcher as? FyreDefaultImageFetcher)?.clearCache()
        let evicted: [FyreDownload: CacheEntry] = state.withLock { state in
            let old = state.entries
            state.entries.removeAll(keepingCapacity: false)
            state.totalBytes = 0
            for (download, entry) in old {
                state.evict(entry.image, from: download, version: entry.version, time: entry.time)
            }
            return old
        }
        withExtendedLifetime(evicted) {}
    }

    /// Cancels all in-flight fetches and evicts all cached entries.
    public func cancelAllAndClear() {
        let (evicted, tasks): ([FyreDownload: CacheEntry], [Task<FyreDecodedImage, any Error>]) = state.withLock { state in
            let old = state.entries
            state.entries.removeAll(keepingCapacity: false)
            state.evicted.removeAll()
            state.totalBytes = 0
            let pending = state.inFlight.values.map(\.task)
            state.inFlight.removeAll(keepingCapacity: false)
            return (old, pending)
        }
        for task in tasks {
            task.cancel()
        }
        withExtendedLifetime(evicted) {}
    }

    /// Loads, decodes, and caches the image at `url`. An image in a `data:` address needs no fetch.
    ///
    /// Concurrent callers for the same `url` and pages of the same origin share a single underlying
    /// fetch + decode task. Cancelling one caller unblocks only that caller; the underlying fetch is
    /// cancelled only when all of its waiters have cancelled.
    ///
    /// `page` is the address of the page that shows the image. An app that loads one ahead needs it, too. Without it, the
    /// image is only there for the app itself, and no name of a server may lead into the network of the user.
    public func loadImage(from url: URL, for page: URL? = nil) async throws -> FyreDecodedImage {
        try await loadImage(from: url, for: page, since: nil)
    }

    /// The same for a page that has begun at `start`. It asks again for an image that the loader has from before.
    func loadImage(from url: URL, for page: URL?, since start: ContinuousClock.Instant?) async throws -> FyreDecodedImage {
        let download = FyreDownload(url, for: page)
        if let cached = state.withLock({ $0.image(from: download, since: start) }) {
            return cached
        }
        try Task.checkCancellation()

        let signpost = FyreSignposts.beginInterval("ImageLoad")
        defer { FyreSignposts.endInterval("ImageLoad", signpost) }

        let (entryID, sharedTask) = acquireOrCreateInFlight(for: download, on: page, since: start)
        let released = Mutex<Bool>(false)

        let releaseWaiter: @Sendable () -> Void = { [weak self] in
            let shouldRelease = released.withLock { alreadyReleased -> Bool in
                if alreadyReleased { return false }
                alreadyReleased = true
                return true
            }
            guard shouldRelease else { return }
            self?.releaseInFlightWaiter(for: download, entryID: entryID)
        }

        return try await withTaskCancellationHandler {
            defer { releaseWaiter() }
            return try await sharedTask.valueUnlessCancelled
        } onCancel: {
            releaseWaiter()
        }
    }

    /// Hard pre-decode header dimension ceiling (4096×4096 pixels) preventing decompression bombs
    /// from allocating gigabytes of bitmap memory inside ImageIO before thumbnailing.
    public static let maxPreDecodeSourceDimension: Int = 4096

    /// Decodes raw image bytes off the main actor using `ImageIO`, enforcing the pre-decode
    /// `<= 4096×4096` source dimension ceiling, rejecting SVG payloads, honoring EXIF orientation,
    /// and downsampling when either dimension exceeds `maxPixelDimension`.
    public static func decodeImage(
        from data: Data,
        maxPixelDimension: Int = FyreImageLoaderConfiguration.default.maxPixelDimension
    ) throws -> FyreDecodedImage {
        guard !data.isEmpty else {
            throw FyreImageLoadError.emptyResponse
        }
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            throw FyreImageLoadError.decodeFailed
        }
        if let uti = CGImageSourceGetType(source) as String?,
           uti.lowercased().contains("svg")
        {
            throw FyreImageLoadError.decodeFailed
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let pixelWidth = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let pixelHeight = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let orientation = (props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let maxSide = max(pixelWidth, pixelHeight)
        let preDecodeCeiling = max(Self.maxPreDecodeSourceDimension, maxPixelDimension)
        guard pixelWidth >= 0,
              pixelHeight >= 0,
              pixelWidth <= preDecodeCeiling,
              pixelHeight <= preDecodeCeiling
        else {
            throw FyreImageLoadError.decodeFailed
        }
        let safeMaxDim = max(1, min(maxPixelDimension, Self.maxPreDecodeSourceDimension))

        let cgImage: CGImage?
        if maxSide > safeMaxDim {
            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: safeMaxDim,
                kCGImageSourceShouldCacheImmediately: true
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
        } else if orientation != 1, maxSide > 0 {
            let orientedOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxSide,
                kCGImageSourceShouldCacheImmediately: true
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, orientedOptions as CFDictionary)
        } else {
            let decodeOptions: [CFString: Any] = [
                kCGImageSourceShouldCacheImmediately: true
            ]
            cgImage = CGImageSourceCreateImageAtIndex(source, 0, decodeOptions as CFDictionary)
        }

        guard let decoded = cgImage else {
            throw FyreImageLoadError.decodeFailed
        }
        return FyreDecodedImage(cgImage: decoded)
    }

    /// Returns the bytes of the image in an address like `data:image/png;base64,iVBOR...`.
    private static func embeddedData(in url: URL) throws -> Data {
        let address = url.absoluteString
        guard FyreNode.sanitizedURL(from: address, context: .image) != nil,
              let comma = address.firstIndex(of: ",")
        else {
            throw FyreImageLoadError.unsupportedScheme("data")
        }
        // Every image format has control bytes, which an address can only hold as base64.
        guard address[..<comma].lowercased().hasSuffix(";base64"),
              let base64 = address[address.index(after: comma)...].removingPercentEncoding,
              let data = Data(base64Encoded: base64)
        else {
            throw FyreImageLoadError.decodeFailed
        }
        return data
    }

    // MARK: - Internal Coalescing & LRU Storage

    private func acquireOrCreateInFlight(
        for download: FyreDownload, on page: URL?, since start: ContinuousClock.Instant?
    ) -> (UUID, Task<FyreDecodedImage, any Error>) {
        state.withLock { state in
            // It can have come since the caller has looked.
            if let image = state.image(from: download, since: start) {
                return (UUID(), Task { image })
            }
            if var existing = state.inFlight[download] {
                existing.activeWaiters += 1
                state.inFlight[download] = existing
                return (existing.id, existing.task)
            }

            let entryID = UUID()
            let fetcher = self.fetcher
            let config = self.configuration
            let url = download.url
            // The task keeps the old image, so that it is still there if the server has no other one.
            let old = state.known(download)

            let task = Task.detached(priority: .userInitiated) { [weak self] () throws -> FyreDecodedImage in
                do {
                    let data: Data
                    let version: FyreFileVersion
                    if url.isDataURL {
                        data = try Self.embeddedData(in: url)
                        version = FyreFileVersion(of: data)
                    } else {
                        (data, version) = try await fetcher.fetchFile(
                            from: url, for: page, maxBytes: config.maxDownloadBytes, unlessSameAs: old?.version
                        )
                    }
                    try Task.checkCancellation()
                    if data.count > config.maxDownloadBytes {
                        throw FyreImageLoadError.responseTooLarge(limitBytes: config.maxDownloadBytes)
                    }
                    let image = if let old, old.version.digest == version.digest {
                        old.image
                    } else {
                        try Self.decodeImage(from: data, maxPixelDimension: config.maxPixelDimension)
                    }
                    self?.completeInFlight(download, entryID: entryID, image: image, version: version)
                    return image
                } catch {
                    self?.failInFlight(download, entryID: entryID, error: error)
                    throw error
                }
            }

            state.inFlight[download] = InFlightEntry(id: entryID, task: task, activeWaiters: 1)
            return (entryID, task)
        }
    }

    private func releaseInFlightWaiter(for download: FyreDownload, entryID: UUID) {
        let taskToCancel: Task<FyreDecodedImage, any Error>? = state.withLock { state in
            guard var entry = state.inFlight[download], entry.id == entryID else {
                return nil
            }
            entry.activeWaiters -= 1
            if entry.activeWaiters <= 0 {
                state.inFlight.removeValue(forKey: download)
                return entry.task
            }
            state.inFlight[download] = entry
            return nil
        }
        taskToCancel?.cancel()
    }

    private func completeInFlight(
        _ download: FyreDownload, entryID: UUID, image: FyreDecodedImage, version: FyreFileVersion
    ) {
        let evicted: [CacheEntry] = state.withLock { state in
            if state.inFlight[download]?.id == entryID {
                state.inFlight.removeValue(forKey: download)
            }
            return insertIntoCacheLocked(download, image: image, version: version, state: &state)
        }
        withExtendedLifetime(evicted) {}
    }

    private func failInFlight(_ download: FyreDownload, entryID: UUID, error: any Error) {
        let removed: CacheEntry? = state.withLock { state in
            if state.inFlight[download]?.id == entryID {
                state.inFlight.removeValue(forKey: download)
            }
            if Task.isCancelled { return nil }
            // Without an answer, the old image stays, unless nobody may keep it.
            if error.isAnswer || state.known(download)?.version.mayBeKept == false { return state.remove(download) }
            state.entries[download]?.time = .now
            state.evicted[download]?.time = .now
            return nil
        }
        withExtendedLifetime(removed) {}
        if !(error is CancellationError) {
            FyreLoggers.network.debug(
                "Image load failed for \(download.url.schemeAndHost, privacy: .public): \(error.localizedDescription, privacy: .private)"
            )
        }
    }

    private func insertIntoCacheLocked(
        _ download: FyreDownload,
        image: FyreDecodedImage,
        version: FyreFileVersion,
        state: inout State
    ) -> [CacheEntry] {
        var evicted = state.remove(download).map { [$0] } ?? []

        // The address of an embedded image is as large as its file, and stays in memory too.
        let addressCost = download.url.isDataURL ? download.url.absoluteString.utf8.count : 0
        guard configuration.maxEntries > 0,
              configuration.maxMemoryBytes > 0,
              image.byteCost <= configuration.maxMemoryBytes - addressCost else {
            state.evict(image, from: download, version: version)
            return evicted
        }
        let byteCost = image.byteCost + addressCost

        let tick = state.nextTick()
        state.entries[download] = CacheEntry(image: image, version: version, byteCost: byteCost, lastAccessTick: tick)
        state.totalBytes += byteCost

        while state.entries.count > configuration.maxEntries
            || state.totalBytes > configuration.maxMemoryBytes
        {
            guard let oldestKey = state.entries.min(by: { $0.value.lastAccessTick < $1.value.lastAccessTick })?.key,
                  let removed = state.remove(oldestKey) else {
                break
            }
            state.evict(removed.image, from: oldestKey, version: removed.version, time: removed.time)
            evicted.append(removed)
        }

        return evicted
    }
}
