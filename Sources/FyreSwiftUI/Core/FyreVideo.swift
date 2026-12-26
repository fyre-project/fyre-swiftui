import AVFoundation
import Foundation
import FyreBridge

/// Why a video does not play, if the author of the page can change that.
enum FyreVideoError: Error, Equatable, Sendable {
    /// Also of a part of a stream.
    case refusedAddress(URL)
    /// A list of the parts of a video, as HLS has it. Only the Apple Watch cannot play one.
    case stream
    /// A stream that only plays with FairPlay.
    case protected
    case noByteRanges
    case tooLarge
    /// A playlist or, on a Mac, a part of a stream.
    case streamFileTooLarge
}

/// The video of one `<VideoPlayer>`, with its player. When the element lets go of it, the video stops and nothing of it
/// stays.
@MainActor
final class FyreVideo {
    enum Source {
        #if !os(watchOS)
        /// The client loads each part that the player asks for.
        case parts(FyreNameLookup)
        #endif
        /// The whole video comes into a file first. On a watch, the client cannot load parts for the player.
        case whole(any FyreImageResourceFetcher, maxBytes: Int)
    }

    nonisolated static let maxWatchBytes = 50 * 1024 * 1024

    let download: FyreDownload
    let player = AVPlayer()
    #if !os(watchOS)
    private var loader: FyreVideoLoader?
    #endif
    private var file: FyreVideoFile?
    private var loading: Task<Void, Never>?

    init(url: URL, page: URL?, source: Source, onFailure: @escaping @MainActor (FyreVideoError) -> Void) {
        download = FyreDownload(url, for: page)
        switch source {
        #if !os(watchOS)
        case .parts(let names):
            let loader = FyreVideoLoader(url: url, page: page, names: names) { [weak self] error in
                Task { @MainActor in
                    // A server can have a stream at any address. The player only plays it if it knows that from the start.
                    if error == .stream { self?.play(isStream: true) } else { onFailure(error) }
                }
            }
            self.loader = loader
            play(isStream: url.pathExtension.lowercased() == "m3u8")
        #endif
        case .whole(let fetcher, let maxBytes):
            guard url.pathExtension.lowercased() != "m3u8" else {
                onFailure(.stream)
                return
            }
            let type = ["mov", "m4v"].first { $0 == url.pathExtension.lowercased() } ?? "mp4"
            // While it waits, it must not hold the video, so that the video can go.
            loading = Task { [weak self] in
                // The folder for files from servers. The next start of the app removes what is left in it.
                guard let place = await FyreFileFolder.shared.place(for: "video.\(type)") else { return }
                let file = FyreVideoFile(url: url, page: page, fetcher: fetcher, file: place, maxBytes: maxBytes)
                self?.file = file
                do {
                    let video = try await file.load()
                    if try FileHandle(forReadingFrom: video).read(upToCount: 2) == Data("#E".utf8) { return onFailure(.stream) }
                    // A file on the device follows no reference to another server.
                    self?.player.replaceCurrentItem(with: AVPlayerItem(url: video))
                } catch FyreImageLoadError.refusedAddress {
                    onFailure(.refusedAddress(url))
                } catch FyreImageLoadError.responseTooLarge {
                    onFailure(.tooLarge)
                } catch {}
            }
        }
    }

    #if !os(watchOS)
    private func play(isStream: Bool) {
        let item = (loader?.asset(isStream: isStream)).map(AVPlayerItem.init)
        // Then the client has sorted the qualities of a stream.
        item?.startsOnFirstEligibleVariant = FyreVideoLoader.loadsParts
        player.replaceCurrentItem(with: item)
    }
    #endif

    deinit {
        loading?.cancel()
        #if !os(watchOS)
        loader?.stop()
        #endif
        Task { @MainActor [player = self.player] in player.replaceCurrentItem(with: nil) }
    }
}

/// The file of a whole video, in a folder for it alone. When nobody holds it any more, the download ends and the folder goes.
private final class FyreVideoFile: Sendable {
    private let file: URL
    private let download: Task<Void, any Error>

    init(url: URL, page: URL?, fetcher: any FyreImageResourceFetcher, file: URL, maxBytes: Int) {
        self.file = file
        download = Task.detached(priority: .userInitiated) {
            let data = try await fetcher.fetchImageData(from: url, for: page, maxBytes: maxBytes).data
            guard data.count <= maxBytes else { throw FyreImageLoadError.responseTooLarge(limitBytes: maxBytes) }
            try data.write(to: file)
        }
    }

    deinit {
        download.cancel()
        // A write that comes later finds no folder.
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    /// The file, once it is there.
    func load() async throws -> URL {
        try await download.valueUnlessCancelled
        return file
    }
}
