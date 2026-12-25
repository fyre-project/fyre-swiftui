import Foundation
import Network
import Synchronization

/// Answers every request on this computer with `body` or a redirect, and remembers what was asked.
public final class LocalServer: Sendable {
    /// Names what is in the file, for a client that asks whether it is still the same.
    public static let tag = "\"1\""

    /// What the server has at the moment.
    public struct Site: Sendable {
        public var headers: [String]
        public var redirects: [String: String]
        public var body: Data
        /// Whether it sends only the part of `body` that a request asks for.
        public var ranges: Bool
        public var isReachable = true
    }

    private struct State: Sendable {
        var site: Site
        var requests: [String] = []
        var connections = 0
        var sentBytes = 0
        /// The answers that wait until `release()`.
        var held: [@Sendable () -> Void]?

        mutating func answer(_ request: String) -> Data {
            requests.append(request)
            if let target = site.redirects[LocalServer.path(in: request)] {
                return head("302 Found", ["Location: \(target)", "Content-Length: 0"])
            }
            if isAboutSameFile(request) { return head("304 Not Modified") }
            if site.ranges, let range = LocalServer.range(in: request, of: site.body.count) {
                let part = site.body.subdata(in: range.lowerBound..<range.upperBound + 1)
                sentBytes += part.count
                let range = "bytes \(range.lowerBound)-\(range.upperBound)/\(site.body.count)"
                return head("206 Partial Content", ["Content-Range: \(range)", "Content-Length: \(part.count)"]) + part
            }
            sentBytes += site.body.count
            return head("200 OK", ["Content-Length: \(site.body.count)"]) + site.body
        }

        private func head(_ status: String, _ headers: [String] = []) -> Data {
            Data((["HTTP/1.1 \(status)"] + headers + site.headers + ["", ""]).joined(separator: "\r\n").utf8)
        }

        /// The date only counts without a tag.
        private func isAboutSameFile(_ request: String) -> Bool {
            let (header, question) = request.contains("If-None-Match: ")
                ? ("ETag: ", "If-None-Match: ") : ("Last-Modified: ", "If-Modified-Since: ")
            return site.headers.contains { $0.hasPrefix(header) && request.contains(question + $0.dropFirst(header.count)) }
        }
    }

    /// The connections use it, too.
    private final class SharedState: Sendable {
        let value: Mutex<State>

        init(_ site: Site) { value = Mutex(State(site: site)) }
    }

    public let url: URL
    private let listener: NWListener
    private let state: SharedState

    public var requests: [String] { state.value.withLock(\.requests) }

    /// How many connections there have been. They stay open.
    public var connections: Int { state.value.withLock(\.connections) }

    /// How much of its files the server has sent.
    public var sentBytes: Int { state.value.withLock(\.sentBytes) }

    /// The path of each request.
    public var paths: [String] { requests.map(Self.path) }

    public static func path(in request: String) -> String {
        request.split(separator: " ").dropFirst().first.map(String.init) ?? ""
    }

    /// The first and the last byte that `Range: bytes=…` asks for.
    private static func range(in request: String, of count: Int) -> ClosedRange<Int>? {
        guard let line = request.components(separatedBy: "\r\n").first(where: { $0.lowercased().hasPrefix("range: bytes=") })
        else { return nil }
        let ends = line.drop { $0 != "=" }.dropFirst().split(separator: "-", omittingEmptySubsequences: false)
        guard ends.count == 2, let first = Int(ends[0]), first < count else { return nil }
        return first...min(Int(ends[1]) ?? count - 1, count - 1)
    }

    public func change(_ change: (inout Site) -> Void) { state.value.withLock { change(&$0.site) } }

    /// Lets the next requests wait.
    public func hold() { state.value.withLock { $0.held = [] } }

    public func release() {
        let answers = state.value.withLock { state in
            defer { state.held = nil }
            return state.held ?? []
        }
        for answer in answers { answer() }
    }

    public init(
        headers: [String] = [], redirects: [String: String] = [:], body: Data = Data("OK".utf8), ranges: Bool = false
    ) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let state = SharedState(Site(headers: headers, redirects: redirects, body: body, ranges: ranges))
        @Sendable func serve(_ connection: NWConnection) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
                guard let data, state.value.withLock(\.site.isReachable) else { return connection.cancel() }
                let now = state.value.withLock { state -> (@Sendable () -> Void)? in
                    let answer = state.answer(String(decoding: data, as: UTF8.self))
                    let send: @Sendable () -> Void = {
                        connection.send(content: answer, completion: .contentProcessed { _ in serve(connection) })
                    }
                    guard state.held != nil else { return send }
                    state.held?.append(send)
                    return nil
                }
                now?()
            }
        }
        listener.newConnectionHandler = { connection in
            state.value.withLock { $0.connections += 1 }
            connection.start(queue: .global())
            serve(connection)
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready: continuation.resume(returning: listener?.port?.rawValue ?? 0)
                case let .failed(error): continuation.resume(throwing: error)
                default: return
                }
                listener?.stateUpdateHandler = nil
            }
            listener.start(queue: .global())
        }
        self.listener = listener
        self.state = state
        url = URL(string: "http://127.0.0.1:\(port)")!
    }

    public func stop() { listener.cancel() }
}
