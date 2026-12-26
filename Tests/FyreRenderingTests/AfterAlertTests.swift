#if !os(watchOS)
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import SwiftUI
import Synchronization
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// SwiftUI loses a sheet that an app opens while an alert still opens, and every later one, until the app starts again. And it loses an alert
/// that an app opens while a sheet still opens. A page does not know how far they are, so the client holds the second one back for this half second.
@MainActor
@Suite("What opens with an alert", .oneAtATime)
struct AfterAlertTests {
    /// What a page does with an alert and a sheet.
    enum Order: CaseIterable {
        /// It opens both in one commit, and closes the alert later.
        case both
        /// It opens the sheet one turn after the alert, and closes the alert later.
        case oneTurnLater
        /// It opens the sheet while the alert still opens, and closes the alert later.
        case whileItOpens
        /// While the alert still opens, it closes it and opens the sheet in one commit.
        case instead
        /// The same in two commits, one right after the other.
        case rightAfter
        /// It opens the sheet when the alert is fully there, and closes the alert after that.
        case whenItIsOpen

        static var here: [Self] {
            #if os(macOS)
            // Which one a Mac shows first is chance then. It loses neither of them.
            allCases.filter { $0 != .oneTurnLater }
            #else
            allCases
            #endif
        }
    }

    enum Kind: String, CaseIterable {
        case sheet, popover
        #if !os(macOS)
        case fullScreenCover
        #endif

        static var here: [Self] {
            #if os(tvOS)
            [.sheet, .fullScreenCover]
            #else
            allCases
            #endif
        }
    }

    @Test("What a page opens together with an alert is there when the alert has gone, and it also comes the next time", arguments: Kind.here, Order.here)
    func opens(kind: Kind, order: Order) async throws {
        let page = try await Page(kind)
        page.change(asks: true, open: order == .both ? true : nil)
        if order == .oneTurnLater {
            await Task.yield()
            page.change(open: true)
        }
        #if os(macOS)
        // A Mac shows them one after the other, and macOS 27 begins with the sheet.
        if kind == .sheet, order == .both {
            #expect(await waitUntil { page.isOpen || page.hasAlert })
            if page.isOpen {
                page.change(open: false)
                #expect(await waitUntil { page.hasAlert && !page.isOpen })
                page.change(open: true)
            }
        }
        #endif
        #expect(await waitUntil { page.hasAlert })
        switch order {
        case .both, .oneTurnLater:
            #expect(await waitUntil { page.isAtRest })
            page.change(asks: false)
        case .whileItOpens:
            page.change(open: true)
            #expect(await waitUntil { page.isAtRest })
            page.change(asks: false)
        case .instead:
            page.change(asks: false, open: true)
        case .rightAfter:
            page.change(asks: false)
            page.change(open: true)
        case .whenItIsOpen:
            #expect(await waitUntil { page.isAtRest })
            page.change(open: true)
            page.change(asks: false)
        }
        #if os(macOS)
        // There, an alert closes a popover, and SwiftUI tells the app. So the page has to hear it.
        let isClosed = kind == .popover && order == .both
        #else
        let isClosed = false
        #endif
        #expect(await waitUntil { page.isOpen != isClosed && !page.hasAlert && page.isAtRest })
        #expect(await waitUntil { page.hasHeardOfClose == isClosed })
        page.change(open: false)
        #expect(await waitUntil { !page.isOpen && page.isAtRest })
        page.change(open: true)
        #expect(await waitUntil { page.isOpen })
        await page.close()
    }

    #if !os(macOS)
    /// When a page asks for the alert.
    enum Moment: CaseIterable {
        /// The page arrives with both open.
        case fromTheStart
        /// Right after the other one, in the same turn of the main thread.
        case atOnce
        /// In the next turn. SwiftUI often hears of both together then.
        case oneTurnLater
        /// While UIKit shows the other one.
        case whileItOpens
    }

