import Foundation
import FyreBridge

/// Keeps the 3D models of pages. RealityKit gets a file, because by itself it would load past the rules of the page.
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

    private struct WeakDownload {
        weak var download: Download?
    }

    /// Elements on pages of the same origin share their models.
    private var entries: [FyreDownload: Entry] = [:]
    /// The downloads that elements wait for at the moment.
    private var downloads: [FyreFileWait: WeakDownload] = [:]

    /// How many models are on their way.
    var downloadCount: Int { downloads.values.count { $0.download != nil } }

    /// The model from an address, if an element on a page of the same origin still shows it. For a page that has begun at
    /// `start`, one that nobody may keep has to have come since then.
    func modelInUse(from url: URL, for page: URL?, since start: ContinuousClock.Instant? = nil) -> FyreModel? {
        guard let entry = entries[FyreDownload(url, for: page)], let (model, version) = entry.known else { return nil }
        return version.mayBeKept || entry.time >= start ?? entry.time ? model : nil
    }

    /// Loads a model for an element, unless its page has it already. Elements of a page that ask at the same time share the download.
    func loadModel(from url: URL, for user: FyreFileUser) async throws -> FyreModel {
        let wait = FyreFileWait(url, for: user)
        if let entry = entries[wait.download], let model = entry.model, entry.time >= user.pageStart { return model }
        let download = downloads[wait]?.download ?? startDownload(for: wait, user: user)
        defer { withExtendedLifetime(download) {} }
        return try await download.task.valueUnlessCancelled
    }

    private func startDownload(for wait: FyreFileWait, user: FyreFileUser) -> Download {
        let address = wait.download
        // The download keeps the old model, so that it is still there if the server has no other one.
        let old = entries[address]?.known
        let download = Download(Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let (data, version) = try await user.load(
                    FyreFileRequest(.model, at: address.url, maxBytes: Self.maxBytes), unlessSameAs: old?.version
                )
                let model = if let old, old.version.digest == version.digest {
                    old.model
                } else {
                    try FyreModel(data, from: address.url)
                }
                await self?.finish(address, with: Entry(model: model, version: version))
                return model
            } catch {
                // What this page may not load can still be there for another one.
                if error as? FyreFileError != .notAllowed {
                    // Without an answer, the old model stays, unless nobody may keep it.
                    let isGone = error.isAnswer || old?.version.mayBeKept == false
                    await self?.finish(address, with: isGone ? nil : Entry(model: old?.model, version: old?.version))
                }
                throw error
            }
        })
        entries = entries.filter { $0.value.model != nil }
        downloads = downloads.filter { $0.value.download != nil }
        downloads[wait] = WeakDownload(download: download)
        return download
    }

    private func finish(_ address: FyreDownload, with entry: Entry?) {
        // Nobody waits for a download that is cancelled.
        if !Task.isCancelled { entries[address] = entry }
    }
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
