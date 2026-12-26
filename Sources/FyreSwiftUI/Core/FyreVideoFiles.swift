#if !os(watchOS)
import Foundation
import FyreBridge

/// Loads the files of one video: the video itself, or those of a stream (HLS). For a part that the player loads itself, it says whether the
/// page may do that. No file goes past it, so that the engine can take over at this place later.
///
/// They have the rules of images: the page may only load from certain addresses, also after a redirect, and nothing goes along that would
/// make it a request of the user.
final class FyreVideoFiles: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// What the one who has asked for a file hears of it, in this order.
    enum News {
        case answer(HTTPURLResponse)
        case bytes(Data)
        /// Nothing else follows. Without an error, all of it is there.
        case end((any Error)?)
        /// Nothing else follows, because the page may not load from there.
        case refused(URL)
    }

    typealias Report = (News) -> Void

    private let film: URL
    private let page: URL?
    private let names: FyreNameLookup
    /// Everything happens on this queue: whoever asks calls from it, and hears the news on it.
    private let queue: DispatchQueue
    private var reports: [URLSessionTask: Report] = [:]
    private var session: URLSession?
    private(set) var isStopped = false

    init(of film: URL, for page: URL?, names: FyreNameLookup, on queue: DispatchQueue) {
        self.film = film
        self.page = page
        self.names = names
        self.queue = queue
    }

    /// Whether the page may load from an address. One in a playlist has the same rules as one that a server sends us on to.
    func mayLoad(from url: URL) async -> Bool {
        await URLRequest(url: url).checkedRedirect(on: page ?? film, context: .video, names: names) != nil
    }

    /// Loads a file, or only the bytes that a header `Range` asks for. After ``stop()``, nothing loads any more.
    func load(_ url: URL, range: String? = nil, report: @escaping Report) -> URLSessionTask? {
        guard !isStopped else { return nil }
        var request = URLRequest(url: url)
        if let range {
            request.setValue(range, forHTTPHeaderField: "Range")
            // A range of a compressed answer is not a range of the video.
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        }
        let session = session ?? makeSession()
        self.session = session
        let task = session.dataTask(with: request)
        reports[task] = report
        Task {
            let isAllowed = await mayLoad(from: url)
            queue.async { if isAllowed { task.resume() } else { self.end(task, with: .refused(url)) } }
        }
        return task
    }

    /// What has come of a file in a second, or 5 MB of it. Only the queue changes it.
    final class Sample: @unchecked Sendable {
        fileprivate(set) var data = Data()
        /// The last address of the file, after all redirects.
        fileprivate(set) var address: URL
        /// How many bits have come per second, without the time until the server has answered.
        fileprivate(set) var speed = 0.0
        fileprivate var begin = ContinuousClock.now
        fileprivate var onEnd: (() -> Void)?

        fileprivate init(_ address: URL) { self.address = address }

        fileprivate func end() {
            guard let onEnd else { return }
            self.onEnd = nil
            speed = Double(data.count) * 8 / ((ContinuousClock.now - begin) / .seconds(1))
            onEnd()
        }
    }

    /// Loads a file, but only for a second. That says how fast the line is.
    func sample(_ url: URL) async -> Sample {
        let sample = Sample(url)
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                var task: URLSessionTask?
                sample.onEnd = {
                    if let task { self.cancel(task) }
                    continuation.resume()
                }
                task = load(url) { news in
                    switch news {
                    case .answer(let answer) where answer.statusCode == 200: (sample.address, sample.begin) = (answer.url ?? url, .now)
                    case .bytes(let data) where sample.data.count < 5_000_000: sample.data.append(data)
                    default: sample.end()
                    }
                }
                if task == nil { sample.end() }
                queue.asyncAfter(deadline: .now() + .seconds(1)) { sample.end() }
            }
        }
        return sample
    }

    /// Ends a load that nobody wants any more. No news comes after that.
    func cancel(_ task: URLSessionTask) {
        reports[task] = nil
        task.cancel()
    }

    /// Ends all connections. Without this, the session would keep this object.
    func stop() {
        isStopped = true
        for task in reports.keys { end(task, with: .end(URLError(.cancelled))) }
        session?.invalidateAndCancel()
    }

    private func end(_ task: URLSessionTask, with news: News) {
        reports.removeValue(forKey: task)?(news)
        task.cancel()
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.fyreDownloads
        // Nothing of a video is kept.
        configuration.urlCache = nil
        // A long video can come over one request for as long as it plays.
        configuration.timeoutIntervalForResource = 24 * 60 * 60
        let news = OperationQueue()
        news.underlyingQueue = queue
        news.maxConcurrentOperationCount = 1
        return URLSession(configuration: configuration, delegate: self, delegateQueue: news)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        Task { [film, page, names] in
            var next = await request.checkedRedirect(on: page ?? film, context: .video, names: names)
            next?.setValue(task.originalRequest?.value(forHTTPHeaderField: "Range"), forHTTPHeaderField: "Range")
            queue.async { [next] in
                // Otherwise the redirect itself counts as the answer.
                if next == nil { self.end(task, with: .refused(request.url ?? film)) }
                completionHandler(next)
            }
        }
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        if let http = response as? HTTPURLResponse { reports[dataTask]?(.answer(http)) }
        // Whoever has asked can have cancelled it.
        completionHandler(reports[dataTask] == nil ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        reports[dataTask]?(.bytes(data))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        reports.removeValue(forKey: task)?(.end(error))
    }
}
#endif