    @Test("An alert that a page opens while something else opens is there, and everything also comes the next time", arguments: Kind.here, Moment.allCases)
    func alertWhileOpening(kind: Kind, moment: Moment) async throws {
        let page = try await Page(kind, isOpen: moment == .fromTheStart)
        if moment != .fromTheStart { page.change(open: true) }
        await page.wait(for: moment)
        page.change(asks: true)
        #expect(await waitUntil { page.hasAlert })
        #expect(await waitUntil { page.isAtRest })
        page.change(asks: false)
        // If the alert was second, SwiftUI has closed the other one for it.
        let wasFirst = moment == .fromTheStart || moment == .atOnce
        #expect(await waitUntil { !page.hasAlert && page.isAtRest && (page.isOpen || !wasFirst) })
        page.change(open: false)
        #expect(await waitUntil { !page.isOpen && page.isAtRest })
        page.change(open: true)
        #expect(await waitUntil { page.isOpen && page.isAtRest })
        page.change(open: false)
        #expect(await waitUntil { !page.isOpen && page.isAtRest })
        page.change(asks: true)
        #expect(await waitUntil { page.hasAlert })
        await page.close()
    }

    /// A dialog of a script, and something that the page opens before it or after it.
    struct Script: CustomTestStringConvertible {
        let dialog: FyreDialogKind
        let isFirst: Bool
        let moment: Moment
        var testDescription: String { "\(dialog) \(isFirst ? "first" : "second"), \(moment)" }

        static let all = [false, true].flatMap { isFirst in
            [Moment.atOnce, .oneTurnLater, .whileItOpens].map { Script(dialog: .alert(message: "Sure?"), isFirst: isFirst, moment: $0) }
                + [.confirm(message: "Sure?"), .prompt(message: "Name?", defaultText: "Ada")].map { Script(dialog: $0, isFirst: isFirst, moment: .oneTurnLater) }
        }
    }

    /// Until the user has answered, the script waits. So a dialog that nobody sees would stop the page.
    @Test("A dialog of a script shows on what the page opens at nearly the same time", arguments: Kind.here, Script.all)
    func dialogWhileOpening(kind: Kind, script: Script) async throws {
        let page = try await Page(kind)
        func ask() { page.host.emitDialog(FyreDialogRequest(id: 1, tabID: page.session.id, kind: script.dialog)) }
        if script.isFirst { ask() } else { page.change(open: true) }
        await page.wait(for: script.moment)
        if script.isFirst { page.change(open: true) } else { ask() }
        let start = ContinuousClock.now
        var seen: [String] = [], looksAtNothing = 0
        let isRight = await waitUntil {
            let now = page.hasAlert ? page.isOpen ? "both" : "the dialog" : page.isOpen ? "only the \(kind)" : "nothing"
            if seen.last?.hasSuffix(now) != true { seen.append("after \(Int(start.duration(to: .now) / .milliseconds(1))) ms \(now)") }
            if now == "nothing", seen.count > 1 { looksAtNothing += 1 }
            return page.hasAlert && page.isOpen && page.isAtRest
        }
        // There are at least 5 ms between two looks.
        #expect(isRight && looksAtNothing < 100, "The user has seen \(seen.joined(separator: ", "))")
        #expect(page.session.activeDialog?.kind == script.dialog)
        page.session.respondToDialog(.accepted(text: nil))
        #expect(await waitUntil { !page.hasAlert && page.isAtRest })
        #expect(page.isOpen && page.session.activeDialog == nil)
        await page.close()
    }
    #endif

    @Test("What is open already stays when an alert opens in front of it")
    func alertInFront() async throws {
        let page = try await Page(.sheet)
        page.change(open: true)
        #expect(await waitUntil { page.isOpen && page.isAtRest })
        page.host.emitDialog(FyreDialogRequest(id: 1, tabID: page.session.id, kind: .alert(message: "Sure?")))
        #expect(await waitUntil { page.hasAlert && page.isAtRest })
        #expect(page.isOpen)
        page.session.respondToDialog(.accepted(text: nil))
        #expect(await waitUntil { !page.hasAlert && page.isAtRest })
        #expect(page.isOpen)
        await page.close()
    }
}

