import CoreGraphics
import Foundation
import Synchronization
import FyreBridge
import FyreCraneMock

/// The server of the images, fonts, 3D models and videos of a page. It answers as soon as the test has said what, also if nobody waits for it
/// any more.
public final class FileServer: Sendable {
    private struct Request: Sendable {
        /// What the client calls the file that it still has.
        let knownTag: String?
        let reply: @Sendable (FyreRouteResponse?) -> Void
    }

    private struct State {
        /// Without a response, the server does not answer.
        var answers: [String: FyreRouteResponse?]
        var requests: [String] = []
        var waiting: [String: [Request]] = [:]
        var sentBytes = 0

        mutating func answer(_ request: Request, with answer: FyreRouteResponse?) -> FyreRouteResponse? {
            guard var answer else { return nil }
            if let tag = answer.headers["ETag"], tag == request.knownTag { (answer.status, answer.body) = (304, Data()) }
            sentBytes += answer.body.count
            return answer
        }
    }

    private let state: Mutex<State>

    /// Which addresses have been asked for, in that order.
    public var requests: [String] { state.withLock { $0.requests } }

    /// How much of its files the server has sent.
    public var sentBytes: Int { state.withLock { $0.sentBytes } }

    /// `files` are there from the start, by their addresses.
    public init(files: [String: Data] = [:]) {
        state = Mutex(State(answers: files.mapValues { .file($0) }))
    }

    /// From now on, pages get from here what no other route of `host` has.
    public func serve(_ host: LocalVMLMockHost) {
        host.registerDynamicRoute("*") { [weak host] request in
            self.receive(request.url.absoluteString, knownTag: request.headers["If-None-Match"]) { [weak host] answer in
                host?.sendAnswer(answer, to: request.id)
            }
            return .later
        }
    }

    /// The same for an engine that the test plays itself. It checks nothing.
    public func serve(_ host: ProgrammaticMockHost) {
        host.onLoadResource { [weak host] tabID, request in
            self.receive(request.url.absoluteString, knownTag: request.knownVersion) { [weak host] answer in
                func emit(_ part: FyreResourceEvent.Part) { host?.emitResource(FyreResourceEvent(id: request.id, tabID: tabID, part: part)) }
                guard let answer else { return emit(.failure(.noAnswer)) }
                emit(.answer(FyreResourceAnswer(
                    url: request.url, status: answer.status, mimeType: answer.contentType ?? "", version: answer.headers["ETag"],
                    mayBeKept: answer.headers["Cache-Control"] != "no-store"
                )))
                if !answer.body.isEmpty { emit(.bytes(answer.body)) }
                emit(.end)
            }
        }
    }

    public func deliver(_ file: Data, at address: String) { answer(.file(file), at: address) }

    /// Without a response, the server does not answer.
    public func answer(_ answer: FyreRouteResponse?, at address: String) {
        let replies = state.withLock { state in
            state.answers[address] = .some(answer)
            return (state.waiting.removeValue(forKey: address) ?? []).map { ($0.reply, state.answer($0, with: answer)) }
        }
        for (reply, answer) in replies { reply(answer) }
    }

    /// Lets the next requests for this address wait.
    public func hold(_ address: String) {
        state.withLock { _ = $0.answers.removeValue(forKey: address) }
    }

    private func receive(_ address: String, knownTag: String?, reply: @escaping @Sendable (FyreRouteResponse?) -> Void) {
        let request = Request(knownTag: knownTag, reply: reply)
        let answer = state.withLock { state -> FyreRouteResponse?? in
            state.requests.append(address)
            guard let answer = state.answers[address] else {
                state.waiting[address, default: []].append(request)
                return nil
            }
            return .some(state.answer(request, with: answer))
        }
        if let answer { reply(answer) }
    }
}

extension FyreRouteResponse {
    /// A file that every website may load. The server does not say what it is.
    public static func file(_ data: Data, status: Int = 200, headers: [String: String] = [:]) -> FyreRouteResponse {
        let headers = headers.merging(["Access-Control-Allow-Origin": "*"]) { given, _ in given }
        return FyreRouteResponse(status: status, contentType: "", headers: headers, body: data)
    }
}

/// The file of an image that is only as wide as it says.
public func imageFile(width: Int) -> Data {
    let context = CGContext(
        data: nil, width: width, height: 10, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )
    return context?.makeImage().flatMap { Drawing($0, scale: 1)?.png } ?? Data()
}

extension ProgrammaticMockHost {
    /// What the elements of the page have heard about their fonts, such as `load 2`.
    public var fontEvents: [String] {
        recordedInputs.compactMap { input in
            if case .customEvent(let id, let name, _, _) = input.event { "\(name) \(id)" } else { nil }
        }
    }
}
