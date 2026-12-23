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
        // It would not know which page has asked for a file.
        config.urlCache = nil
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

    public func fetchImageData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreImageFetchResponse {
        guard url.isWebsite else {
            throw FyreImageLoadError.unsupportedScheme(url.scheme?.lowercased() ?? "")
        }
        guard maxBytes > 0 else {
            throw FyreImageLoadError.responseTooLarge(limitBytes: 0)
        }
        return try await client.fetch(url: url, for: page, maxBytes: maxBytes)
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
            var statusCode: Int?
            var mimeType: String?
            var data: Data = Data()
            var failure: (any Error)?
            var continuation: CheckedContinuation<FyreImageFetchResponse, any Error>?
        }

        private let lock = Mutex<[Int: ActiveTransfer]>([:])
        private let ownsSession: Bool
        private let session: URLSession
        private let names: FyreNameLookup

        init(configuration: URLSessionConfiguration, ownsSession: Bool, names: FyreNameLookup) {
            self.ownsSession = ownsSession
            self.names = names
            let trampoline = DelegateTrampoline()
            // Without a queue the session makes a serial one. Only that keeps the pieces of a download in order.
            self.session = URLSession(configuration: configuration, delegate: trampoline, delegateQueue: nil)
            trampoline.owner = self
        }

        deinit {
            if ownsSession {
                invalidate()
            }
        }

        func invalidate() {
            guard ownsSession else { return }
            session.invalidateAndCancel()
            handleSessionInvalidated()
        }

        func fetch(url: URL, for page: URL?, maxBytes: Int) async throws -> FyreImageFetchResponse {
            guard await FyreNode.canLoad(from: url, on: page, names: names) else { throw FyreImageLoadError.refusedAddress }
            try Task.checkCancellation()

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.cachePolicy = .useProtocolCachePolicy
            let task = session.dataTask(with: request)
            let taskID = task.taskIdentifier

            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let shouldCancelNow: Bool = lock.withLock { transfers in
                        if Task.isCancelled {
                            return true
                        }
                        transfers[taskID] = ActiveTransfer(
                            page: page,
                            maxBytes: maxBytes,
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
                    guard var entry = transfers.removeValue(forKey: taskID) else {
                        return nil
                    }
                    let cont = entry.continuation
                    entry.continuation = nil
                    return cont
                }
                task.cancel()
                pending?.resume(throwing: CancellationError())
            }
        }

        func handleRedirection(
            task: URLSessionTask,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            // Without a page, the app itself has asked for the first address.
            let page = lock.withLock { $0[task.taskIdentifier]?.page } ?? task.originalRequest?.url
            Task { [self] in
                let next = await request.checkedRedirect(on: page, context: .image, names: names)
                if next == nil {
                    lock.withLock { $0[task.taskIdentifier]?.failure = FyreImageLoadError.refusedAddress }
                    // Otherwise the redirect itself counts as the answer.
                    task.cancel()
                }
                completionHandler(next)
            }
        }

        func handleResponse(
            dataTask: URLSessionDataTask,
            response: URLResponse,
            completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
        ) {
            let taskID = dataTask.taskIdentifier
            var disposition: URLSession.ResponseDisposition = .allow

            lock.withLock { transfers in
                guard var entry = transfers[taskID] else {
                    disposition = .cancel
                    return
                }
                if let http = response as? HTTPURLResponse {
                    entry.statusCode = http.statusCode
                    if !(200..<300).contains(http.statusCode) {
                        entry.failure = FyreImageLoadError.invalidHTTPStatus(http.statusCode)
                        transfers[taskID] = entry
                        disposition = .cancel
                        return
                    }
                }
                if response.expectedContentLength > 0,
                   response.expectedContentLength > Int64(entry.maxBytes) {
                    entry.failure = FyreImageLoadError.responseTooLarge(limitBytes: entry.maxBytes)
                    transfers[taskID] = entry
                    disposition = .cancel
                    return
                }
                entry.mimeType = response.mimeType
                if response.expectedContentLength > 0,
                   response.expectedContentLength <= Int64(min(entry.maxBytes, 4 * 1024 * 1024)) {
                    entry.data.reserveCapacity(Int(response.expectedContentLength))
                }
                transfers[taskID] = entry
            }

            completionHandler(disposition)
        }

        func handleData(dataTask: URLSessionDataTask, data: Data) {
            let taskID = dataTask.taskIdentifier
            let exceeded: Bool = lock.withLock { transfers in
                guard var entry = transfers[taskID] else {
                    return true
                }
                let projected = entry.data.count.addingReportingOverflow(data.count)
                if projected.overflow || projected.partialValue > entry.maxBytes {
                    entry.failure = FyreImageLoadError.responseTooLarge(limitBytes: entry.maxBytes)
                    entry.data.removeAll(keepingCapacity: false)
                    transfers[taskID] = entry
                    return true
                }
                entry.data.append(data)
                transfers[taskID] = entry
                return false
            }
            if exceeded {
                dataTask.cancel()
            }
        }

        func handleCompletion(task: URLSessionTask, error: (any Error)?) {
            let taskID = task.taskIdentifier
            let finished: ActiveTransfer? = lock.withLock { transfers in
                transfers.removeValue(forKey: taskID)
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
            guard !transfer.data.isEmpty else {
                continuation.resume(throwing: FyreImageLoadError.emptyResponse)
                return
            }
            continuation.resume(
                returning: FyreImageFetchResponse(
                    data: transfer.data,
                    mimeType: transfer.mimeType,
                    statusCode: transfer.statusCode
                )
            )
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

/// Bounded, off-main-actor image loader with request coalescing, `ImageIO` decoding,
/// pixel-dimension capping, and deterministic LRU + memory-budget eviction.
///
/// Synchronous cache reads (`cachedImage(from:for:)`) allow `<AsyncImage>` views to render cached
/// bitmaps on the very first frame without flicker, while misses coalesce concurrent callers
/// onto a single off-main-actor fetch + `CGImageSource` decode.
///
/// Pages of different origins share neither images nor downloads, only the limits for the memory.
public final class FyreImageLoader: Sendable {
    private struct CacheEntry: Sendable {
        let image: FyreDecodedImage
        let byteCost: Int
        var lastAccessTick: UInt64
    }

    private struct InFlightEntry: Sendable {
        let id: UUID
        let task: Task<FyreDecodedImage, any Error>
        var activeWaiters: Int
    }

    private struct State: Sendable {
        var entries: [FyreDownload: CacheEntry] = [:]
        var totalBytes: Int = 0
        var accessTick: UInt64 = 0
        var inFlight: [FyreDownload: InFlightEntry] = [:]

        mutating func nextTick() -> UInt64 {
            accessTick &+= 1
            return accessTick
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
        let download = FyreDownload(url, for: page)
        return state.withLock { state in
            guard var entry = state.entries[download] else {
                return nil
            }
            entry.lastAccessTick = state.nextTick()
            state.entries[download] = entry
            return entry.image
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
        let evicted: [FyreDownload: CacheEntry] = state.withLock { state in
            let old = state.entries
            state.entries.removeAll(keepingCapacity: false)
            state.totalBytes = 0
            return old
        }
        withExtendedLifetime(evicted) {}
    }

    /// Cancels all in-flight fetches and evicts all cached entries.
    public func cancelAllAndClear() {
        let (evicted, tasks): ([FyreDownload: CacheEntry], [Task<FyreDecodedImage, any Error>]) = state.withLock { state in
            let old = state.entries
            state.entries.removeAll(keepingCapacity: false)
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
        if let cached = cachedImage(from: url, for: page) {
            return cached
        }
        try Task.checkCancellation()
        let download = FyreDownload(url, for: page)

        let signpost = FyreSignposts.beginInterval("ImageLoad")
        defer { FyreSignposts.endInterval("ImageLoad", signpost) }

        let (entryID, sharedTask) = acquireOrCreateInFlight(for: download, on: page)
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
        for download: FyreDownload, on page: URL?
    ) -> (UUID, Task<FyreDecodedImage, any Error>) {
        state.withLock { state in
            if var existing = state.inFlight[download] {
                existing.activeWaiters += 1
                state.inFlight[download] = existing
                return (existing.id, existing.task)
            }

            let entryID = UUID()
            let fetcher = self.fetcher
            let config = self.configuration
            let url = download.url

            let task = Task.detached(priority: .userInitiated) { [weak self] () throws -> FyreDecodedImage in
                do {
                    let data = url.isDataURL
                        ? try Self.embeddedData(in: url)
                        : try await fetcher.fetchImageData(from: url, for: page, maxBytes: config.maxDownloadBytes).data
                    try Task.checkCancellation()
                    if data.count > config.maxDownloadBytes {
                        throw FyreImageLoadError.responseTooLarge(limitBytes: config.maxDownloadBytes)
                    }
                    let decoded = try Self.decodeImage(
                        from: data,
                        maxPixelDimension: config.maxPixelDimension
                    )
                    self?.completeInFlight(download, entryID: entryID, decoded: decoded)
                    return decoded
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

    private func completeInFlight(_ download: FyreDownload, entryID: UUID, decoded: FyreDecodedImage) {
        let evicted: [CacheEntry] = state.withLock { state in
            if state.inFlight[download]?.id == entryID {
                state.inFlight.removeValue(forKey: download)
            }
            return insertIntoCacheLocked(download, image: decoded, state: &state)
        }
        withExtendedLifetime(evicted) {}
    }

    private func failInFlight(_ download: FyreDownload, entryID: UUID, error: any Error) {
        state.withLock { state in
            if state.inFlight[download]?.id == entryID {
                state.inFlight.removeValue(forKey: download)
            }
        }
        if !(error is CancellationError) {
            FyreLoggers.network.debug(
                "Image load failed for \(download.url.schemeAndHost, privacy: .public): \(error.localizedDescription, privacy: .private)"
            )
        }
    }

    private func insertIntoCacheLocked(
        _ download: FyreDownload,
        image: FyreDecodedImage,
        state: inout State
    ) -> [CacheEntry] {
        // The address of an embedded image is as large as its file, and stays in memory too.
        let addressCost = download.url.isDataURL ? download.url.absoluteString.utf8.count : 0
        guard configuration.maxEntries > 0,
              configuration.maxMemoryBytes > 0,
              image.byteCost <= configuration.maxMemoryBytes - addressCost else {
            return []
        }
        let byteCost = image.byteCost + addressCost

        var evicted: [CacheEntry] = []

        if let existing = state.entries.removeValue(forKey: download) {
            state.totalBytes = max(0, state.totalBytes - existing.byteCost)
            evicted.append(existing)
        }

        let tick = state.nextTick()
        state.entries[download] = CacheEntry(image: image, byteCost: byteCost, lastAccessTick: tick)
        state.totalBytes += byteCost

        while state.entries.count > configuration.maxEntries
            || state.totalBytes > configuration.maxMemoryBytes
        {
            guard let oldestKey = state.entries.min(by: { $0.value.lastAccessTick < $1.value.lastAccessTick })?.key,
                  let removed = state.entries.removeValue(forKey: oldestKey) else {
                break
            }
            state.totalBytes = max(0, state.totalBytes - removed.byteCost)
            evicted.append(removed)
        }

        return evicted
    }
}
