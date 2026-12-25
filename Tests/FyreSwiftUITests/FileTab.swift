import Foundation
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// A tab whose server answers with files. The test is the server, the user and the clock.
@MainActor
final class FileTab {
    static let home = URL(string: "https://app.example/")!
    static let next = URL(string: "https://app.example/next")!
    static let report = URL(string: "https://app.example/report")!

    let host = LocalVMLMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    private let server = Server()
    /// Everybody who waits for a second to pass.
    private var sleepers: [CheckedContinuation<Void, Never>] = []

    private final class Server: Sendable {
        let answers = Mutex<[FyreRouteResponse]>([])
        let requests = Mutex<[FyreRouteRequest]>([])
    }

    /// `first` is the answer to the first address. `onFile` is the function of the app.
    init(
        first: FyreRouteResponse = .vml("<Text>Home</Text>"), isScriptClosable: Bool = false,
        onFile: (@MainActor (FyreFileOffer) -> FyreFileHandling)? = nil
    ) async throws {
        host.registerDynamicRoute("/") { _ in first }
        host.registerRoute("/next", vml: "<Text>Next</Text>")
        host.registerDynamicRoute("/report") { [server] request in
            server.requests.withLock { $0.append(request) }
            return server.answers.withLock { $0.isEmpty ? FyreRouteResponse(status: 500) : $0.removeFirst() }
        }
        engine = FyreEngine(host: host)
        engine.onFile = onFile
        session = try await engine.openTab(url: Self.home, isScriptClosable: isScriptClosable)
        session.noteFyreViewMounted(true)
        session.sleep = { [weak self] _ in await withCheckedContinuation { self?.sleepers.append($0) } }
    }

    func close() async {
        for sleeper in sleepers { sleeper.resume() }
        sleepers = []
        await engine.shutdown()
    }

    func aSecondPasses() async {
        #expect(await waitUntil { !self.sleepers.isEmpty })
        for sleeper in sleepers { sleeper.resume() }
        sleepers = []
    }

    // MARK: - The Server

    /// The user follows a link, and the server gives these answers to the next requests.
    func load(_ answers: FyreRouteResponse...) {
        server.answers.withLock { $0 = answers }
        session.navigate(to: Self.report)
    }

    /// Sends more of the last file, and says whether somebody still wants it.
    @discardableResult
    func send(_ text: String, ending: FyreRouteResponse.Ending = .complete) async -> Bool {
        guard let id = server.requests.withLock({ $0.last?.id }) else { return false }
        var result = LocalVMLMockHost.SentBody.later
        // The client has to say first where the file goes.
        _ = await waitUntil {
            result = self.host.sendBody(Data(text.utf8), ending: ending, to: id)
            return result != .later
        }
        return result == .sent
    }

    // MARK: - The User

    var files: [FyreServerFile] { session.serverFiles }

    /// Waits until the file with this number is as the test wants it.
    func file(_ index: Int = 0, _ isReady: @MainActor (FyreServerFile) -> Bool) async -> FyreServerFile? {
        let isThere = await waitUntil { self.files.indices.contains(index) && isReady(self.files[index]) }
        return isThere ? files[index] : nil
    }

    /// The file in the dialog in which the user chooses a place.
    var fileToSave: URL? {
        if case .save(let place) = engine.filePickerCoordinator.activeRequest?.dialog { place } else { nil }
    }

    func answerDialog(_ answer: Result<FyreFilePickerRequest.Answer, any Error>) {
        guard let request = engine.filePickerCoordinator.activeRequest else { return }
        engine.filePickerCoordinator.completeRequest(id: request.id, with: answer)
    }
}

extension FyreRouteResponse {
    static func file(
        _ content: String, type: String = "application/pdf", name: String = "invoice.pdf", isAttachment: Bool = false,
        ending: Ending = .complete
    ) -> FyreRouteResponse {
        FyreRouteResponse(
            contentType: type,
            headers: ["Content-Disposition": "\(isAttachment ? "attachment" : "inline"); filename=\"\(name)\""],
            body: Data(content.utf8),
            ending: ending
        )
    }
}

/// Whether the folder that belongs to this file alone is still there.
func hasFolder(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path) }
