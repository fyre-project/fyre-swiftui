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

/// Cache and decoding safety limits for ``FyreImageLoader``.
struct FyreImageLoaderConfiguration: Sendable, Equatable {
    var maxEntries: Int
    var maxMemoryBytes: Int
    var maxDownloadBytes: Int
    /// An image with more pixels is decoded smaller.
    var maxPixels: Int

    static var `default`: FyreImageLoaderConfiguration {
        #if os(watchOS)
        return FyreImageLoaderConfiguration(
            maxEntries: 16,
            maxMemoryBytes: 16 * 1024 * 1024,
            maxDownloadBytes: 8 * 1024 * 1024,
            maxPixels: 1024 * 1024
        )
        #else
        return FyreImageLoaderConfiguration(
            maxEntries: 64,
            maxMemoryBytes: 64 * 1024 * 1024,
            maxDownloadBytes: 20 * 1024 * 1024,
            maxPixels: 4096 * 4096
        )
        #endif
    }

    init(
        maxEntries: Int,
        maxMemoryBytes: Int,
        maxDownloadBytes: Int,
        maxPixels: Int
    ) {
        self.maxEntries = max(0, maxEntries)
        self.maxMemoryBytes = max(0, maxMemoryBytes)
        self.maxDownloadBytes = max(1, maxDownloadBytes)
        self.maxPixels = max(1, maxPixels)
    }
}

/// Keeps the images of pages in memory, within limits. ``FyreImageFile`` decodes them.
///
/// Only the engine knows how long an image is good for, and what a page may load. So each page asks the engine once for each of its images,
/// and shows those that the loader still has in the meantime, from the first frame on.
///
/// Pages of different origins share no images, only the limits for the memory.
final class FyreImageLoader: Sendable {
    private struct CacheEntry: Sendable {
        let image: FyreDecodedImage
        /// Which file it is from.
        let version: FyreFileVersion
        /// When the server was asked last, and has answered or not.
        var time: ContinuousClock.Instant
        let byteCost: Int
        var lastAccessTick: UInt64
    }

