import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// What the client does with a file that a server has sent. `FyreTCKTests` checks which answers are files.
@Suite("Files from a server", .oneAtATime)
@MainActor
struct ServerFileTests {
    private struct Refusal: Error {}

    #if os(tvOS)
    @Test("An Apple TV says that it cannot open the file, and the server need not send it")
    func noPlaceForFiles() async throws {
        let tab = try await FileTab()
        tab.load(.file("%PDF", ending: .moreFollows))
        #expect(await waitUntil { tab.session.activeDialog != nil })
        guard case .alert(let message) = tab.session.activeDialog?.kind else { Issue.record("No alert"); return }
        #expect(message.contains("invoice.pdf"))
        #expect(await !tab.send("-1.7"))
        #expect(tab.files.isEmpty)
        await tab.close()
    }
    #else
    @Test("The file opens, and nothing of the page changes")
    func opens() async throws {
        let tab = try await FileTab()
        let page = tab.session.store.root
        tab.load(.file("%PDF-1.7"))
        let file = try #require(await tab.file { $0.state == .open })
        #expect(file.name.text == "invoice.pdf" && file.hasPreview && !file.isVisible)
        #expect(try String(contentsOf: #require(file.place), encoding: .utf8) == "%PDF-1.7")
        #expect(tab.session.store.root === page && tab.session.navigation.activeURL == FileTab.home)
        #expect(tab.session.lastNavigationFailure == nil)

        // The user closes the preview. Another app can still need the file.
        let place = try #require(file.place)
        tab.session.close(file)
        var isClosed = false
        file.perform { isClosed = true }
        #expect(await waitUntil { isClosed })
        #expect(tab.files.isEmpty && hasFolder(place))
        await tab.close()
    }

    // MARK: - Saving

    @Test("The user chooses a place for what the client must not open", arguments: [
        ("setup.exe", "application/octet-stream", "setup.exe"),
        ("page.html", "text/html", "page.html"),
        ("report", "text/html", "report.html"),
    ])
    func savesOnly(name: String, type: String, shownName: String) async throws {
        try await save(.file("Hello", type: type, name: name, isAttachment: true), as: shownName)
    }

    #if os(macOS)
    @Test("On a Mac, the user also chooses a place for an attachment, and for what the preview does not show", arguments: [
        ("invoice.pdf", "application/pdf", true),
        ("pictures.zip", "application/zip", false),
        ("strange", "application/octet-stream", false),
    ])
    func savesOnMac(name: String, type: String, isAttachment: Bool) async throws {
        try await save(.file("Hello", type: type, name: name, isAttachment: isAttachment), as: name)
    }
    #else
    @Test("The preview is enough for an attachment, because the user can save it from there")
    func previewsAttachment() async throws {
        let tab = try await FileTab()
        tab.load(.file("%PDF-1.7", isAttachment: true))
        #expect(await tab.file { $0.state == .open && $0.hasPreview } != nil)
        #expect(tab.fileToSave == nil)
        await tab.close()
    }
    #endif

    /// The user saves the file, and cancels the next time. In both cases, nothing stays with the client.
    private func save(_ answer: FyreRouteResponse, as name: String) async throws {
        let tab = try await FileTab()
        for choice in [FyreFilePickerRequest.Answer.files([FileTab.home]), .cancelled] {
            tab.load(answer)
            #expect(await waitUntil { tab.fileToSave != nil })
            let place = try #require(tab.fileToSave)
            #expect(place.lastPathComponent == name)
            #expect(try String(contentsOf: place, encoding: .utf8) == "Hello")
            tab.answerDialog(.success(choice))
            #expect(await waitUntil { tab.files.isEmpty && !hasFolder(place) })
        }
        await tab.close()
    }

    @Test("If the file cannot go where the user wants it, the user can choose another place")
    func anotherPlace() async throws {
        let tab = try await FileTab()
        tab.load(.file("Hello", type: "application/octet-stream", name: "setup.exe"))
        #expect(await waitUntil { tab.fileToSave != nil })
        let place = tab.fileToSave
        tab.answerDialog(.failure(Refusal()))
        let file = try #require(await tab.file { $0.state == .notMoved })
        #expect(file.isVisible && tab.fileToSave == nil)

        tab.session.open(file)
        #expect(await waitUntil { tab.fileToSave == place && !file.isVisible })
        await tab.close()
    }

