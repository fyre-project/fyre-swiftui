import Foundation
import FyreBridge

/// Loads the 3D models of a page. RealityKit gets a file, because it would load from every address by itself, also from
/// one in the network of the user.
///
/// As with images, each page asks for its models again, and shows those that are still there in the meantime. They are large,
/// so the loader itself keeps none.
@MainActor
final class FyreModelLoader {
    /// The scan of one object in full detail has about 100 MB, as Apple says about Object Capture.
    nonisolated static let maxBytes = 200 * 1024 * 1024

    private struct Entry {
        /// The last model from an address, for as long as somebody shows it.
        weak var model: FyreModel?
        /// Which file it is from.
        var version: FyreFileVersion?
        /// When the server was asked last, and has answered or not.
        var time = ContinuousClock.now
        /// The download that elements wait for at the moment.
        weak var download: Download?

        /// The model that somebody still shows, and which file it is from.
        var known: (model: FyreModel, version: FyreFileVersion)? {
            if let model, let version { (model, version) } else { nil }
        }
    }

    /// Ends when nobody waits for it any more.
    private final class Download: Sendable {
        let task: Task<FyreModel, any Error>

        init(_ task: Task<FyreModel, any Error>) { self.task = task }

        deinit { task.cancel() }
    }

    private let fetcher: any FyreImageResourceFetcher
    /// Elements on pages of the same origin share their models.
    private var entries: [FyreDownload: Entry] = [:]

    init(fetcher: any FyreImageResourceFetcher = FyreDefaultImageFetcher(configuration: .fyreModelDownloads)) {
        self.fetcher = fetcher
    }

    /// How many models are on their way.
    var downloadCount: Int { entries.values.count { $0.download != nil } }

    /// The model from an address, if an element on a page of the same origin still shows it. For a page that has begun at
    /// `start`, one that nobody may keep has to have come since then.
    func modelInUse(from url: URL, for page: URL?, since start: ContinuousClock.Instant? = nil) -> FyreModel? {
        guard let entry = entries[FyreDownload(url, for: page)], let (model, version) = entry.known else { return nil }
        return version.mayBeKept || entry.time >= start ?? entry.time ? model : nil
    }

    /// Loads a model for `page`, which has begun at `start`. For it, the server has to have answered since then.
    ///
    /// Elements that ask at the same time share the download.
    func loadModel(from url: URL, for page: URL?, since start: ContinuousClock.Instant? = nil) async throws -> FyreModel {
        let address = FyreDownload(url, for: page)
        let entry = entries[address]
        if let entry, let model = entry.model, entry.time >= start ?? entry.time { return model }
        let download = entry?.download ?? startDownload(from: address, on: page)
        defer { withExtendedLifetime(download) {} }
        return try await download.task.valueUnlessCancelled
    }

    private func startDownload(from address: FyreDownload, on page: URL?) -> Download {
        // The download keeps the old model, so that it is still there if the server has no other one.
        let old = entries[address]?.known
        let download = Download(Task.detached(priority: .userInitiated) { [weak self, fetcher] in
            do {
                let maxBytes = Self.maxBytes
                let (data, version) = try await fetcher.fetchFile(
                    from: address.url, for: page, maxBytes: maxBytes, unlessSameAs: old?.version
                )
                guard data.count <= maxBytes else { throw FyreImageLoadError.responseTooLarge(limitBytes: maxBytes) }
                let model = if let old, old.version.digest == version.digest {
                    old.model
                } else {
                    try FyreModel(data, from: address.url)
                }
                await self?.finish(address, with: Entry(model: model, version: version))
                return model
            } catch {
                // Without an answer, the old model stays, unless nobody may keep it.
                let isGone = error.isAnswer || old?.version.mayBeKept == false
                await self?.finish(address, with: isGone ? nil : Entry(model: old?.model, version: old?.version))
                throw error
            }
        })
        entries = entries.filter { $0.value.model != nil || $0.value.download != nil }
        entries[address, default: Entry()].download = download
        return download
    }

    private func finish(_ address: FyreDownload, with entry: Entry?) {
        // Nobody waits for a download that is cancelled, and a newer one may run.
        if !Task.isCancelled { entries[address] = entry }
    }

    /// Forgets what nobody shows at the moment.
    func clearCache() { (fetcher as? FyreDefaultImageFetcher)?.clearCache() }
}

/// The file of a model that elements show. It goes away when the last one lets go of it.
final class FyreModel: Sendable {
    let file: URL

    fileprivate init(_ data: Data, from address: URL) throws {
        // RealityKit goes by the end of the name. Nothing else of the address gets into it.
        let ending = address.pathExtension.lowercased() == "reality" ? "reality" : "usdz"
        file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(ending)")
        try data.write(to: file)
    }

    deinit { try? FileManager.default.removeItem(at: file) }
}

extension URLSessionConfiguration {
    /// Like for images, but a model can be much larger, and takes longer.
    static var fyreModelDownloads: URLSessionConfiguration {
        let configuration = fyreDownloads
        configuration.timeoutIntervalForResource = 600
        return configuration
    }
}
