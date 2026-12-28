#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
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

    @Test("A control that talks to the system by itself is turned off", arguments: [
        "<PasteButton/>",
        "<PhotosPicker>Choose</PhotosPicker>",
        "<HelpLink destination=\"https://fyre.local/help\"/>",
        "<SettingsLink/>",
        "<RenameButton style=\"renameAction()\"/>",
        "<ShareLink item=\"Details\"/>",
        "<SignInWithAppleButton/>",
    ])
    func turnsOffSystemControls(control: String) async throws {
        let screen = try await Screen(.disconnected, showing: control)

        await screen.expectDropped()
        // The two others belong to the diagnostics. VoiceOver finds none of the page behind the screen.
        let buttons = screen.window.accessibilityElements.flatMap(\.all).filter { $0.role.hasPrefix("AXButton") }
        #expect(buttons.count == 3)
        #expect(buttons.filter { !$0.isEnabled }.map { $0.label != nil } == [true])
        await screen.close()
    }

    @Test("A modifier that talks to the system by itself does nothing", arguments: [
        "copyable(\"Details\")",
        "cuttable(\"Details\")",
        "draggable(\"Details\")",
        "dropDestination(action: dropped)",
        "exportableToServices(\"Details\")",
        "exportsItemProviders([.utf8PlainText], onExport: \"Details\")",
        "fileExporter(isPresented: attr(open), item: \"Details\")",
        "fileImporter(isPresented: attr(open), allowedContentTypes: [.plainText])",
        "fileMover(isPresented: attr(open))",
        "importableFromServices(action: imported)",
        "importsItemProviders([.png], onImport: imported)",
        "itemProvider(\"Details\")",
        "navigationDocument(URL(string: \"https://fyre.local/details\"))",
        "onCopyCommand(\"Details\", perform: copied)",
        "onCutCommand(\"Details\", perform: wasCut)",
        "onDrag(\"Details\")",
        "onDrop(of: [.plainText], perform: dropped)",
        "onPasteCommand(of: [.plainText], perform: pasted)",
        "pasteDestination(action: pasted)",
        "photosPicker(isPresented: attr(open), selection: attr(photo))",
        "userActivity(\"details\")",
    ])
    func dropsSystemModifiers(modifier: String) async throws {
        let screen = try await Screen(.disconnected, showing: "<Text open=\"false\" style='\(modifier)'>Offline</Text>")

        await screen.expectDropped()
        await screen.close()
    }

    @Test("SwiftUI never gets to see such a modifier on a screen, but does on a page")
    func runsNoSystemModifiers() async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerViewModifier(SystemModifier<ProbeModifier>.self)
        let text = "<Text style=\"probe()\">Offline</Text>"
        ProbeModifier.hasRun = false
        let screen = try await Screen(.disconnected, showing: text, registry: registry)
        await screen.expectDropped()
        #expect(!ProbeModifier.hasRun)
        await screen.close()

        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: text)
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let window = HostedWindow(FyreView(session: session), size: Screen.size)
        #expect(await waitUntil { ProbeModifier.hasRun })
        window.close()
        await engine.shutdown()
    }

    @Test("A page can use what a screen cannot")
    func keepsSystemModifiersOnPages() async throws {
        let style = "draggable(\"Details\")"
        let page = FyreSubtreeNode(id: 1, kind: .document, children: [
            FyreSubtreeNode(id: 2, kind: .element, tagName: "Text", attributes: ["style": style]),
            FyreSubtreeNode(id: 3, kind: .element, tagName: "ShareLink", attributes: ["item": "Details"]),
        ])
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: page)])
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))

        #expect(await waitUntil { window.accessibilityElements.flatMap(\.all).contains { $0.role.hasPrefix("AXButton") } })
        let buttons = window.accessibilityElements.flatMap(\.all).filter { $0.role.hasPrefix("AXButton") }
        #expect(buttons.map(\.isEnabled) == [true])
        #expect(!session.debugDiagnostics.contains { $0.code == "FYRE-EVT-002" })
        window.close()
        await engine.shutdown()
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

    @Test("VoiceOver does not reach the page behind a screen that covers all of it", arguments: [
        FyreLifecycleTemplateKind.connecting, .disconnected, .error,
    ], [("replace", false), ("overlay", true)])
    func hidesPageFromVoiceOver(kind: FyreLifecycleTemplateKind, form: (presentation: String, showsPage: Bool)) async throws {
        let page = FyreSubtreeNode(id: 2, kind: .element, tagName: "NavigationStack", children: [
            FyreSubtreeNode(id: 3, kind: .element, tagName: "List", children: [
                FyreSubtreeNode(id: 4, kind: .element, tagName: "Button", attributes: ["aria-label": "Pay"]),
                FyreSubtreeNode(id: 5, kind: .element, tagName: "TextField", attributes: ["aria-label": "Name"]),
            ]),
        ])
        let screen = try await Screen(kind, showing: "<Text>Details</Text>", presentation: form.presentation, above: page)
        func reaches(_ label: String) -> Bool {
            screen.window.accessibilityElements.flatMap(\.all).contains { $0.label == label || $0.value == label }
        }

        #expect(await waitUntil { reaches("Details") })
        #expect(reaches("Pay") == form.showsPage)
        #expect(reaches("Name") == form.showsPage)
        screen.connect()
        #expect(await waitUntil { !reaches("Details") && reaches("Pay") && reaches("Name") })
        await screen.close()
    }

    @Test("A tap does nothing before there is a tab either")
    func dropsTapsWithoutTab() async throws {
        let host = ProgrammaticMockHost()
        let templates = try FyreLifecycleTemplateSet(
            vml: "<VStack template=\"launch\"><Button>Details</Button></VStack>", host: host, registry: .standard()
        )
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

/// Stands in for a modifier that talks to the system.
private struct ProbeModifier: RuntimeViewModifier {
    static let baseName = "probe"
    @MainActor static var hasRun = false

    init(syntax: ModifierCall) throws {}

    func body(content: Content) -> some View {
        Self.hasRun = true
        return content.padding(1)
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

    static let buttons = FyreSubtreeNode(
        id: 2,
        kind: .element,
        tagName: "ZStack",
        attributes: ["style": "frame(maxWidth: .infinity, maxHeight: .infinity)"],
        children: (3...20).map { FyreSubtreeNode(id: $0, kind: .element, tagName: "Button") }
    )

    let window: HostedWindow<FyreView>
    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession

    init(
        _ kind: FyreLifecycleTemplateKind,
        showing content: String,
        presentation: String = "replace",
        above page: FyreSubtreeNode = Screen.buttons,
        registry: FyreElementRegistry = .standard()
    ) async throws {
        let template = "<VStack template=\"\(kind.rawValue)\" presentation=\"\(presentation)\">\(content)</VStack>"
        engine = FyreEngine(
            host: host,
            registry: registry,
            lifecycleTemplateStore: FyreLifecycleTemplateStore(
                bundledTemplates: try FyreLifecycleTemplateSet(vml: template, host: host, registry: registry),
                cacheDirectory: nil
            )
        )
        let session = try await engine.openTab()
        self.session = session

        let url = try #require(URL(string: "https://fyre.local/page"))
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
        // On macOS 26, a `<Link>` only hears a click a moment after it has appeared.
        _ = await waitUntilStill { window.hosting.frame }
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    /// Takes the screen away.
    func connect() {
        host.emitConnectionState(tabID: session.id, state: .connected)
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
