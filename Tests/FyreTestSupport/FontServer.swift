import Foundation
import Synchronization
import FyreBridge

/// Answers a request for a font as soon as the test has given it the file, also if nobody waits for the answer any more.
public final class FontServer: FyreFontResourceFetcher {
    private struct State {
        var files: [String: Data]
        var requests: [String] = []
        var waiting: [String: [CheckedContinuation<Data, Never>]] = [:]
    }

    private let state: Mutex<State>

    /// Which addresses have been asked for, in that order.
    public var requests: [String] { state.withLock { $0.requests } }

    /// `files` are there from the start, by their addresses.
    public init(files: [String: Data] = [:]) {
        state = Mutex(State(files: files))
    }

    public func deliver(_ file: Data, at address: String) {
        let waiting = state.withLock { state in
            state.files[address] = file
            return state.waiting.removeValue(forKey: address) ?? []
        }
        for request in waiting { request.resume(returning: file) }
    }

    public func fetchFontData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreFontFetchResponse {
        let address = url.absoluteString
        let file = await withCheckedContinuation { request in
            let file = state.withLock { state -> Data? in
                state.requests.append(address)
                if let file = state.files[address] { return file }
                state.waiting[address, default: []].append(request)
                return nil
            }
            if let file { request.resume(returning: file) }
        }
        return FyreFontFetchResponse(data: file, statusCode: 200)
    }
}

extension ProgrammaticMockHost {
    /// What the elements of the page have heard about their fonts, such as `load 2`.
    public var fontEvents: [String] {
        recordedInputs.compactMap { input in
            if case .customEvent(let id, let name, _, _) = input.event { "\(name) \(id)" } else { nil }
        }
    }
}
