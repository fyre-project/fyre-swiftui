import Foundation
import FyreBridge

/// Stands in for the network of a real engine: it asks the servers for the files of a page that no route has.
///
/// The engine follows the redirects itself, because it has to check where each of them leads. Only where the name of a server leads, it
/// cannot know.
final class MockNetwork: Sendable {
    private let names: FyreNameLookup
    private let session: URLSession

    init(host: LocalVMLMockHost, configuration: URLSessionConfiguration = .ephemeral, names: FyreNameLookup = .system) {
        self.names = names
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        // Otherwise a page could find out what pages of other sites have loaded.
        configuration.urlCache = nil
        session = URLSession(configuration: configuration, delegate: Answers(for: host), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    /// `servers` are those of the app itself. Its pages come from there.
    func load(_ request: FyreRouteRequest, forPagesFrom servers: [String]) {
        var question = URLRequest(url: request.url)
        question.httpMethod = request.method
        question.httpBody = request.body.isEmpty ? nil : request.body
        for (name, value) in request.headers { question.setValue(value, forHTTPHeaderField: name) }
        question.setValue(request.accept.rawHeader, forHTTPHeaderField: "Accept")
        question.setValue(request.contentType, forHTTPHeaderField: "Content-Type")
        // The headers of the answer have to be about the same bytes as those that the engine gets.
        question.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let task = session.dataTask(with: question)
        task.taskDescription = String(request.id)
        Task { [names, host = request.url.host() ?? ""] in
            // The engine has checked the host as it is written. If that is in the network of the user, it is the one of the page.
            let isOwn = FyreServerPlace(host: host) > .internet
            if isOwn { task.resume() } else if await names.mayLoad(from: host, on: servers) { task.resume() } else { task.cancel() }
        }
    }
}

/// Hands on what the servers say, for the requests whose numbers the tasks have.
private final class Answers: NSObject, URLSessionDataDelegate {
    /// The session keeps this object for as long as it runs.
    private weak let host: LocalVMLMockHost?

    init(for host: LocalVMLMockHost) { self.host = host }

    private func requestID(of task: URLSessionTask) -> UInt64 { task.taskDescription.flatMap(UInt64.init) ?? 0 }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse
    ) async -> URLSession.ResponseDisposition {
        guard let response = response as? HTTPURLResponse else { return .cancel }
        var headers: [String: String] = [:]
        for (name, value) in response.allHeaderFields { headers["\(name)"] = "\(value)" }
        let answer = FyreRouteResponse(
            status: response.statusCode, contentType: headers.removeValue(forKey: "Content-Type") ?? "",
            location: headers.removeValue(forKey: "Location"), headers: headers, ending: .moreFollows
        )
        return host?.sendAnswer(answer, to: requestID(of: dataTask)) == .sent ? .allow : .cancel
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        // Perhaps nobody wants it any more.
        if host?.sendBody(data, ending: .moreFollows, to: requestID(of: dataTask)) != .sent { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if task.response == nil {
            host?.sendAnswer(nil, to: requestID(of: task))
        } else {
            host?.sendBody(Data(), ending: error == nil ? .complete : .broken, to: requestID(of: task))
        }
    }
}