/// A page that can open an alert, and something else in front of itself.
@MainActor
private final class Page {
    let host = LocalVMLMockHost()
    let session: FyreTabSession
    private let engine: FyreEngine
    private let window: HostedWindow<FyreView>
    private let inside = Inside()
    private let heard = Heard()

    init(_ kind: AfterAlertTests.Kind, isOpen: Bool = false) async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView("Inside") { [inside] _ in InsideView(inside: inside).frame(width: 100, height: 100) }
        host.registerRoute("/", vml: """
        <VStack id="it" asks="\(isOpen)" open="\(isOpen)"
            style="alert('Question', isPresented: attr(asks), actions: :answers).\(kind.rawValue)(isPresented: attr(open), content: :content)">
            <Text>Page</Text><Button template="answers">OK</Button><Inside template="content" />
        </VStack>
        """)
        host.onInput { [heard] _, _, event in
            if case .customEvent(_, "dismiss", let detail?, _) = event { heard.closes.withLock { $0.append(detail) } }
        }
        engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/"))
        self.session = session
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 600, height: 600))
        #expect(await waitUntil { session.hasRenderedBody && self.window.hasAppeared })
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    #if !os(macOS)
    /// Waits after the page has opened something, until it is the moment for the next one.
    func wait(for moment: AfterAlertTests.Moment) async {
        switch moment {
        case .fromTheStart, .atOnce: break
        case .oneTurnLater: await Task.yield()
        case .whileItOpens: #expect(await waitUntil { !self.isAtRest })
        }
    }
    #endif

    /// All in one commit.
    func change(asks: Bool? = nil, open: Bool? = nil) {
        guard let node = session.store.root?.descendant(withID: "it") else { return }
        let values = [asks.map { ("asks", $0) }, open.map { ("open", $0) }].compactMap(\.self)
        host.emitOps(tabID: session.id, ops: values.map { .setAttribute(nodeID: node.id, name: $0.0, value: "\($0.1)") })
    }

    /// Whether the page has heard that something else than itself has closed what it opened, apart from the alert.
    var hasHeardOfClose: Bool { heard.closes.withLock { $0.contains { $0.contains("\"open\"") } } }

    #if os(macOS)
    /// While a popover closes, its content is still in a window, but nobody sees that any more.
    var isOpen: Bool { inside.view?.window?.isVisible == true }
    /// What has opened in front of the window. Only an alert is a panel.
    var hasAlert: Bool { sequence(first: window.window, next: \.attachedSheet).dropFirst().contains { $0 is NSPanel } }
    var isAtRest: Bool { true }
    #else
    var isOpen: Bool { inside.view?.window != nil }
    var hasAlert: Bool { controllers.contains { $0 is UIAlertController } }
    var isAtRest: Bool { !controllers.contains { $0.isBeingPresented || $0.isBeingDismissed } }
    private var controllers: [UIViewController] {
        window.window.rootViewController.map { Array(sequence(first: $0, next: \.presentedViewController)) } ?? []
    }
    #endif
}

/// What the page has heard.
private final class Heard: Sendable {
    let closes = Mutex<[String]>([])
}

/// Knows whether the content is on the screen. SwiftUI also says of a lost sheet that its content has appeared.
@MainActor
private final class Inside {
    #if os(macOS)
    weak var view: NSView?
    #else
    weak var view: UIView?
    #endif
}

#if os(macOS)
private struct InsideView: NSViewRepresentable {
    let inside: Inside
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        inside.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
#else
private struct InsideView: UIViewRepresentable {
    let inside: Inside
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        inside.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
#endif
#endif