    // MARK: - Loading

    @Test("After a second, the user sees how much of the file is there")
    func slowFile() async throws {
        let tab = try await FileTab()
        tab.load(.file("%PDF", ending: .moreFollows))
        let file = try #require(await tab.file { $0.received == 4 })
        #expect(file.state == .loading && !file.isVisible)
        await tab.aSecondPasses()
        #expect(await waitUntil { file.isVisible })
        #expect(await tab.send("-1", ending: .moreFollows))
        // The engine says it at most ten times a second.
        tab.host.advanceClock(by: .milliseconds(100))
        #expect(await waitUntil { file.received == 6 })
        #expect(file.isVisible)

        #expect(await tab.send(".7"))
        #expect(await waitUntil { file.state == .open && !file.isVisible })
        #expect(try String(contentsOf: #require(file.place), encoding: .utf8) == "%PDF-1.7")
        await tab.close()
    }

    @Test("When the user cancels the file, the connection ends, and nothing of it stays")
    func cancels() async throws {
        let tab = try await FileTab()
        tab.load(.file("%PDF", ending: .moreFollows))
        let file = try #require(await tab.file { $0.received == 4 })
        let place = try #require(file.place)
        tab.session.close(file)
        #expect(tab.files.isEmpty)
        #expect(await waitUntil { !hasFolder(place) })
        #expect(await !tab.send("-1.7"))
        await tab.close()
    }

    @Test("After a broken connection, the user can get the rest")
    func brokenConnection() async throws {
        let tab = try await FileTab()
        // Without an `ETag`, the engine does not go on by itself.
        tab.load(.file("%PDF", ending: .broken), .file("%PDF-1.7"))
        let file = try #require(await tab.file { $0.state == .brokenOff })
        #expect(file.isVisible)
        tab.session.tryAgain(file)
        #expect(await waitUntil { file.state == .open })
        #expect(try String(contentsOf: #require(file.place), encoding: .utf8) == "%PDF-1.7")

        // The user can also give up.
        tab.load(.file("%PDF", ending: .broken))
        let second = try #require(await tab.file(1) { $0.state == .brokenOff })
        let place = try #require(second.place)
        tab.session.close(second)
        #expect(await waitUntil { tab.files.count == 1 && !hasFolder(place) })
        await tab.close()
    }

    @Test("If the disk is full, the user hears that, and nothing opens")
    func fullDisk() async throws {
        let tab = try await FileTab()
        tab.host.setDiskSpace(4)
        tab.load(.file("%PDF-1.7"))
        let file = try #require(await tab.file { $0.state == .notWritten })
        #expect(file.isVisible)
        let place = try #require(file.place)
        tab.session.close(file)
        #expect(await waitUntil { !hasFolder(place) })
        await tab.close()
    }

    @Test("When the tab closes, its files go")
    func closedTab() async throws {
        let tab = try await FileTab()
        tab.load(.file("%PDF", ending: .moreFollows))
        let place = try #require(await tab.file { $0.received == 4 }?.place)
        await tab.engine.closeTab(tab.session)
        #expect(await waitUntil { !hasFolder(place) })
        #expect(await !tab.send("-1.7"))
        await tab.close()
    }

    // MARK: - Nothing Gets in the Way of the User

    #if os(iOS)
    private struct Page: View {
        let hasTabs: Bool
        let onChange: (CGFloat) -> Void

        var body: some View {
            if hasTabs {
                SwiftUI.TabView {
                    SwiftUI.Tab("One", systemImage: "star") { stack }
                    SwiftUI.Tab("Two", systemImage: "moon") { SwiftUI.Text("Two") }
                }
            } else {
                stack
            }
        }

        private var stack: some View {
            SwiftUI.NavigationStack {
                SwiftUI.Color.clear
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { onChange($0) }
                    .toolbar {
                        if !hasTabs { SwiftUI.ToolbarItem(placement: .bottomBar) { SwiftUI.Button("Below") {} } }
                    }
            }
        }
    }