    /// An image that the loader has no more room for. As long as a view shows it, other pages can have it, too.
    private struct EvictedImage: Sendable {
        weak var file: FyreImageFile?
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
        var inFlight: [FyreFileWait: InFlightEntry] = [:]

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
            if let entry = entries[download] { return (entry.image.file.largest ?? entry.image, entry.version, entry.time) }
            guard let old = evicted[download], let image = old.file?.largest else { return nil }
            return (image, old.version, old.time)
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
            evicted[download] = EvictedImage(file: image.file, version: version, time: time)
            // Not each time, because a page can have thousands of images.
            guard evicted.count > maxEvicted else { return }
            evicted = evicted.filter { $0.value.file != nil }
            maxEvicted = max(100, 2 * evicted.count)
        }
    }

    let configuration: FyreImageLoaderConfiguration

    private let state: Mutex<State>

    init(configuration: FyreImageLoaderConfiguration = .default) {
        self.configuration = configuration
        self.state = Mutex(State())
    }

    /// The image from an address, if a page of the same origin has loaded it. For a page that has begun at `start`, one that nobody may keep
    /// has to have come since then.
    func cachedImage(from url: URL, for page: URL?, since start: ContinuousClock.Instant? = nil) -> FyreDecodedImage? {
        let download = FyreDownload(url, for: page)
        return state.withLock { state in
            let mayBeOlder = state.known(download)?.version.mayBeKept == true
            return state.image(from: download, since: mayBeOlder ? nil : start)
        }
    }

    /// Number of decoded images currently retained in the in-memory LRU cache.
    var cachedEntryCount: Int {
        state.withLock { $0.entries.count }
    }

    /// Total bytes of decoded bitmaps and `data:` addresses currently retained in the in-memory LRU cache.
    var cachedByteCount: Int {
        state.withLock { $0.totalBytes }
    }

    /// Number of images currently being fetched or decoded.
    var inFlightRequestCount: Int {
        state.withLock { $0.inFlight.count }
    }

    /// How many elements of a page wait for the image from this address.
    func waiterCount(from url: URL, for user: FyreFileUser) -> Int {
        state.withLock { $0.inFlight[FyreFileWait(url, for: user)]?.activeWaiters ?? 0 }
    }

    /// Removes all cached images immediately (called on system memory pressure and engine shutdown).
    func clearCache() {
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
    func cancelAllAndClear() {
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

    /// Loads an image for an element, unless its page has it already. It has enough pixels for a view that has `pixels` on the screen, or
    /// without them all that are in its file.
    ///
    /// Without a `user`, it is for a screen of the app, which only shows images that are in the address itself.
    func loadImage(from url: URL, for user: FyreFileUser?, pixels: CGSize? = nil) async throws -> FyreDecodedImage {
        let image = try await loadAnySize(from: url, for: user, pixels: pixels)
        let halvings = image.file.halvings(for: pixels)
        return halvings < image.halvings ? try await resize(image, halved: halvings) : image
    }

    /// The same image with more pixels, or with fewer. The server has nothing to do with it.
    func resize(_ image: FyreDecodedImage, halved halvings: Int) async throws -> FyreDecodedImage {
        let resized = try await image.file.image(halved: halvings)
        let evicted = state.withLock { state -> [CacheEntry] in
            // The next page shows the one with the most pixels first.
            guard let download = image.file.download, let known = state.known(download), known.image.file === image.file,
                  halvings < state.entries[download]?.image.halvings ?? .max else { return [] }
            return insertIntoCacheLocked(download, image: resized, version: known.version, time: known.time, state: &state)
        }
        withExtendedLifetime(evicted) {}
        return resized
    }

    /// The image as somebody has it already. If nobody has, it gets as many pixels as the first one needs who asks for it.
    private func loadAnySize(
        from url: URL, for user: FyreFileUser?, pixels: CGSize?
    ) async throws -> FyreDecodedImage {
        let wait = FyreFileWait(url, for: user)
        if let cached = state.withLock({ $0.image(from: wait.download, since: user?.pageStart) }) {
            return cached
        }
        try Task.checkCancellation()

        let signpost = FyreSignposts.beginInterval("ImageLoad")
        defer { FyreSignposts.endInterval("ImageLoad", signpost) }

        let (entryID, sharedTask) = acquireOrCreateInFlight(for: wait, user: user, pixels: pixels)
        let released = Mutex<Bool>(false)

        let releaseWaiter: @Sendable () -> Void = { [weak self] in
            let shouldRelease = released.withLock { alreadyReleased -> Bool in
                if alreadyReleased { return false }
                alreadyReleased = true
                return true
            }
            guard shouldRelease else { return }
            self?.releaseInFlightWaiter(for: wait, entryID: entryID)
        }

        return try await withTaskCancellationHandler {
            defer { releaseWaiter() }
            return try await sharedTask.valueUnlessCancelled
        } onCancel: {
            releaseWaiter()
        }
    }

    /// The image in an address like `data:image/png;base64,iVBOR...`. Screens of the app are there without the engine, too.
    private static func embeddedFile(in url: URL) throws -> (data: Data, version: FyreFileVersion) {
        let address = url.absoluteString
        // Every image format has control bytes, which an address can only hold as base64.
        guard FyreNode.sanitizedURL(from: address, context: .embeddedImage) != nil, let comma = address.firstIndex(of: ","),
              address[..<comma].lowercased().hasSuffix(";base64"),
              let base64 = address[address.index(after: comma)...].removingPercentEncoding,
              let data = Data(base64Encoded: base64) else { throw FyreFileError.unreadable }
        return (data, FyreFileVersion(of: data, FyreResourceAnswer(url: nil)))
    }

    // MARK: - Internal Coalescing & LRU Storage

    private func acquireOrCreateInFlight(
        for wait: FyreFileWait, user: FyreFileUser?, pixels: CGSize?
    ) -> (UUID, Task<FyreDecodedImage, any Error>) {
        let download = wait.download
        return state.withLock { state in
            // It can have come since the caller has looked.
            if let image = state.image(from: download, since: user?.pageStart) {
                return (UUID(), Task { image })
            }
            if var existing = state.inFlight[wait] {
                existing.activeWaiters += 1
                state.inFlight[wait] = existing
                return (existing.id, existing.task)
            }

            let entryID = UUID()
            // The task keeps the old image, so that it is still there if the server has no other one.
            let old = state.known(download)

            let task = Task.detached(priority: .userInitiated) { [weak self, configuration] () throws -> FyreDecodedImage in
                do {
                    let (data, version) = if let user {
                        try await user.load(
                            FyreFileRequest(.image, at: download.url, maxBytes: configuration.maxDownloadBytes), unlessSameAs: old?.version
                        )
                    } else {
                        try Self.embeddedFile(in: download.url)
                    }
                    try Task.checkCancellation()
                    // Another page can have loaded the same image in the meantime.
                    let image = if let same = [old, self?.known(download)].compactMap(\.self).first(where: { $0.version.digest == version.digest }) {
                        same.image
                    } else {
                        try FyreImageFile.decode(
                            data, from: download, for: pixels, replacing: old?.image,
                            mayBeKept: version.mayBeKept, maxPixels: configuration.maxPixels
                        )
                    }
                    self?.completeInFlight(wait, entryID: entryID, image: image, version: version)
                    return image
                } catch {
                    self?.failInFlight(wait, entryID: entryID, error: error)
                    throw error
                }
            }

            state.inFlight[wait] = InFlightEntry(id: entryID, task: task, activeWaiters: 1)
            return (entryID, task)
        }
    }

    private func known(
        _ download: FyreDownload
    ) -> (image: FyreDecodedImage, version: FyreFileVersion, time: ContinuousClock.Instant)? {
        state.withLock { $0.known(download) }
    }

    private func releaseInFlightWaiter(for wait: FyreFileWait, entryID: UUID) {
        let taskToCancel: Task<FyreDecodedImage, any Error>? = state.withLock { state in
            guard var entry = state.inFlight[wait], entry.id == entryID else {
                return nil
            }
            entry.activeWaiters -= 1
            if entry.activeWaiters <= 0 {
                state.inFlight.removeValue(forKey: wait)
                return entry.task
            }
            state.inFlight[wait] = entry
            return nil
        }
        taskToCancel?.cancel()
    }

    private func completeInFlight(_ wait: FyreFileWait, entryID: UUID, image: FyreDecodedImage, version: FyreFileVersion) {
        let evicted: [CacheEntry] = state.withLock { state in
            if state.inFlight[wait]?.id == entryID {
                state.inFlight.removeValue(forKey: wait)
            }
            return insertIntoCacheLocked(wait.download, image: image, version: version, state: &state)
        }
        withExtendedLifetime(evicted) {}
    }

    private func failInFlight(_ wait: FyreFileWait, entryID: UUID, error: any Error) {
        let download = wait.download
        let removed: CacheEntry? = state.withLock { state in
            if state.inFlight[wait]?.id == entryID {
                state.inFlight.removeValue(forKey: wait)
            }
            // What this page may not load can still be there for another one.
            if Task.isCancelled || error as? FyreFileError == .notAllowed { return nil }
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
        time: ContinuousClock.Instant = .now,
        state: inout State
    ) -> [CacheEntry] {
        var evicted = state.remove(download).map { [$0] } ?? []

        // The file stays, in memory or on the disk. So does the address of an embedded image, which is as large as its file.
        let fileCost = image.file.byteCount + (download.url.isDataURL ? download.url.absoluteString.utf8.count : 0)
        guard configuration.maxEntries > 0,
              configuration.maxMemoryBytes > 0,
              image.byteCost <= configuration.maxMemoryBytes - fileCost else {
            state.evict(image, from: download, version: version, time: time)
            return evicted
        }
        let byteCost = image.byteCost + fileCost

        let tick = state.nextTick()
        state.entries[download] = CacheEntry(
            image: image, version: version, time: time, byteCost: byteCost, lastAccessTick: tick
        )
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
