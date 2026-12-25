#if os(macOS)
import AppKit
import SwiftUI
import Synchronization
import Testing
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// What the user sees of a file from a server, and can do with it.
@Suite("Files in a window", .oneAtATime)
@MainActor
struct FileCardTests {
    /// A page with a file on its way, in a window.
    private static func window(of tab: FileTab) async -> HostedWindow<FyreView> {
        let window = HostedWindow(FyreView(session: tab.session), size: CGSize(width: 480, height: 320))
        #expect(await waitUntil { window.hasAppeared && tab.session.isMountedInFyreView })
        return window
    }

    private static func element(_ label: String, in elements: [AccessibilityElement]) -> AccessibilityElement? {
        elements.flatMap(\.all).first { $0.label?.contains(label) == true || $0.value?.contains(label) == true }
    }

    /// Presses a button of a card or of the page as soon as it is there.
    private static func press(_ label: String, in window: HostedWindow<FyreView>) async {
        let isThere = await waitUntil { element(label, in: window.accessibilityElements) != nil }
        #expect(isThere, "There is no \(label)")
        guard let button = element(label, in: window.accessibilityElements) else { return }
        _ = button.press()
    }

    @Test("A slow file shows its name and how much of it is there, and the page can still be used until the user cancels")
    func slowFile() async throws {
        let tab = try await FileTab(first: .vml("<Button>Buy</Button>"))
        let taps = Mutex(0)
        tab.host.onInput { _, _, event in
            if case .activate = event { taps.withLock { $0 += 1 } }
        }
        let window = await Self.window(of: tab)
        var answer = FyreRouteResponse.file("%PDF", ending: .moreFollows)
        answer.headers["Content-Length"] = "8"
        tab.load(answer)
        let file = try #require(await tab.file { $0.received == 4 })
        await tab.aSecondPasses()
        #expect(await waitUntil { Self.element("invoice.pdf", in: window.accessibilityElements) != nil })
        let amount = [4, 8].map { Int64($0).formatted(.byteCount(style: .file, spellsOutZero: false)) }
        #expect(Self.element(String(localized: .ofClient("\(amount[0]) of \(amount[1])")), in: window.accessibilityElements) != nil)

        await Self.press("Buy", in: window)
        #expect(await waitUntil { taps.withLock { $0 } == 1 })
        #expect(file.state == .loading)

        await Self.press("Cancel", in: window)
        #expect(await waitUntil { tab.files.isEmpty })
        #expect(await waitUntil { Self.element("invoice.pdf", in: window.accessibilityElements) == nil })
        window.close()
        await tab.close()
    }

    @Test("After a broken connection, the user can press a button to try again")
    func tryAgain() async throws {
        let tab = try await FileTab()
        let window = await Self.window(of: tab)
        tab.load(.file("%PDF", ending: .broken), .file("%PDF-1.7"))
        let file = try #require(await tab.file { $0.state == .brokenOff })
        await Self.press("Try Again", in: window)
        #expect(await waitUntil { file.state == .open })
        window.close()
        await tab.close()
    }

    @Test("A program that comes late waits, and the user saves it with a button")
    func saves() async throws {
        // Even if the test crashes, the next one removes this folder.
        let place = try #require(await FyreFileFolder.shared.place(for: "setup.exe"))
        var names: [String] = []
        let restorePanel = try answerPanels(with: [place]) { panel, _ in names.append(panel.nameFieldStringValue) }
        defer { restorePanel() }
        let tab = try await FileTab()
        let window = await Self.window(of: tab)
        tab.load(.file("MZ", type: "application/octet-stream", name: "setup.exe", ending: .moreFollows))
        let file = try #require(await tab.file { $0.received == 2 })
        tab.session.navigate(to: FileTab.next)
        #expect(await waitUntil { tab.session.navigation.activeURL == FileTab.next })
        #expect(await tab.send("MZ"))
        #expect(await waitUntil { file.state == .waiting })
        #expect(names.isEmpty)

        await Self.press("Save", in: window)
        #expect(await waitUntil { tab.files.isEmpty })
        #expect(names == ["setup.exe"])
        #expect(try String(contentsOf: place, encoding: .utf8) == "MZMZ")
        #expect(await waitUntil { file.place.map(hasFolder) == false })
        await FyreFileFolder.shared.remove(place)
        window.close()
        await tab.close()
    }

    @Test("From a sheet, the user can save a file, too")
    func savesFromSheet() async throws {
        let tab = try await FileTab()
        let window = await Self.window(of: tab)
        tab.host.loadVML("<Text>Export</Text>", into: tab.session.id, url: FileTab.next, presentationHint: .sheet)
        #expect(await waitUntil { window.window.attachedSheet != nil && tab.session.dialogHosts.count == 2 })

        var parents: [NSWindow] = []
        let restorePanel = try answerPanels(with: []) { parents.append($1) }
        defer { restorePanel() }
        tab.load(.file("a,b", type: "text/csv", name: "report.csv", isAttachment: true))
        #expect(await waitUntil { !parents.isEmpty && tab.files.isEmpty })
        #expect(parents == [window.window.attachedSheet].compactMap(\.self))
        window.close()
        await tab.close()
    }
}
#endif
