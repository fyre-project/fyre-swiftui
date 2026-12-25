import CoreGraphics
import Foundation
import Synchronization
import FyreBridge
import FyreCraneMock

/// Answers a request for an image or a font as soon as the test has said what, also if nobody waits for it any more.
public final class FileServer: FyreImageResourceFetcher, FyreFontResourceFetcher {
    private struct State {
        var answers: [String: Result<Data, any Error>]
        var requests: [String] = []
        var waiting: [String: [CheckedContinuation<Data, any Error>]] = [:]
    }

    private let state: Mutex<State>

    /// Which addresses have been asked for, in that order.
    public var requests: [String] { state.withLock { $0.requests } }

    /// `files` are there from the start, by their addresses.
    public init(files: [String: Data] = [:]) {
        state = Mutex(State(answers: files.mapValues { .success($0) }))
    }

    public func deliver(_ file: Data, at address: String) {
        answer(.success(file), at: address)
    }

    public func fail(with error: any Error, at address: String) {
        answer(.failure(error), at: address)
    }

    /// Lets the next requests for this address wait.
    public func hold(_ address: String) {
        state.withLock { $0.answers[address] = nil }
    }

    private func answer(_ answer: Result<Data, any Error>, at address: String) {
        let waiting = state.withLock { state in
            state.answers[address] = answer
            return state.waiting.removeValue(forKey: address) ?? []
        }
        for request in waiting { request.resume(with: answer) }
    }

    private func file(at address: String) async throws -> Data {
        try await withCheckedThrowingContinuation { request in
            let answer = state.withLock { state -> Result<Data, any Error>? in
                state.requests.append(address)
                if let answer = state.answers[address] { return answer }
                state.waiting[address, default: []].append(request)
                return nil
            }
            if let answer { request.resume(with: answer) }
        }
    }

    public func fetchImageData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreImageFetchResponse {
        FyreImageFetchResponse(data: try await file(at: url.absoluteString), statusCode: 200)
    }

    public func fetchFontData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreFontFetchResponse {
        FyreFontFetchResponse(data: try await file(at: url.absoluteString), statusCode: 200)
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