    @Test("The client knows where a tab bar or a toolbar at the bottom begins, and puts nothing above it", arguments: [true, false])
    func barsAtTheBottom(hasTabs: Bool) async throws {
        var lowerEdge: CGFloat = 0
        let window = HostedWindow(Page(hasTabs: hasTabs) { lowerEdge = $0 }, size: CGSize(width: 390, height: 700))
        // An iPad has its tab bar at the top, unless the window is as narrow as an iPhone.
        window.window.traitOverrides.horizontalSizeClass = .compact
        #expect(await waitUntil { lowerEdge > 0 && lowerEdge < 660 })
        #expect(await waitUntil { abs(window.window.lowerEdgeOfPage - lowerEdge) < 1 })
        #expect(await waitUntilStill { lowerEdge } == lowerEdge)
        window.close()
    }
    #endif

    @Test("When the user has gone on to another page, the file waits for a tap")
    func userHasGoneOn() async throws {
        let tab = try await FileTab()
        tab.load(.file("%PDF", ending: .moreFollows))
        let file = try #require(await tab.file { $0.received == 4 })
        tab.session.navigate(to: FileTab.next)
        #expect(await waitUntil { tab.session.navigation.activeURL == FileTab.next })
        #expect(await tab.send("-1.7"))
        #expect(await waitUntil { file.state == .waiting && file.isVisible })
        tab.session.open(file)
        #expect(file.state == .open && !file.isVisible)
        await tab.close()
    }

    @Test("While nobody sees the tab, the file waits for a tap")
    func hiddenTab() async throws {
        let tab = try await FileTab()
        tab.session.noteFyreViewMounted(false)
        tab.load(.file("%PDF-1.7"))
        #expect(await tab.file { $0.state == .waiting && $0.isVisible } != nil)
        await tab.close()
    }

    @Test("While one file is open, the next one waits")
    func secondFile() async throws {
        let tab = try await FileTab()
        tab.load(.file("%PDF", name: "first.pdf", ending: .moreFollows))
        #expect(await tab.file { $0.received == 4 } != nil)
        tab.load(.file("%PDF-1.7", name: "second.pdf"))
        let second = try #require(await tab.file(1) { $0.state == .open })
        #expect(tab.files.map(\.name.text) == ["first.pdf", "second.pdf"])

        tab.load(.file("%PDF-1.7", name: "third.pdf"))
        let third = try #require(await tab.file(2) { $0.state == .waiting && $0.isVisible })
        tab.session.open(third)
        #expect(third.state == .open)
        // The second one has made room.
        #expect(!tab.files.contains { $0 === second })
        await tab.close()
    }

