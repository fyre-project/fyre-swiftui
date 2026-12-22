#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// Uses offline, loading and error screens. The elements of the page below have the same numbers as theirs.
@MainActor
@Suite("Input on offline, loading and error screens", .oneAtATime)
struct LifecycleScreenInputTests {
    @Test("A tap leaves the page alone", arguments: [
        "<Button>Details</Button>",
        "<Toggle isOn=\"false\">Details</Toggle>",
        "<Link destination=\"/details\">Details</Link>",
    ], [.connecting, .disconnected, .error] as [FyreLifecycleTemplateKind])
    func dropsTaps(control: String, kind: FyreLifecycleTemplateKind) async throws {
        let screen = try await Screen(kind, showing: control)
        screen.window.click(content: CGRect(origin: .zero, size: Screen.size))

        await screen.expectDropped()
        await screen.close()
    }

    @Test("Typed text stays in its field", arguments: ["TextField", "SecureField", "TextEditor"])
    func keepsTypedText(control: String) async throws {
        let screen = try await Screen(.disconnected, showing: "<\(control)/>")
        screen.window.window.makeFirstResponder(screen.field)
        for key in "abc" { screen.window.press(KeyEquivalent(key)) }

        await screen.expectDropped()
        #expect(screen.text == "abc")
        await screen.close()
    }

    @Test("A custom event stays on the screen")
    func dropsCustomEvents() async throws {
        let screen = try await Screen(.disconnected, showing: "<Text style=\"onAppear(perform: shown)\">Offline</Text>")

        await screen.expectDropped()
        await screen.close()
    }

    // VoiceOver does not run here, so this looks at the connection through which it would move the focus.
    @Test("VoiceOver on the screen does not move the focus of the page")
    func separatesVoiceOverFocus() async throws {
        var isConnected: Bool?
        let registry = FyreElementRegistry.standard()
        registry.registerView("VoiceOverProbe") { _ in VoiceOverProbe { isConnected = $0 } }
        let screen = try await Screen(.disconnected, showing: "<VoiceOverProbe/>", registry: registry)

        #expect(await waitUntil { isConnected != nil })
        #expect(isConnected == false)
        await screen.close()
    }

    @Test("A tap does nothing before there is a tab either")
    func dropsTapsWithoutTab() async throws {
        let templates = try FyreLifecycleTemplateSet(vml: "<VStack template=\"launch\"><Button>Details</Button></VStack>")
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let view = FyreLifecycleTemplateView(
            template: try #require(templates[.launch]),
            engine: engine,
            hasRenderedBody: false,
            onAction: { _ in }
        )
        let window = HostedWindow(view, size: Screen.size)
        #expect(await waitUntil { window.hasAppeared })
        var codes: [String] = []
        let observer = FyreDiagnostics.addObserver { codes.append($0.code) }
        defer { FyreDiagnostics.removeObserver(observer) }
        window.click(content: CGRect(origin: .zero, size: Screen.size))

        #expect(await waitUntil { !codes.isEmpty })
        #expect(codes == ["FYRE-EVT-002"])
        #expect(host.recordedInputs == [])
        window.close()
        await engine.shutdown()
    }
}

private struct VoiceOverProbe: View {
    let report: (Bool) -> Void

    @Environment(\.fyreAccessibilityFocus) private var focus

    var body: some View {
        SwiftUI.Color.clear.onAppear { report(focus != nil) }
    }
}

/// A screen that covers a page in a window. The test plays the engine.
@MainActor
private final class Screen {
    static let size = CGSize(width: 300, height: 200)

    let window: HostedWindow<FyreView>
    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession

    init(
        _ kind: FyreLifecycleTemplateKind,
        showing content: String,
        registry: FyreElementRegistry = .standard()
    ) async throws {
        let template = "<VStack template=\"\(kind.rawValue)\" presentation=\"replace\">\(content)</VStack>"
        engine = FyreEngine(
            host: host,
            registry: registry,
            lifecycleTemplateStore: FyreLifecycleTemplateStore(
                bundledTemplates: try FyreLifecycleTemplateSet(vml: template),
                cacheDirectory: nil
            )
        )
        let session = try await engine.openTab()
        self.session = session

        let url = try #require(URL(string: "https://fyre.local/page"))
        let page = FyreSubtreeNode(
            id: 2,
            kind: .element,
            tagName: "ZStack",
            attributes: ["style": "frame(maxWidth: .infinity, maxHeight: .infinity)"],
            children: (3...20).map { FyreSubtreeNode(id: $0, kind: .element, tagName: "Button") }
        )
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [page]))
        ])
        host.emitNavigation(
            FyreNavigationEvent(tabID: session.id, kind: .committed, url: url, entryIndex: 0, entryKey: "page")
        )
        let state: FyreConnectionState = switch kind {
        case .disconnected: .disconnected(reason: nil)
        case .error: .error(FyreNavigationFailure(url: url, message: "Failed"))
        default: .connecting
        }
        host.emitConnectionState(tabID: session.id, state: state)
        #expect(await waitUntil { session.hasRenderedBody && session.connectionState == state })

        let window = HostedWindow(FyreView(session: session), size: Self.size)
        self.window = window
        #expect(await waitUntil { window.hasAppeared })
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    /// The `NSTextField` or `NSTextView` on the screen.
    var field: NSView? {
        var views = [window.hosting as NSView]
        while let view = views.popLast() {
            if view is NSTextField || view is NSTextView { return view }
            views += view.subviews
        }
        return nil
    }

    var text: String? {
        (field as? NSTextField)?.stringValue ?? (field as? NSTextView)?.string
    }

    /// Checks that the client says why it dropped something, and that the engine heard nothing.
    func expectDropped() async {
        #expect(await waitUntil { self.session.debugDiagnostics.contains { $0.code == "FYRE-EVT-002" } })
        let last = FyreInputEvent.customEvent(nodeID: 1, name: "last", detailJSON: nil)
        session.dispatchCustomEvent(1, name: "last")
        #expect(await waitUntil { self.host.recordedInputs.last?.event == last })
        #expect(host.recordedInputs.map(\.event) == [last])
        #expect(host.recordedNavigations == [])
    }
}
#endif
