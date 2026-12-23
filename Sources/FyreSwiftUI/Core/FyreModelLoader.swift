import Foundation
import FyreBridge

/// Loads the 3D models of a page. RealityKit gets a file, because it would load from every address by itself, also from
/// one in the network of the user.
@MainActor
final class FyreModelLoader {
    /// The scan of one object in full detail has about 100 MB, as Apple says about Object Capture.
    nonisolated static let maxBytes = 200 * 1024 * 1024

    private let fetcher: any FyreImageResourceFetcher
    /// Elements that show the same model share it.
    private let models = NSMapTable<NSURL, FyreModel>.strongToWeakObjects()

    init(fetcher: any FyreImageResourceFetcher = FyreDefaultImageFetcher(configuration: .fyreModelDownloads)) {
        self.fetcher = fetcher
    }

    /// Starts to load a model. `page` is the address of the page that shows it.
    func model(at url: URL, for page: URL?) -> FyreModel {
        if let model = models.object(forKey: url as NSURL) { return model }
        let model = FyreModel(url: url, page: page, fetcher: fetcher)
        models.setObject(model, forKey: url as NSURL)
        return model
    }
}

/// A model that elements show. When the last one lets go of it, the download ends and the file goes away.
final class FyreModel: Sendable {
    private let file: URL
    private let download: Task<Void, any Error>

    fileprivate init(url: URL, page: URL?, fetcher: any FyreImageResourceFetcher) {
        // RealityKit goes by the end of the name. Nothing else of the address gets into it.
        let ending = url.pathExtension.lowercased() == "reality" ? "reality" : "usdz"
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(ending)")
        self.file = file
        download = Task.detached(priority: .userInitiated) {
            let maxBytes = FyreModelLoader.maxBytes
            let data = try await fetcher.fetchImageData(from: url, for: page, maxBytes: maxBytes).data
            guard data.count <= maxBytes else { throw FyreImageLoadError.responseTooLarge(limitBytes: maxBytes) }
            try data.write(to: file)
            // Then `deinit` has come too early to remove the file.
            if Task.isCancelled { try? FileManager.default.removeItem(at: file) }
        }
    }

    deinit {
        download.cancel()
        try? FileManager.default.removeItem(at: file)
    }

    /// The file, once it is there. It stays for as long as somebody holds the model.
    func load() async throws -> URL {
        try await download.valueUnlessCancelled
        return file
    }
}

extension URLSessionConfiguration {
    /// Like for images, but a model can be much larger, and takes longer.
    static var fyreModelDownloads: URLSessionConfiguration {
        let configuration = fyreDownloads
        configuration.timeoutIntervalForResource = 600
        return configuration
    }
}