    @Test("A file from another website says so, and waits for a tap")
    func otherWebsite() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: FileTab.home)
        session.noteFyreViewMounted(true)
        host.emitFileOffer(FyreFileOffer(
            id: 1, tabID: session.id, url: URL(string: "https://bank.example/statement")!, name: "statement.pdf",
            mimeType: "application/pdf", size: 8, isAttachment: false, hasUserActivation: true
        ))
        #expect(await waitUntil { !host.recordedFileAnswers.isEmpty })
        let place = try #require(session.serverFiles.first?.place)
        #expect(host.recordedFileAnswers == [.respond(id: 1, destination: place)])
        try Data("%PDF-1.7".utf8).write(to: place)
        host.emitFileProgress(FyreFileProgress(id: 1, tabID: session.id, received: 8, state: .complete))
        #expect(await waitUntil { session.serverFiles.first?.state == .waiting })
        #expect(session.serverFiles.first?.otherSite == "bank.example")
        await engine.shutdown()
    }

    // MARK: - Without a Page

    @Test("When the user tries again and gets a file, the error from before goes")
    func oldError() async throws {
        let tab = try await FileTab()
        tab.load(FyreRouteResponse(status: 500), .file("%PDF-1.7"))
        #expect(await waitUntil { tab.session.lastNavigationError != nil })
        tab.session.retry()
        #expect(await tab.file { $0.state == .open } != nil)
        #expect(tab.session.lastNavigationError == nil && tab.session.connectionState == .connected)
        await tab.close()
    }

    @Test("If the first address leads to a file, an error screen is behind it")
    func noPageYet() async throws {
        let tab = try await FileTab(first: .file("%PDF-1.7"))
        #expect(await tab.file { $0.state == .open } != nil)
        #expect(tab.session.lastNavigationFailure != nil && !tab.session.hasRenderedBody)
        await tab.close()
    }

    @Test("A window that a script has opened for a file closes with it", arguments: [false, true])
    func windowOfScript(hasPage: Bool) async throws {
        let tab = try await FileTab(first: hasPage ? .vml("<Text>Home</Text>") : .file("%PDF-1.7"), isScriptClosable: true)
        if hasPage { tab.load(.file("%PDF-1.7")) }
        let file = try #require(await tab.file { $0.state == .open })
        #expect(!tab.session.isOver)
        tab.session.close(file)
        #expect(tab.session.isOver == !hasPage)
        if !hasPage { #expect(await waitUntil { tab.engine.session(for: tab.session.id) == nil }) }
        await tab.close()
    }

    // MARK: - The Mark

    @Test("A file has the mark for files from the internet before anybody gets it, or nobody gets it")
    func mark() async throws {
        let marked = Mutex<[[URL]]>([])
        FyreFileMark.action.withLock { $0 = { file, address in marked.withLock { $0.append([file, address]) } } }
        defer { FyreFileMark.action.withLock { $0 = { _, _ in } } }
        let tab = try await FileTab()
        tab.load(.file("%PDF-1.7"))
        let place = try #require(await tab.file { $0.state == .open }?.place)
        #expect(marked.withLock { $0 } == [[place, FileTab.report]])

        FyreFileMark.action.withLock { $0 = { _, _ in throw Refusal() } }
        tab.load(.file("%PDF-1.7"))
        #expect(await tab.file(1) { $0.state == .notWritten } != nil)
        await tab.close()
    }
    #endif

    // MARK: - What the App Decides

    @Test("The app can refuse a file")
    func appRefuses() async throws {
        var offers: [FyreFileOffer] = []
        let tab = try await FileTab(onFile: { offers.append($0); return .refuse })
        tab.load(.file("%PDF", ending: .moreFollows))
        #expect(await waitUntil { offers.count == 1 })
        #expect(offers.first?.name == "invoice.pdf" && offers.first?.mimeType == "application/pdf")
        #expect(await !tab.send("-1.7"))
        #expect(tab.files.isEmpty && tab.session.activeDialog == nil)
        await tab.close()
    }

    @Test("The app can take a file when all of it is there, and it goes afterwards")
    func appTakes() async throws {
        var taken: (place: URL, content: String?)?
        let tab = try await FileTab(onFile: { _ in
            .take { taken = ($0, try? String(contentsOf: $0, encoding: .utf8)) }
        })
        tab.load(.file("%PDF", ending: .moreFollows))
        #expect(await tab.file { $0.received == 4 } != nil)
        #expect(taken == nil)
        #expect(await tab.send("-1.7"))
        #expect(await waitUntil { taken != nil })
        let place = try #require(taken?.place)
        #expect(taken?.content == "%PDF-1.7" && place.lastPathComponent == "invoice.pdf")
        #expect(tab.files.isEmpty && tab.fileToSave == nil)
        #expect(await waitUntil { !hasFolder(place) })
        await tab.close()
    }

    @Test("Without a tap, no file comes, and the app hears why")
    func withoutTap() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: FileTab.home)
        var codes: [String] = []
        let observer = FyreDiagnostics.addObserver { codes.append($0.code) }
        defer { FyreDiagnostics.removeObserver(observer) }
        host.emitFileOffer(FyreFileOffer(
            id: 1, tabID: session.id, url: FileTab.report, name: "report.csv", mimeType: "text/csv", size: nil,
            isAttachment: true, hasUserActivation: false
        ))
        #expect(await waitUntil { !host.recordedFileAnswers.isEmpty })
        #expect(host.recordedFileAnswers == [.respond(id: 1, destination: nil)])
        #expect(codes == ["FYRE-NAV-004"])
        #expect(session.serverFiles.isEmpty)
        await engine.shutdown()
    }
}
