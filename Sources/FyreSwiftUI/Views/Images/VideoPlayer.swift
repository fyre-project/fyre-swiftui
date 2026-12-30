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
    /// The watch loads a whole video, so only once somebody can see the element.
    @State private var isOnScreen = false
    #else
    private let isOnScreen = true
    #endif

    private struct Wanted: Equatable {
        let download: FyreDownload?
        let isOnScreen: Bool
    }

    #if os(macOS)
    /// Keeps `AVKit.framework` linked in macOS apps that only mount `AVKit.VideoPlayer`
    /// (which lives in `_AVKit_SwiftUI.framework`). Without `AVKit.framework` linked,
    /// `_AVKit_SwiftUI.VideoPlayerView` aborts at runtime demangling `AVPlayerView` (#519).
    private static let linkedAVPlayerViewClassName = NSStringFromClass(AVPlayerView.self)
    #endif

    private var activeSession: FyreTabSession? { session ?? fyreContext.session }

    var body: some View {
        #if os(macOS)
        let _ = Self.linkedAVPlayerViewClassName
        #endif
        // Without a `user`, it is an offline, loading or error screen, which loads nothing from the network.
        let user = FyreControlHelpers.fileUser(node, in: activeSession)
        let url = user.flatMap { node.safeURL(for: "url", relativeTo: $0.page, context: .video, session: activeSession) }
        let download = url.map { FyreDownload($0, for: user?.page) }
        AVKit.VideoPlayer(player: video?.player) {
            node.childrenViews()
        }
        .task(every: Wanted(download: download, isOnScreen: isOnScreen)) {
            // The view can only have been away, for example under another page.
            guard download != video?.download else { return }
            video = if isOnScreen, let url, let user { makeVideo(at: url, for: user) } else { nil }
        }
        #if os(watchOS)
        .onScrollVisibilityChange(threshold: 0.01) { isOnScreen = $0 }
        #endif
    }

    private var source: FyreVideo.Source {
        #if os(watchOS)
        .whole(maxBytes: FyreVideo.maxWatchBytes)
        #else
        .parts
        #endif
    }

    private func makeVideo(at url: URL, for user: FyreFileUser) -> FyreVideo {
        FyreVideo(url: url, user: user, source: source) { [node, session = activeSession] error in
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
