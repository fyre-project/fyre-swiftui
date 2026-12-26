import AVKit
import FyreBridge
import SwiftUI

/// SwiftUI's `VideoPlayer` with the video at `url`. Its children lie over the video.
///
/// ## Attributes
/// * `url` - The address of the video, absolute or relative to the address of the page. It is one file, such as MP4 or
///   MOV, on a server that sends byte ranges, or a stream (HLS). The Apple Watch loads the whole file first, once the
///   element is on the screen, and takes at most 50 MB and no stream.
struct VideoPlayer: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @State private var video: FyreVideo?

    #if os(watchOS)
    private static let detachedLoader = FyreModelLoader()
    /// The watch loads a whole video, so only once somebody can see the element.
    @State private var isOnScreen = false
    #else
    private let isOnScreen = true
    #endif

    private struct Wanted: Equatable {
        let download: FyreDownload?
        let isOnScreen: Bool
    }

    private var activeSession: FyreTabSession? { session ?? fyreContext.session }

    var body: some View {
        let page = FyreControlHelpers.pageURL(of: node, in: activeSession)
        // An offline, loading or error screen loads nothing from the network.
        let url = activeSession?.isLifecycleScreen == true
            ? nil : node.safeURL(for: "url", relativeTo: page, context: .video, session: activeSession)
        let download = url.map { FyreDownload($0, for: page) }
        AVKit.VideoPlayer(player: video?.player) {
            node.childrenViews()
        }
        .task(every: Wanted(download: download, isOnScreen: isOnScreen)) {
            // The view can only have been away, for example under another page.
            guard download != video?.download else { return }
            video = isOnScreen ? url.map { makeVideo(at: $0, for: page) } : nil
        }
        #if os(watchOS)
        .onScrollVisibilityChange(threshold: 0.01) { isOnScreen = $0 }
        #endif
    }

    private var source: FyreVideo.Source {
        #if os(watchOS)
        .whole((activeSession?.engine.modelLoader ?? Self.detachedLoader).fetcher, maxBytes: FyreVideo.maxWatchBytes)
        #else
        .parts(.system)
        #endif
    }

    private func makeVideo(at url: URL, for page: URL?) -> FyreVideo {
        FyreVideo(url: url, page: page, source: source) { [node, session = activeSession] error in
            let address = url.absoluteString
            let hint: String? = if case .refusedAddress = error { FyreNode.FyreURLContext.video.rule } else { nil }
            let message = switch error {
            case .refusedAddress(let refused): "Refused to load a video from \(refused.absoluteString)."
            case .stream: "\(address) is a stream (HLS), which an Apple Watch cannot play. It plays a video in one file, such as MP4 or MOV."
            case .protected: "\(address) is protected with FairPlay, which a page cannot play."
            case .streamFileTooLarge: "A file of the stream at \(address) is larger than 50 MB, the most that the client loads for one."
            case .noByteRanges: "The server of \(address) does not send parts of a file (byte ranges), which a video needs."
            case .tooLarge: "The video at \(address) is larger than 50 MB, the most that Apple Watch takes."
            }
            FyreDiagnostics.emit(
                code: .attr001,
                message: message,
                hint: hint,
                address: url,
                node: node,
                session: session,
                dedupeKey: "video-url:\(node.id):\(address):\(error)"
            )
        }
    }
}
