#if !os(watchOS)
import AVFoundation
import Foundation
import FyreBridge
import UniformTypeIdentifiers

/// Gets the parts of a video that `AVPlayer` asks for. By itself, the player would load from every address, also from one
/// in the network of the user, and with the cookies of the app.
final class FyreVideoLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate, @unchecked Sendable {
    private static let streamTypes: Set<String> = [
        "application/vnd.apple.mpegurl", "application/x-mpegurl", "audio/mpegurl", "audio/x-mpegurl",
    ]

    private let url: URL
    private let page: URL?
    private let names: FyreNameLookup
    private let onFailure: @Sendable (FyreVideoError) -> Void
    /// Everything happens on this queue: what the player asks, and what the session reports.
    private let queue = DispatchQueue(label: "dev.fyre.video")
    /// What the player waits for.
    private var parts: [URLSessionTask: AVAssetResourceLoadingRequest] = [:]
    private var session: URLSession?
    private var isStopped = false

    init(url: URL, page: URL?, names: FyreNameLookup, onFailure: @escaping @Sendable (FyreVideoError) -> Void) {
        self.url = url
        self.page = page
        self.names = names
        self.onFailure = onFailure
    }

    /// The asset for the player. It reaches the video only through this loader, and follows no reference to elsewhere.
    func asset() -> AVURLAsset {
        // For an address that the player cannot load by itself, it asks the loader.
        let asset = AVURLAsset(
            url: URL(string: "fyre-video:/video")!,
            options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue]
        )
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    /// Ends all connections. Without this, the session would keep the loader.
    func stop() {
        queue.async { [self] in
            isStopped = true
            session?.invalidateAndCancel()
        }
    }

    // MARK: - The player

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard !isStopped else { return false }
        if url.pathExtension.lowercased() == "m3u8" {
            onFailure(.stream)
            return false
        }
        var part = URLRequest(url: url)
        part.setValue(Self.range(of: request.dataRequest), forHTTPHeaderField: "Range")
        // A range of a compressed answer is not a range of the video.
        part.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let session = session ?? makeSession()
        self.session = session
        let task = session.dataTask(with: part)
        parts[task] = request
        Task { [url, page, names] in
            let isAllowed = await FyreNode.canLoad(from: url, on: page, names: names)
            queue.async {
                if isAllowed { task.resume() } else { self.end(task, saying: .refusedAddress) }
            }
        }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        for (task, part) in parts where part === request {
            parts[task] = nil
            task.cancel()
        }
    }

    private static func range(of request: AVAssetResourceLoadingDataRequest?) -> String {
        guard let request else { return "bytes=0-1" }
        let last = request.requestsAllDataToEndOfResource ? "" : "\(request.requestedOffset + Int64(request.requestedLength) - 1)"
        return "bytes=\(request.requestedOffset)-\(last)"
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.fyreDownloads
        // Nothing of a video is kept.
        configuration.urlCache = nil
        // A long video can come over one request for as long as it plays.
        configuration.timeoutIntervalForResource = 24 * 60 * 60
        let reports = OperationQueue()
        reports.underlyingQueue = queue
        reports.maxConcurrentOperationCount = 1
        return URLSession(configuration: configuration, delegate: self, delegateQueue: reports)
    }

    // MARK: - The server

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        Task { [url, page, names] in
            var next = await request.checkedRedirect(on: page ?? url, context: .video, names: names)
            next?.setValue(task.originalRequest?.value(forHTTPHeaderField: "Range"), forHTTPHeaderField: "Range")
            queue.async { [next] in
                // Otherwise the redirect itself counts as the answer.
                if next == nil { self.end(task, saying: .refusedAddress) }
                completionHandler(next)
            }
        }
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        guard let request = parts[dataTask], let http = response as? HTTPURLResponse else {
            return completionHandler(.cancel)
        }
        let offset = request.dataRequest?.requestedOffset ?? 0
        if Self.streamTypes.contains(http.mimeType?.lowercased() ?? "") {
            end(dataTask, saying: .stream)
        } else if http.statusCode == 200 {
            end(dataTask, saying: .noByteRanges)
        } else if http.statusCode == 206, let length = Self.length(in: http, from: offset) {
            if let information = request.contentInformationRequest {
                information.contentType = Self.contentType(of: http.mimeType)
                information.contentLength = length
                information.isByteRangeAccessSupported = true
            }
            return completionHandler(.allow)
        } else {
            end(dataTask, saying: nil)
        }
        completionHandler(.cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let request = parts[dataTask]?.dataRequest else { return }
        // A server can also call the list of a stream a video.
        if request.currentOffset == 0, data.starts(with: Data("#E".utf8)) {
            end(dataTask, saying: .stream)
        } else {
            request.respond(with: data)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let request = parts.removeValue(forKey: task) else { return }
        if let error { request.finishLoading(with: error) } else { request.finishLoading() }
    }

    /// Ends a part that cannot come, and says why if the author of the page can change that.
    private func end(_ task: URLSessionTask, saying error: FyreVideoError?) {
        guard let request = parts.removeValue(forKey: task) else { return }
        task.cancel()
        // The player shows that it cannot play the video.
        request.finishLoading(with: URLError(.badServerResponse))
        if let error { onFailure(error) }
    }

    /// The size of the whole video, from `Content-Range: bytes 0-1/5000`. `nil` if the part starts elsewhere.
    private static func length(in response: HTTPURLResponse, from offset: Int64) -> Int64? {
        guard let range = response.value(forHTTPHeaderField: "Content-Range"), range.hasPrefix("bytes \(offset)-") else {
            return nil
        }
        return range.split(separator: "/").last.flatMap { Int64($0) }
    }

    /// The type of the video as the system knows it, or MP4 if the server calls it something else.
    private static func contentType(of mimeType: String?) -> String {
        if let mimeType, let type = UTType(mimeType: mimeType),
           type.conforms(to: .audiovisualContent), !type.conforms(to: .playlist) {
            return type.identifier
        }
        return UTType.mpeg4Movie.identifier
    }
}
#endif
