import Foundation
import Observation
import SwiftUI
import Synchronization
#if os(macOS)
import AppKit
#endif
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

private final class EnvProbeRecorder: Sendable {
    private struct State: Sendable {
        var modifierNodeIDs: [FyreNodeID] = []
        var contextNodeIDs: [FyreNodeID] = []
        var enabledStates: [FyreNodeID: Bool] = [:]
    }

    private let state = Mutex(State())

    func recordModifier(nodeID: FyreNodeID?, contextNodeID: FyreNodeID?) {
        state.withLock { s in
            if let nodeID { s.modifierNodeIDs.append(nodeID) }
            if let contextNodeID { s.contextNodeIDs.append(contextNodeID) }
        }
    }

    func recordEnabled(nodeID: FyreNodeID, isEnabled: Bool) {
        state.withLock { $0.enabledStates[nodeID] = isEnabled }
    }

    var modifierNodeIDs: [FyreNodeID] { state.withLock { $0.modifierNodeIDs } }
    var contextNodeIDs: [FyreNodeID] { state.withLock { $0.contextNodeIDs } }
    var enabledStates: [FyreNodeID: Bool] { state.withLock { $0.enabledStates } }
}

@MainActor
private struct NodeEnvProbeModifier: RuntimeViewModifier {
    static var baseName: String { "nodeEnvProbe" }
    static var activeRecorder: EnvProbeRecorder?

    init(syntax: ModifierCall) throws {}

    func body(content: Content) -> some View {
        NodeEnvProbeBody(content: content)
    }
}

private struct NodeEnvProbeBody<Content: View>: View {
    let content: Content
    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(\.fyreContext) private var fyreContext

    var body: some View {
        let _ = NodeEnvProbeModifier.activeRecorder?.recordModifier(
            nodeID: node?.id,
            contextNodeID: fyreContext.node?.id
        )
        content.background(SwiftUI.Color.clear)
    }
}

private struct DisabledEnvProbeView: View {
    let node: FyreNode
    let recorder: EnvProbeRecorder
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let _ = recorder.recordEnabled(nodeID: node.id, isEnabled: isEnabled)
        SwiftUI.Text(verbatim: "Probe \(node.id)")
    }
}

@Observable
@MainActor
private final class FyreViewMountState {
    var isMounted: Bool = true
}

private struct FyreViewToggleHost: View {
    let mountState: FyreViewMountState
    let url: URL
    let engine: FyreEngine

    var body: some View {
        if mountState.isMounted {
            FyreView(url: url, engine: engine)
        } else {
            SwiftUI.EmptyView()
        }
    }
}

private final class SlowCreateTabHost: HostInFront, Sendable {
    private struct State: Sendable {
        var holdGate: CheckedContinuation<Void, Never>?
        var enteredGate: CheckedContinuation<Void, Never>?
        var isHolding: Bool = true
        var wasCancelled: Bool = false
        var closedTabs: [FyreTabID] = []
    }

    let inner = ProgrammaticMockHost()
    private let state = Mutex(State())

    var openTabs: [FyreTabID] { inner.openTabs }
    var closedTabs: [FyreTabID] { state.withLock { $0.closedTabs } }
    /// Whether the caller gave up while `createTab` was held.
    var wasCreateTabCancelled: Bool { state.withLock { $0.wasCancelled } }

    func waitUntilCreateTabEntered() async {
        let already = state.withLock { $0.holdGate != nil }
        if already { return }
        await withCheckedContinuation { cont in
            let resumeNow = state.withLock { s -> Bool in
                if s.holdGate != nil { return true }
                s.enteredGate = cont
                return false
            }
            if resumeNow { cont.resume() }
        }
    }

    func releaseCreateTab() {
        let cont = state.withLock { s -> CheckedContinuation<Void, Never>? in
            s.isHolding = false
            let c = s.holdGate
            s.holdGate = nil
            return c
        }
        cont?.resume()
    }

    func createTab(
        initialURL: URL?,
        profile: FyreClientProfile?,
        isScriptClosable: Bool,
        geometry: GeometrySnapshot
    ) async throws -> FyreTabID {
        let shouldHold = state.withLock { $0.isHolding }
        if shouldHold {
            await withTaskCancellationHandler {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    let (entered, releaseNow) = state.withLock { s -> (CheckedContinuation<Void, Never>?, Bool) in
                        if !s.isHolding { return (nil, true) }
                        s.holdGate = cont
                        let e = s.enteredGate
                        s.enteredGate = nil
                        return (e, false)
                    }
                    if releaseNow { cont.resume() } else { entered?.resume() }
                }
            } onCancel: {
                state.withLock { $0.wasCancelled = true }
            }
        }
        return try await inner.createTab(
            initialURL: initialURL, profile: profile, isScriptClosable: isScriptClosable, geometry: geometry
        )
    }

    func closeTab(_ tabID: FyreTabID, promptUnload: Bool) async {
        state.withLock { $0.closedTabs.append(tabID) }
        await inner.closeTab(tabID, promptUnload: promptUnload)
    }
}

private enum MockViewBuildError: Error, LocalizedError {
    case boom

    var errorDescription: String? {
        "Simulated view construction failure"
    }
}

@Suite("Browser-Grade Resiliency & Navigation Recovery Tests", .oneAtATime)
@MainActor
struct ResiliencyTests {

    // MARK: - Helpers

    /// A page of one text inside a navigation stack, as the client shows it after `path` pushes.
    private static func screen(_ text: String, title: String, path: [Int]) -> some View {
        let content = SwiftUI.VStack {
            SwiftUI.Text(text)
        }
        return SwiftUI.NavigationStack(path: .constant(path)) {
            content
                .navigationTitle(title)
                .navigationDestination(for: Int.self) { _ in
                    content.navigationTitle(title)
                }
        }
    }

    #if os(macOS)
    private struct Row: Identifiable {
        let id: String
    }

    private static var wideTable: some View {
        SwiftUI.Table([Row(id: "Row")]) {
            SwiftUI.TableColumnForEach(1...12, id: \.self) { column in
                SwiftUI.TableColumn("C\(column)") { row in
                    if column == 1 { SwiftUI.Text(row.id) }
                }
            }
        }
    }
    #endif

    private static func errorBanner(_ message: String) -> some View {
        SwiftUI.HStack(spacing: 10) {
            SwiftUI.Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            SwiftUI.Text(message)
                .font(.caption)
                .lineLimit(2)
            SwiftUI.Spacer(minLength: 8)
            SwiftUI.Button("Retry") {}
                .buttonStyle(.bordered)
                .controlSize(.small)
            SwiftUI.Button {} label: {
                SwiftUI.Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: SwiftUI.RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(radius: 4)
        .padding(.top, 10)
        .padding(.horizontal, 14)
    }

    // MARK: - 1. Detached Rendering (Zero Environment Objects)

    @Test("Views and presentation modifiers render safely when completely detached from FyreEngine and FyreTabSession")
    func detachedViewsAndModifiersRenderWithoutCrashing() async throws {
        var nextID: FyreNodeID = 1
        let vml = """
        <NavigationStack id="detached-nav">
            <Form>
                <Section>
                    <VStack spacing="8" style="padding(12).opacity(0.9)">
                        <Text style="font(.headline).bold()">Detached Heading</Text>
                        <Image systemName="star.fill" />
                        <Button id="detached-btn"><Text>Tap Me</Text></Button>
                        <TextField value="hello" prompt="Name" />
                        <SecureField value="secret" prompt="Password" />
                        <TextEditor value="notes" />
                        <Toggle isOn="true"><Text>Enabled</Text></Toggle>
                        <Slider value="50" min="0" max="100" />
                        <Stepper value="3" min="0" max="10"><Text>Steps</Text></Stepper>
                        <Picker selection="a"><Text tag="a">A</Text><Text tag="b">B</Text></Picker>
                        <DatePicker selection="2026-06-01T00:00:00Z"><Text>Date</Text></DatePicker>
                        <ColorPicker selection="#3366FF"><Text>Color</Text></ColorPicker>
                        <Table>
                            <TableColumn title="Col 1" />
                            <TableRow><Text>Row 1</Text></TableRow>
                        </Table>
                    </VStack>
                </Section>
            </Form>
        </NavigationStack>
        """
        let subtree = try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID)
        let detachedRoot = FyreNode(subtree: subtree)

        // Render NodeView directly with ZERO FyreEngine / FyreTabSession / ModifierParser in SwiftUI environment.
        // Without a registry, only the text of the page can be drawn.
        let texts = [
            "Detached Heading", "Tap Me", "Enabled", "Steps", "A", "B", "Date", "Color", "Row 1",
        ]
        var reports: [FyreDiagnosticEvent] = []
        FyreDiagnostics.onEvent = { reports.append($0) }
        await expectMatch(SwiftUI.VStack { NodeView(node: detachedRoot) }, size: CGSize(width: 500, height: 600)) {
            SwiftUI.VStack {
                SwiftUI.ForEach(texts, id: \.self) { SwiftUI.Text($0) }
            }
        }
        for element in ["<NavigationStack#", "<Table#"] {
            let isReported = await waitUntil {
                reports.contains { $0.code == "FYRE-ENV-001" && $0.nodeSummary?.hasPrefix(element) == true }
            }
            #expect(isReported, "\(element)")
        }

        // Also render each concrete view and presentation modifier directly with zero Fyre environment objects.
        let sampleNode = FyreNode(
            id: 999,
            kind: .element,
            tagName: "VStack",
            attributes: ["isPresented": "true", "style": "sheet(isPresented: attr(isPresented), content: modal).alert(\"Title\", isPresented: attr(isPresented), actions: actions, message: msg).popover(isPresented: attr(isPresented), content: pop)"]
        )
        let parsed = ModifierParser.parseStatic(sampleNode.style ?? "")
        let modified = SwiftUI.Text("Detached Modifier Target")
            .modifier(parsed.allAsViewModifiers)
        await expectMatch(modified, size: CGSize(width: 300, height: 200)) {
            SwiftUI.Text("Detached Modifier Target")
        }

        // ViewReference with no FyreNode in environment degrades safely to EmptyView.
        let viewRef = SwiftUI.VStack {
            ViewReference(reference: "missingSlot")
            SwiftUI.Text("Sibling still renders")
        }
        await expectMatch(viewRef, size: CGSize(width: 240, height: 80)) {
            SwiftUI.VStack {
                SwiftUI.Text("Sibling still renders")
            }
        }
    }

    // MARK: - 2. Central Throwing View Error Boundary

    @Test("Throwing view registered on FyreElementRegistry falls back to children and records diagnostic without affecting siblings")
    func throwingViewFallsBackGracefullyAndRecordsDiagnostic() async throws {
        let host = LocalVMLMockHost()
        let registry = FyreElementRegistry.standard()
        registry.registerView("ExplodingWidget") { _ -> SwiftUI.EmptyView in
            throw MockViewBuildError.boom
        }

        // Direct registry boundary test.
        let childText = FyreNode(id: 2, kind: .text, textValue: "Safe fallback content")
        let explodingNode = FyreNode(id: 1, kind: .element, tagName: "ExplodingWidget", children: [childText])
        var caughtError: (any Error)?
        let fallbackView = registry.renderView(for: explodingNode) { error in
            caughtError = error
        }
        #expect(fallbackView != nil)
        #expect(caughtError is MockViewBuildError)

        // End-to-end FyreView render with a throwing widget next to healthy siblings.
        let vml = """
        <VStack spacing="12" style="padding(16)">
            <ExplodingWidget id="bad-widget">
                <Text>Recovered Child Text</Text>
            </ExplodingWidget>
            <Button id="healthy-sibling">
                <Text>Still Works</Text>
            </Button>
        </VStack>
        """
        host.registerRoute("/resilient", vml: vml)

        let engine = FyreEngine(host: host, registry: registry)
        let url = try #require(URL(string: "https://fyre.local/resilient"))
        let session = try await engine.openTab(url: url)
        #expect(await waitUntil { session.store.root != nil } == true)

        let root = try #require(session.store.root)
        await expectMatch(NodeView(node: root).fyreSessionEnvironment(session), size: CGSize(width: 400, height: 300)) {
            SwiftUI.VStack(spacing: 12) {
                SwiftUI.Text("Recovered Child Text")
                SwiftUI.Button("Still Works") {}
            }
            .padding(16)
        }

        let recordedViewError = await waitUntil {
            session.debugDiagnostics.contains { $0.category == "view" && $0.message.contains("ExplodingWidget") }
        }
        #expect(recordedViewError == true)

        await engine.shutdown()
    }

    // MARK: - 3. Adversarial Markup, NaN, Inverted Ranges & Broken Modifiers

    #if os(macOS)
    // Elsewhere, the page never comes to rest, because its `ProgressView` turns.
    @Test("Adversarial NaN/inverted numeric attributes, empty/oversized Tables, and broken modifiers never crash SwiftUI")
    func adversarialMarkupAndBrokenModifiersDegradeGracefully() async throws {
        let host = LocalVMLMockHost()
        let adversarialVML = """
        <ScrollView>
            <VStack spacing="NaN" style="padding(-24).frame(width: NaN, minWidth: 500, maxWidth: 100).blur(radius: -50).shadow(radius: -10, x: NaN, y: inf).cornerRadius(-12).opacity(NaN).scaleEffect(NaN).aspectRatio(-3).totallyUnknownModifier(123).opacity(0.75)">
                <Slider value="NaN" min="100" max="0" step="-2" />
                <Stepper value="inf" min="10" max="2" step="0"><Text>Bad Stepper</Text></Stepper>
                <Gauge value="NaN" min="5" max="1"><Text>Bad Gauge</Text></Gauge>
                <ProgressView value="NaN" total="0" />
                <ProgressView value="-5" total="-10" />
                <DatePicker selection="not-a-date" min="2021-01-01T00:00:00Z" max="2020-01-01T00:00:00Z"><Text>Inverted Dates</Text></DatePicker>
                <Table />
                <Table>
                    <TableColumn title="C1" /><TableColumn title="C2" /><TableColumn title="C3" />
                    <TableColumn title="C4" /><TableColumn title="C5" /><TableColumn title="C6" />
                    <TableColumn title="C7" /><TableColumn title="C8" /><TableColumn title="C9" />
                    <TableColumn title="C10" /><TableColumn title="C11" /><TableColumn title="C12" />
                    <TableRow><Text>Row</Text></TableRow>
                </Table>
                <UnknownCustomTag foo="bar">
                    <Text style="bogusTextModifier(999).bold()">Still Visible Inside Unknown Tag</Text>
                </UnknownCustomTag>
            </VStack>
        </ScrollView>
        """
        host.registerRoute("/adversarial", vml: adversarialVML)

        let engine = FyreEngine(host: host, registry: .standard())
        let url = try #require(URL(string: "https://fyre.local/adversarial"))
        let session = try await engine.openTab(url: url)
        #expect(await waitUntil { session.store.root != nil } == true)

        // Verify valid modifiers survive alongside bad ones, and unresolved names are captured cleanly.
        let parsed = engine.modifierParser.parse("totallyUnknownModifier(123).opacity(0.75).blur(radius: -50)")
        #expect(parsed.unresolvedModifierNames == ["totallyUnknownModifier"])
        #expect(parsed.allAsViewModifiers.modifiers.count == 2)

        let root = try #require(session.store.root)
        // The date that cannot be read is moved into the inverted range, which is put the right way round.
        let startOfRange = try #require(ISO8601DateFormatter().date(from: "2021-01-01T00:00:00Z"))
        let endOfRange = try #require(ISO8601DateFormatter().date(from: "2020-01-01T00:00:00Z"))
        await expectMatch(NodeView(node: root).fyreSessionEnvironment(session), size: CGSize(width: 640, height: 800)) {
            SwiftUI.ScrollView {
                SwiftUI.VStack {
                    SwiftUI.Slider(value: .constant(0), in: 0...100)
                    SwiftUI.Stepper(label: { SwiftUI.Text("Bad Stepper") }, onIncrement: {}, onDecrement: nil)
                    SwiftUI.Gauge(value: 1, in: 1...5) {
                        SwiftUI.Text("Bad Gauge")
                    }
                    SwiftUI.ProgressView()
                    SwiftUI.ProgressView(value: 0, total: 1)
                    SwiftUI.DatePicker(selection: .constant(startOfRange), in: endOfRange...startOfRange) {
                        SwiftUI.Text("Inverted Dates")
                    }
                    // It draws nothing here, because a table has no height in a scroll view.
                    Self.wideTable
                    SwiftUI.Text("Still Visible Inside Unknown Tag").bold()
                }
                .padding(-24)
                .blur(radius: 0)
                .cornerRadius(0)
                .opacity(0.75)
            }
        }

        // The page's negative padding clips its end, so the unknown tag is drawn on its own too.
        var nodes = [root]
        var unknownTag: FyreNode?
        while let node = nodes.popLast() {
            if node.tagName == "UnknownCustomTag" { unknownTag = node }
            nodes += node.children
        }
        let unknownView = NodeView(node: try #require(unknownTag)).fyreSessionEnvironment(session)
        await expectMatch(unknownView, size: CGSize(width: 320, height: 80)) {
            SwiftUI.Text("Still Visible Inside Unknown Tag").bold()
        }

        let recordedModifierDiag = await waitUntil {
            session.debugDiagnostics.contains {
                $0.category == "modifier" && $0.message.contains("totallyUnknownModifier")
            }
        }
        #expect(recordedModifierDiag == true)

        await engine.shutdown()
    }
    #endif

    // MARK: - 4. Central Safe Attribute Extractors & FyreRenderContext.detached

    @Test("FyreNode safe attribute extractors reject NaN/infinity and normalize inverted ranges")
    func safeAttributeExtractorsValidateInputs() {
        let node = FyreNode(
            id: 1,
            kind: .element,
            tagName: "Slider",
            attributes: [
                "nanVal": "NaN",
                "infVal": "inf",
                "negVal": "-5.5",
                "zeroVal": "0",
                "goodVal": " 42.5 ",
                "min": "100",
                "max": "10",
                "overflowMin": "-1e308",
                "overflowMax": "1e308",
                "href": " /detail/1 ",
                "badURL": "   ",
            ]
        )

        #expect(node.finiteDouble(for: "nanVal") == nil)
        #expect(node.finiteDouble(for: "infVal") == nil)
        #expect(node.finiteDouble(for: "goodVal") == 42.5)
        #expect(node.finiteCGFloat(for: "goodVal") == 42.5)

        #expect(node.nonNegativeCGFloat(for: "negVal") == nil)
        #expect(node.nonNegativeCGFloat(for: "zeroVal") == 0)
        #expect(node.positiveDouble(for: "zeroVal") == nil)
        #expect(node.positiveDouble(for: "goodVal") == 42.5)

        #expect(node.clampedDouble(for: "goodVal", in: 0...10) == 10)
        #expect(node.clampedDouble(for: "nanVal", in: 0...10) == nil)

        // Inverted min=100, max=10 normalizes cleanly to 10...100.
        #expect(node.safeClosedRange(minAttribute: "min", maxAttribute: "max") == 10.0...100.0)
        // Infinite span (-1e308...1e308) falls back cleanly to default 0...1.
        #expect(node.safeClosedRange(minAttribute: "overflowMin", maxAttribute: "overflowMax", defaultMin: 0, defaultMax: 1) == 0.0...1.0)

        let base = URL(string: "https://fyre.local/root")
        #expect(node.safeURL(for: "href", relativeTo: base, context: .navigation)?.absoluteString == "https://fyre.local/detail/1")
        #expect(node.safeURL(for: "badURL", relativeTo: base, context: .navigation) == nil)
    }

    @Test("A length of a page ends at 100,000 points", arguments: [
        ("99999.5", 99_999.5), ("100001", 100_000), ("1e300", 100_000), ("-100001", -100_000), ("-1e300", -100_000)
    ])
    func limitsLengths(written: String, expected: CGFloat) {
        let node = FyreNode(id: 1, kind: .element, tagName: "Spacer", attributes: ["minLength": written])
        #expect(node.finiteCGFloat(for: "minLength") == expected)
        #expect(FyreNumberParsing.parseFiniteCGFloat(written) == expected)
        #expect(ModifierSyntaxParser.parseExpression(written).flatMap(CGFloat.init(syntax:)) == expected)
        if expected > 0 {
            #expect(node.nonNegativeCGFloat(for: "minLength") == expected)
            #expect(node.positiveCGFloat(for: "minLength") == expected)
            #expect(FyreNumberParsing.parseNonNegativeCGFloat(written) == expected)
            #expect(FyreNumberParsing.parseNonNegativeCGFloat(node: node, attribute: "minLength", session: nil) == expected)
        }
    }

    #if os(macOS)
    /// AppKit ends the app when a window gets larger than an `Int32` can say.
    @Test("A page cannot get too large for a window", arguments: [
        #"<Text style="frame(width: 1e300)">A</Text>"#,
        #"<Text style="frame(minHeight: 1e300)">A</Text>"#,
        #"<Text style="padding(1e300)">A</Text>"#,
        #"<HStack spacing="1e300"><Text>A</Text><Text>B</Text></HStack>"#,
        #"<HStack><Text>A</Text><Spacer minLength="1e300" /><Text>B</Text></HStack>"#,
    ])
    func limitsPageSize(vml: String) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: vml)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        #expect(await waitUntil { session.hasRenderedBody })

        let size = try fittingSize(of: session)
        #expect(max(size.width, size.height) > 90_000)
        #expect(max(size.width, size.height) < 210_000)
        await engine.shutdown()
    }

    @Test("An image with a tiny scale does not get too large for a window")
    func limitsImageSize() async throws {
        let pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
        let address = "data:image/png;base64,\(pixel)"
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: #"<AsyncImage url="\#(address)" scale="1e-300" />"#)
        let engine = FyreEngine(host: host)
        let page = "https://fyre.local/page"
        let session = try await engine.openTab(url: URL(string: page))
        #expect(await waitUntil { session.hasRenderedBody })
        _ = try await engine.imageLoader.loadImage(from: #require(URL(string: address)), for: .page(page, in: session.id, of: engine))

        #expect(try fittingSize(of: session).width == 100)
        await engine.shutdown()
    }

    /// Without a window, because that would get as large as the page.
    private func fittingSize(of session: FyreTabSession) throws -> CGSize {
        let root = try #require(session.store.root)
        return NSHostingView(rootView: NodeView(node: root).fyreSessionEnvironment(session)).fittingSize
    }
    #endif

    @Test("A colon behind the first part of a relative address does not end a scheme", arguments: [
        ("fonts/a.ttf?v=1:2", "https://fyre.local/fonts/a.ttf?v=1:2"),
        ("a.png#t=0:10", "https://fyre.local/a.png#t=0:10"),
        ("photos/12:30.png", "https://fyre.local/photos/12:30.png"),
        ("1javascript:alert(1)", "https://fyre.local/1javascript:alert(1)"),
        ("1x:y/a.png", "https://fyre.local/1x:y/a.png"),
    ])
    func colonsInRelativeAddresses(address: String, expected: String) {
        for context in [FyreNode.FyreURLContext.navigation, .link, .image, .font] {
            let url = FyreNode.sanitizedURL(
                from: address, relativeTo: URL(string: "https://fyre.local/root"), context: context
            )
            #expect(url?.absoluteString == expected)
        }
    }

    @Test("FyreRenderContext.detached safely no-ops all dispatch helpers")
    func detachedRenderContextSafelyNoOps() {
        let detached = FyreRenderContext.detached
        #expect(detached.isAttached == false)
        #expect(detached.session == nil)
        #expect(detached.engine == nil)
        #expect(detached.modifierParser == nil)
        #expect(detached.node == nil)

        // None of these should trap or crash.
        detached.activate(1)
        detached.editControl(1, state: .checked(true))
        detached.setFocus(1)
        detached.setHover(1, isHovering: true)
        detached.dispatchCustomEvent(1, name: "tap")
        detached.dispatchCustomEvent(1, name: "tap", detail: ["k": "v"])
        if let url = URL(string: "https://fyre.local/test") {
            detached.navigate(to: url)
        }
        detached.recordDiagnostic("Detached warning", category: "test")
    }

    // MARK: - 5. Non-Blocking Navigation Error Banner Recovery

    @Test("Failed navigation from an already-loaded screen keeps root interactive with a dismissible error banner")
    func failedNavigationKeepsExistingScreenInteractive() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/home", vml: """
        <VStack style="frame(maxWidth: .infinity, maxHeight: .infinity)"><Text>Home Screen</Text></VStack>
        """)

        let engine = FyreEngine(host: host, registry: .standard())
        let homeURL = try #require(URL(string: "https://fyre.local/home"))
        let missingURL = try #require(URL(string: "https://fyre.local/does-not-exist"))

        let session = try await engine.openTab(url: homeURL)
        #expect(await waitUntil { session.store.root != nil } == true)

        // Navigate to a broken/unregistered route.
        session.navigate(to: missingURL)
        #expect(await waitUntil { session.lastNavigationError != nil } == true)
        #expect(session.store.root != nil)

        // FyreView renders existing root plus the non-blocking top error banner.
        let errorMessage = try #require(session.lastNavigationError)
        // Without this, a debug build draws the diagnostics pill over the page.
        session.clearDiagnostics()
        await expectMatch(FyreView(session: session), size: CGSize(width: 500, height: 400)) {
            SwiftUI.VStack {
                SwiftUI.Text("Home Screen")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) { Self.errorBanner(errorMessage) }
        }

        // Dismissing clears the banner while keeping the loaded page alive.
        session.clearNavigationError()
        #expect(session.lastNavigationError == nil)
        #expect(session.store.root != nil)
        await expectMatch(FyreView(session: session), size: CGSize(width: 500, height: 400)) {
            SwiftUI.VStack {
                SwiftUI.Text("Home Screen")
            }
        }

        await engine.shutdown()
    }

    // MARK: - 6. Multi-Level NavigationStack Pop-to-Root Regression

    @Test("NavigationStack pushes Detail #1 -> Detail #2 and pops cleanly back to root on presentationHint: .popToRoot")
    func navigationStackPushAndPopToRoot() async throws {
        let host = LocalVMLMockHost()
        let rootVML = """
        <NavigationStack id="preview-nav">
            <VStack style='navigationTitle("Root")'><Text>Root Screen</Text></VStack>
        </NavigationStack>
        """
        let detail1VML = """
        <NavigationStack id="preview-nav">
            <VStack style='navigationTitle("Detail #1")'><Text>Detail Screen #1</Text></VStack>
        </NavigationStack>
        """
        let detail2VML = """
        <NavigationStack id="preview-nav">
            <VStack style='navigationTitle("Detail #2")'><Text>Detail Screen #2</Text></VStack>
        </NavigationStack>
        """
        host.registerRoute("/navigation", vml: rootVML)

        let engine = FyreEngine(host: host, registry: .standard())
        let rootURL = try #require(URL(string: "https://fyre.local/navigation"))
        let detail1URL = try #require(URL(string: "https://fyre.local/detail/1"))
        let detail2URL = try #require(URL(string: "https://fyre.local/detail/2"))

        let session = try await engine.openTab(url: rootURL)
        #expect(await waitUntil { session.store.root != nil } == true)
        #expect(session.navigation.path.isEmpty)

        // Depth 0 -> 1 (Detail #1)
        _ = host.loadVML(detail1VML, into: session.id, url: detail1URL, presentationHint: .push)
        #expect(await waitUntil { session.navigation.path.count == 1 } == true)
        await expectMatch(FyreView(session: session), size: CGSize(width: 700, height: 500)) {
            Self.screen("Detail Screen #1", title: "Detail #1", path: [1])
        }

        // Depth 1 -> 2 (Detail #2)
        _ = host.loadVML(detail2VML, into: session.id, url: detail2URL, presentationHint: .push)
        #expect(await waitUntil { session.navigation.path.count == 2 } == true)
        await expectMatch(FyreView(session: session), size: CGSize(width: 700, height: 500)) {
            Self.screen("Detail Screen #2", title: "Detail #2", path: [1, 2])
        }

        // Depth 2 -> 0 (Pop to Root)
        _ = host.loadVML(rootVML, into: session.id, url: rootURL, presentationHint: .popToRoot)
        #expect(await waitUntil { session.navigation.path.isEmpty && session.navigation.rootEntry?.url == rootURL } == true)
        #expect(session.store.root?.textContent.contains("Root Screen") == true)
        #if !os(tvOS)
        // There, the shadow of the sidebar is not always the same.
        let splitView = SwiftUI.NavigationSplitView {
            SwiftUI.Text("Sidebar")
        } detail: {
            FyreView(session: session)
        }
        await expectMatch(splitView, size: CGSize(width: 800, height: 500)) {
            SwiftUI.NavigationSplitView {
                SwiftUI.Text("Sidebar")
            } detail: {
                Self.screen("Root Screen", title: "Root", path: [])
            }
        }
        #endif

        await engine.shutdown()
    }

    #if os(macOS)
    @Test("Live macOS NSHostingView NavigationStack popToRoot actually clicks Pop to Root and returns UI to root")
    func liveMacOSNavigationStackPopToRoot() async throws {
        let host = LocalVMLMockHost()
        let rootVML = """
        <NavigationStack id="preview-nav" navigationTitle="Navigation &amp; Sheets">
            <Form style="formStyle(.grouped)">
                <Section>
                    <Text template="header">Push Stack</Text>
                    <Button id="btn-nav-detail-1" style="buttonStyle(.plain)">
                        <HStack spacing="12" style="padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)">
                            <Text>ROOT_MARKER</Text>
                        </HStack>
                    </Button>
                    <Button id="btn-nav-detail-2" style="buttonStyle(.plain)">
                        <HStack spacing="12" style="padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)">
                            <Text>Jump Detail 2</Text>
                        </HStack>
                    </Button>
                </Section>
            </Form>
        </NavigationStack>
        """
        let detail1VML = """
        <NavigationStack id="preview-nav" navigationTitle="Detail #1">
            <ScrollView style='navigationTitle("Detail #1")'>
                <VStack spacing="20" style="padding(32).frame(maxWidth: 560).frame(maxWidth: .infinity)">
                    <VStack spacing="12" style="padding(28).frame(maxWidth: .infinity).background(.background, in: .rect(cornerRadius: 16, style: .continuous)).shadow(color: Color(white: 0, opacity: 0.08), radius: 14, x: 0, y: 4)">
                        <Text style="font(.title2).bold()">DETAIL1_MARKER</Text>
                        <HStack spacing="12" style="padding(.top, 8)">
                            <Button id="btn-nav-detail-2" style="buttonStyle(.borderedProminent).controlSize(.large)">
                                <Text>Push Detail #2</Text>
                            </Button>
                        </HStack>
                    </VStack>
                </VStack>
            </ScrollView>
        </NavigationStack>
        """
        let detail2VML = """
        <NavigationStack id="preview-nav" navigationTitle="Detail #2">
            <ScrollView style='navigationTitle("Detail #2")'>
                <VStack spacing="20" style="padding(32).frame(maxWidth: 560).frame(maxWidth: .infinity)">
                    <VStack spacing="12" style="padding(28).frame(maxWidth: .infinity).background(.background, in: .rect(cornerRadius: 16, style: .continuous)).shadow(color: Color(white: 0, opacity: 0.08), radius: 14, x: 0, y: 4)">
                        <Text style="font(.title2).bold()">DETAIL2_MARKER</Text>
                        <HStack spacing="12" style="padding(.top, 8)">
                            <Button id="btn-nav-back" style="buttonStyle(.bordered).controlSize(.large)">
                                <Text>Back to Detail #1</Text>
                            </Button>
                            <Button id="btn-nav-pop-root" style="buttonStyle(.borderedProminent).controlSize(.large)">
                                <Text>Pop to Root</Text>
                            </Button>
                        </HStack>
                    </VStack>
                </VStack>
            </ScrollView>
        </NavigationStack>
        """

        let rootURL = try #require(URL(string: "https://fyre.local/navigation"))
        let detail1URL = try #require(URL(string: "https://fyre.local/detail/1"))
        let detail2URL = try #require(URL(string: "https://fyre.local/detail/2"))

        host.registerRoute("/navigation", vml: rootVML)
        let engine = FyreEngine(host: host, registry: .standard())

        let activatedIDs = Mutex<[String]>([])
        host.onInput { localHost, tabID, event in
            guard case .activate(let nodeID) = event,
                  let root = localHost.currentRoot(for: tabID)
            else { return }
            func find(_ id: FyreNodeID, in n: FyreSubtreeNode) -> FyreSubtreeNode? {
                if n.id == id { return n }
                for c in n.children { if let m = find(id, in: c) { return m } }
                return nil
            }
            guard let el = find(nodeID, in: root), let elID = el.attributes["id"] else { return }
            activatedIDs.withLock { $0.append(elID) }
            switch elID {
            case "btn-nav-detail-1":
                _ = localHost.loadVML(detail1VML, into: tabID, url: detail1URL, presentationHint: .push)
            case "btn-nav-detail-2":
                _ = localHost.loadVML(detail2VML, into: tabID, url: detail2URL, presentationHint: .push)
            case "btn-nav-pop-root":
                _ = localHost.loadVML(rootVML, into: tabID, url: rootURL, presentationHint: .popToRoot)
            default:
                break
            }
        }

        let session = try await engine.openTab(url: rootURL)
        #expect(await waitUntil { session.store.root != nil } == true)

        @MainActor
        func liveRenderedTexts() -> [String] {
            guard let root = session.store.root else { return [] }
            var result: [String] = []
            @MainActor
            func walk(_ n: FyreNode) {
                if n.tagName == "Text", n.lastReportedIsRendered {
                    result.append(n.textContent)
                }
                for c in n.children { walk(c) }
            }
            walk(root)
            return result
        }

        @MainActor
        func findLiveElementID(_ elementID: String) -> FyreNodeID? {
            guard let root = session.store.root else { return nil }
            @MainActor
            func walk(_ n: FyreNode) -> FyreNodeID? {
                if n.kind == .element && n.attributeValue(for: "id") == elementID { return n.id }
                for c in n.children { if let m = walk(c) { return m } }
                return nil
            }
            return walk(root)
        }

        struct FixedPreviewShell: View {
            let session: FyreTabSession
            @State var showInspector = false
            var body: some View {
                SwiftUI.NavigationSplitView {
                    SwiftUI.List {
                        SwiftUI.Text("Navigation & Sheets")
                    }
                    .listStyle(.sidebar)
                    .navigationTitle("Fyre")
                } detail: {
                    SwiftUI.VStack(spacing: 0) {
                        FyreView(session: session)
                            .id(session.id)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(SwiftUI.Color(nsColor: .windowBackgroundColor))
                        SwiftUI.Divider()
                        SwiftUI.Text("Status: \(session.navigation.path.count)")
                            .padding(6)
                    }
                    .navigationTitle("Navigation & Sheets")
                    .navigationSubtitle(session.navigation.path.last?.url.path ?? "/navigation")
                    .toolbar {
                        SwiftUI.ToolbarItem(placement: .automatic) {
                            if session.navigation.path.count > 0 {
                                SwiftUI.Button("Back") {
                                    session.goBack()
                                }
                            }
                        }
                        SwiftUI.ToolbarItem(placement: .automatic) {
                            SwiftUI.Button("Inspector") {
                                showInspector.toggle()
                            }
                        }
                    }
                }
                .inspector(isPresented: $showInspector) {
                    SwiftUI.Text("Inspector")
                }
            }
        }

        let window = HostedWindow(
            FixedPreviewShell(session: session)
                .environment(engine)
                .environment(engine.modifierParser)
                .frame(width: 1120, height: 760),
            size: CGSize(width: 1120, height: 760)
        )
        defer { window.close() }
        #expect(await waitUntil { liveRenderedTexts().contains("ROOT_MARKER") })

        // Depth 0 -> 1 -> 2
        let btn1ID = try #require(findLiveElementID("btn-nav-detail-1"))
        session.activate(btn1ID)
        #expect(await waitUntil { liveRenderedTexts().contains("DETAIL1_MARKER") })
        #expect(session.navigation.path.count == 1)

        let btn2ID = try #require(findLiveElementID("btn-nav-detail-2"))
        session.activate(btn2ID)
        #expect(await waitUntil { liveRenderedTexts().contains("DETAIL2_MARKER") })
        #expect(session.navigation.path.count == 2)

        // Real mouse click on Pop to Root!
        let popID = try #require(findLiveElementID("btn-nav-pop-root"))
        #expect(await window.click(popID, in: session))

        #expect(await waitUntil { liveRenderedTexts().contains("ROOT_MARKER") })
        #expect(activatedIDs.withLock { $0 } == ["btn-nav-detail-1", "btn-nav-detail-2", "btn-nav-pop-root"])
        #expect(session.navigation.path.isEmpty)

        // Also test jumping directly from Root -> Detail #2 -> Pop to Root (depth 1 -> 0).
        let direct2ID = try #require(findLiveElementID("btn-nav-detail-2"))
        session.activate(direct2ID)
        #expect(await waitUntil { liveRenderedTexts().contains("DETAIL2_MARKER") })
        #expect(session.navigation.path.count == 1)

        let popID2 = try #require(findLiveElementID("btn-nav-pop-root"))
        session.activate(popID2)
        #expect(await waitUntil { liveRenderedTexts().contains("ROOT_MARKER") })
        #expect(session.navigation.path.isEmpty)

        await engine.shutdown()
    }

    @Test("Live macOS NSHostingView sheet presentation from Root and Detail #1")
    func liveMacOSSheetPresentation() async throws {
        let host = LocalVMLMockHost()
        let rootVML = """
        <NavigationStack id="preview-nav" navigationTitle="Navigation &amp; Sheets">
            <Form style="formStyle(.grouped)">
                <Section>
                    <Button id="btn-nav-detail-1" style="buttonStyle(.plain)">
                        <HStack><Text>Detail Screen #1</Text></HStack>
                    </Button>
                    <Button id="btn-nav-sheet" style="buttonStyle(.plain)">
                        <HStack><Text>Present Native Sheet</Text></HStack>
                    </Button>
                </Section>
            </Form>
        </NavigationStack>
        """
        let detail1VML = """
        <NavigationStack id="preview-nav" navigationTitle="Detail #1">
            <ScrollView style='navigationTitle("Detail #1")'>
                <VStack spacing="20" style="padding(32).frame(maxWidth: 560).frame(maxWidth: .infinity)">
                    <VStack spacing="12" style="padding(28).frame(maxWidth: .infinity).background(.background, in: .rect(cornerRadius: 16, style: .continuous)).shadow(color: Color(white: 0, opacity: 0.08), radius: 14, x: 0, y: 4)">
                        <Text style="font(.title2).bold()">Detail Screen #1</Text>
                        <HStack spacing="12" style="padding(.top, 8)">
                            <Button id="btn-nav-detail-2" style="buttonStyle(.borderedProminent).controlSize(.large)">
                                <Label systemImage="arrow.right.circle"><Text>Push Detail #2</Text></Label>
                            </Button>
                            <Button id="btn-nav-sheet" style="buttonStyle(.bordered).controlSize(.large)">
                                <Text>Open Sheet</Text>
                            </Button>
                        </HStack>
                    </VStack>
                </VStack>
            </ScrollView>
        </NavigationStack>
        """
        let sheetVML = """
        <NavigationStack id="preview-nav" navigationTitle="Modal Sheet">
            <VStack spacing="16" style='padding(32).frame(minWidth: 380).navigationTitle("Modal Sheet")'>
                <Text style="font(.title2).bold()">SHEET_MARKER</Text>
                <Button id="btn-nav-dismiss-sheet" style="buttonStyle(.borderedProminent).controlSize(.large)">
                    <Text>Dismiss</Text>
                </Button>
            </VStack>
        </NavigationStack>
        """

        let rootURL = try #require(URL(string: "https://fyre.local/navigation"))
        let detail1URL = try #require(URL(string: "https://fyre.local/detail/1"))
        let sheetURL = try #require(URL(string: "https://fyre.local/navigation/sheet"))

        host.registerRoute("/navigation", vml: rootVML)
        let engine = FyreEngine(host: host, registry: .standard())

        let activatedIDs = Mutex<[String]>([])
        host.onInput { localHost, tabID, event in
            guard case .activate(let nodeID) = event,
                  let root = localHost.currentRoot(for: tabID)
            else { return }
            func find(_ id: FyreNodeID, in n: FyreSubtreeNode) -> FyreSubtreeNode? {
                if n.id == id { return n }
                for c in n.children { if let m = find(id, in: c) { return m } }
                return nil
            }
            guard let el = find(nodeID, in: root), let elID = el.attributes["id"] else { return }
            activatedIDs.withLock { $0.append(elID) }
            switch elID {
            case "btn-nav-detail-1":
                _ = localHost.loadVML(detail1VML, into: tabID, url: detail1URL, presentationHint: .push)
            case "btn-nav-sheet":
                _ = localHost.loadVML(sheetVML, into: tabID, url: sheetURL, presentationHint: .sheet)
            case "btn-nav-dismiss-sheet":
                Task { await localHost.goBack(tabID: tabID) }
            default:
                break
            }
        }

        let session = try await engine.openTab(url: rootURL)
        #expect(await waitUntil { session.store.root != nil } == true)

        @MainActor
        func findLiveElementID(_ elementID: String) -> FyreNodeID? {
            guard let root = session.store.root else { return nil }
            @MainActor
            func walk(_ n: FyreNode) -> FyreNodeID? {
                if n.kind == .element && n.attributeValue(for: "id") == elementID { return n.id }
                for c in n.children { if let m = walk(c) { return m } }
                return nil
            }
            return walk(root)
        }
        @MainActor
        func liveRenderedTexts() -> [String] {
            guard let root = session.store.root else { return [] }
            var result: [String] = []
            @MainActor
            func walk(_ n: FyreNode) {
                if n.tagName == "Text", n.lastReportedIsRendered {
                    result.append(n.textContent)
                }
                for c in n.children { walk(c) }
            }
            walk(root)
            return result
        }

        struct Shell: View {
            let session: FyreTabSession
            @State var showInspector = false
            var body: some View {
                SwiftUI.NavigationSplitView {
                    SwiftUI.List { SwiftUI.Text("Nav") }.listStyle(.sidebar)
                } detail: {
                    SwiftUI.VStack(spacing: 0) {
                        FyreView(session: session).id(session.id)
                        SwiftUI.Divider()
                        SwiftUI.Text("Status: \(session.navigation.path.count)")
                    }
                    .navigationTitle("Nav")
                    .navigationSubtitle(session.navigation.path.last?.url.path ?? "/navigation")
                }
                .inspector(isPresented: $showInspector) { SwiftUI.Text("Inspector") }
            }
        }

        let window = HostedWindow(
            Shell(session: session)
                .environment(engine)
                .environment(engine.modifierParser)
                .frame(width: 1120, height: 760),
            size: CGSize(width: 1120, height: 760)
        )
        defer { window.close() }
        #expect(await waitUntil { liveRenderedTexts().contains("Present Native Sheet") })

        // 1. Push Detail #1 FIRST and click "Open Sheet" with a REAL mouse click!
        let d1Btn = try #require(findLiveElementID("btn-nav-detail-1"))
        session.activate(d1Btn)
        #expect(await waitUntil { liveRenderedTexts().contains("Open Sheet") })
        #expect(session.navigation.path.count == 1)

        let d1SheetBtn = try #require(findLiveElementID("btn-nav-sheet"))
        #expect(await window.click(d1SheetBtn, in: session))

        #expect(await waitUntil { window.window.sheets.count == 1 && liveRenderedTexts().contains("SHEET_MARKER") })
        #expect(!session.navigation.modals.isEmpty)

        // 2. Dismiss sheet from Detail #1 -> Detail #1 returns live and interactive!
        let dismissID = try #require(findLiveElementID("btn-nav-dismiss-sheet"))
        session.activate(dismissID)
        #expect(await waitUntil { window.window.sheets.isEmpty && liveRenderedTexts().contains("Open Sheet") })
        #expect(session.navigation.modals.isEmpty)
        #expect(session.navigation.path.count == 1)

        // 3. Pop back to Root and open Sheet from Root -> also opens cleanly!
        _ = host.loadVML(rootVML, into: session.id, url: rootURL, presentationHint: .popToRoot)
        #expect(await waitUntil { liveRenderedTexts().contains("Present Native Sheet") })
        #expect(session.navigation.path.isEmpty)

        let rootSheetBtn = try #require(findLiveElementID("btn-nav-sheet"))
        session.activate(rootSheetBtn)
        #expect(await waitUntil { window.window.sheets.count == 1 && liveRenderedTexts().contains("SHEET_MARKER") })
        #expect(!session.navigation.modals.isEmpty)

        await engine.shutdown()
    }
    #endif
}

@Suite("FyreDiagnostics & Presentation Watchdog Tests", .oneAtATime)
@MainActor
struct FyreDiagnosticsTests {

    @Test("Emits actionable FYRE-TAG-002 casing suggestion and FYRE-TAG-001 for unknown tags")
    func unknownAndMiscasedTagsEmitActionableDiagnostics() async throws {
        var events: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { event in
            let isOwnedNode = event.nodeSummary?.contains("bad-case") == true
                || event.nodeSummary?.contains("bad-tag") == true
                || event.message.contains("vstack")
                || event.message.contains("NonExistentWidget")
            if isOwnedNode {
                events.append(event)
            }
        }
        defer {
            FyreDiagnostics.removeObserver(token)
        }

        let host = LocalVMLMockHost()
        host.registerRoute("/diag-tags", vml: """
        <VStack>
            <vstack id="bad-case"><Text>Oops lowercase</Text></vstack>
            <NonExistentWidget id="bad-tag"><Text>Unknown</Text></NonExistentWidget>
        </VStack>
        """)
        let engine = FyreEngine(host: host, registry: .standard())
        let url = try #require(URL(string: "https://fyre.local/diag-tags"))
        let session = try await engine.openTab(url: url)
        #expect(await waitUntil { session.store.root != nil } == true)

        let root = try #require(session.store.root)
        await expectMatch(NodeView(node: root).fyreSessionEnvironment(session), size: CGSize(width: 400, height: 300)) {
            SwiftUI.VStack {
                SwiftUI.Text("Oops lowercase")
                SwiftUI.Text("Unknown")
            }
        }

        #expect(await waitUntil {
            events.contains { $0.code == "FYRE-TAG-002" && $0.message.contains("vstack") }
                && events.contains { $0.code == "FYRE-TAG-001" && $0.message.contains("NonExistentWidget") }
        } == true)

        let caseEvent = try #require(events.first { $0.code == "FYRE-TAG-002" && $0.message.contains("vstack") })
        #expect(caseEvent.message.contains("Did you mean '<VStack>'?"))
        #expect(caseEvent.nodeSummary?.contains("bad-case") == true)

        let unknownEvent = try #require(events.first { $0.code == "FYRE-TAG-001" && $0.message.contains("NonExistentWidget") })
        #expect(unknownEvent.message.contains("NonExistentWidget"))
        #expect(unknownEvent.hint?.contains("registerView") == true)

        await engine.shutdown()
    }

    @Test("Distinguishes unknown modifiers (FYRE-MOD-001), bad arguments (FYRE-MOD-002), and modifiers of other elements (FYRE-MOD-003)")
    func modifierResolutionDiagnosticsCoverUnknownBadArgsAndOtherElements() async throws {
        var events: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { event in
            let isOwned = event.nodeSummary?.contains("t1") == true
                || event.nodeSummary?.contains("img1") == true
                || event.message.contains("madeUpModifier")
                || event.message.contains("notAnArg")
                || event.message.contains("trim")
            if isOwned {
                events.append(event)
            }
        }
        defer {
            FyreDiagnostics.removeObserver(token)
        }

        let host = LocalVMLMockHost()
        host.registerRoute("/diag-mods", vml: """
        <VStack>
            <Text id="t1" style="madeUpModifier(42).opacity(notAnArg: true).bold()">Hello</Text>
            <Image id="img1" systemName="star" style="padding(8).trim(from: 0, to: 0.5)" />
        </VStack>
        """)
        let engine = FyreEngine(host: host, registry: .standard())
        let url = try #require(URL(string: "https://fyre.local/diag-mods"))
        let session = try await engine.openTab(url: url)
        #expect(await waitUntil { session.store.root != nil } == true)

        let root = try #require(session.store.root)
        await expectMatch(NodeView(node: root).fyreSessionEnvironment(session), size: CGSize(width: 400, height: 300)) {
            SwiftUI.VStack {
                SwiftUI.Text("Hello").bold()
                SwiftUI.Image(systemName: "star").padding(8)
            }
        }

        #expect(await waitUntil {
            events.contains { $0.code == "FYRE-MOD-001" && $0.message.contains("madeUpModifier") }
                && events.contains { $0.code == "FYRE-MOD-002" && $0.message.contains("opacity") }
                && events.contains { $0.code == "FYRE-MOD-003" && $0.message.contains("trim") }
        } == true)

        await engine.shutdown()
    }

    @Test("Malformed attributes (FYRE-ATTR-001), missing slots (FYRE-TAG-003), and detached contexts (FYRE-ENV-001) emit diagnostics with deduplication")
    func attributeSlotDetachedAndDeduplicationDiagnostics() async {
        var events: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { event in
            let isOwned = event.nodeSummary?.contains("#77") == true
                || event.message.contains("missingHeader")
                || event.message.contains("(77")
                || event.message.contains("https://fyre.local/detached")
            if isOwned {
                events.append(event)
            }
        }
        defer {
            FyreDiagnostics.removeObserver(token)
        }

        let node = FyreNode(
            id: 77,
            kind: .element,
            tagName: "Slider",
            attributes: ["value": "NaN", "spacing": "-8", "min": "100", "max": "10", "hex": "0x1p10"]
        )
        #expect(node.finiteDouble(for: "value") == nil)
        #expect(node.finiteDouble(for: "value") == nil) // duplicate — must dedupe!
        #expect(node.finiteDouble(for: "hex") == nil) // C99 hex float rejected!
        #expect(node.nonNegativeCGFloat(for: "spacing") == nil)
        _ = node.safeClosedRange(minAttribute: "min", maxAttribute: "max")
        // Sanitized invalid defaultMin / defaultMax never traps.
        #expect(
            node.safeClosedRange(
                minAttribute: "missingMin",
                maxAttribute: "missingMax",
                defaultMin: .nan,
                defaultMax: .infinity
            ) == 0.0...1.0
        )

        #expect(await waitUntil {
            events.contains { $0.code == "FYRE-ATTR-001" && $0.message.contains("value=\"NaN\"") }
                && events.contains { $0.code == "FYRE-ATTR-001" && $0.message.contains("hex=\"0x1p10\"") }
                && events.contains { $0.code == "FYRE-ATTR-001" && $0.message.contains("negative") }
                && events.contains { $0.code == "FYRE-ATTR-001" && $0.message.contains("inverted range") }
        } == true)

        let nanEvents = events.filter { $0.code == "FYRE-ATTR-001" && $0.message.contains("value=\"NaN\"") }
        #expect(nanEvents.count == 1)

        // Missing template slot via ViewReference
        let slotView = SwiftUI.VStack {
            ViewReference(reference: "missingHeader")
            SwiftUI.Text("Sibling still renders")
        }
        .environment(node)
        await expectMatch(slotView, size: CGSize(width: 200, height: 100)) {
            SwiftUI.VStack {
                SwiftUI.Text("Sibling still renders")
            }
        }
        #expect(await waitUntil {
            events.contains { $0.code == "FYRE-TAG-003" && $0.message.contains("missingHeader") }
        } == true)

        // Detached activation, dispatchCustomEvent, and navigate all emit FYRE-ENV-001.
        FyreRenderContext.detached.activate(77)
        FyreRenderContext.detached.dispatchCustomEvent(77, name: "ping")
        if let url = URL(string: "https://fyre.local/detached") {
            FyreRenderContext.detached.navigate(to: url)
        }
        #expect(events.contains { $0.code == "FYRE-ENV-001" && $0.message.contains("activate(77)") })
        #expect(events.contains { $0.code == "FYRE-ENV-001" && $0.message.contains("dispatchCustomEvent(77") })
        #expect(events.contains { $0.code == "FYRE-ENV-001" && $0.message.contains("navigate(to:") })
    }

    @Test("Evicted nodes whose raw children were drained do not falsely emit FYRE-TAG-003 during deferred ornament or toolbar teardown (#515)")
    func evictedNodeTemplateSlotDoesNotEmitMissingSlotDiagnostic() async {
        var events: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { event in
            if event.code == "FYRE-TAG-003"
                && (event.message.contains("evictedOrnament515") || event.message.contains("evictedToolbar515"))
            {
                events.append(event)
            }
        }
        defer {
            FyreDiagnostics.removeObserver(token)
        }

        let ornamentChild = FyreNode(
            id: 5152,
            kind: .element,
            tagName: "HStack",
            attributes: ["template": "evictedOrnament515"]
        )
        let toolbarChild = FyreNode(
            id: 5153,
            kind: .element,
            tagName: "ToolbarItem",
            attributes: ["template": "evictedToolbar515"]
        )
        let node = FyreNode(
            id: 5151,
            kind: .element,
            tagName: "VStack",
            attributes: ["id": "stage-vision-root"],
            children: [ornamentChild, toolbarChild]
        )

        // Simulate FyreNodeStore.applyOp(.resetDocument) / removeSubtree eviction
        // draining rawChildren while SwiftUI still evaluates an ornament/toolbar teardown closure.
        _ = node.drainRawChildrenForEviction()

        let ornamentView = SwiftUI.VStack {
            ViewReference(reference: "evictedOrnament515")
            SwiftUI.Text("Tearing down")
        }
        .environment(node)
        await expectMatch(ornamentView, size: CGSize(width: 200, height: 80)) {
            SwiftUI.VStack {
                SwiftUI.Text("Tearing down")
            }
        }

        let toolbarItems = FyreToolbarContent.resolveToolbarItems(
            reference: "evictedToolbar515",
            node: node,
            session: nil
        )
        #expect(toolbarItems.isEmpty)

        await Task.yield()
        await Task.yield()
        #expect(events.isEmpty, "Evicted nodes must not emit false-positive FYRE-TAG-003 diagnostics: \(events)")
    }

    @Test("Presentation & pop watchdogs flag stalled SwiftUI sheets (FYRE-NAV-001) and stuck destinations (FYRE-NAV-002)")
    func navigationWatchdogsFlagStalledSheetAndPopTransitions() async throws {
        var events: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { event in
            if event.code == "FYRE-NAV-001" || event.code == "FYRE-NAV-002" {
                events.append(event)
            }
        }
        defer {
            FyreDiagnostics.removeObserver(token)
        }

        let host = LocalVMLMockHost()
        host.registerRoute("/root", vml: "<NavigationStack><VStack><Text>Root</Text></VStack></NavigationStack>")
        let engine = FyreEngine(host: host, registry: .standard())
        let rootURL = try #require(URL(string: "https://fyre.local/root"))
        let detailURL = try #require(URL(string: "https://fyre.local/detail"))
        let sheetURL = try #require(URL(string: "https://fyre.local/sheet"))

        let session = try await engine.openTab(url: rootURL)
        session.presentationWatchdogDelay = .milliseconds(40)
        session.noteFyreViewMounted(true)

        // 1. Trigger a sheet that never mounts -> FYRE-NAV-001 error fires.
        _ = host.loadVML(
            "<VStack><Text>Modal</Text></VStack>",
            into: session.id,
            url: sheetURL,
            presentationHint: .sheet
        )
        let sawSheetStall = await waitUntil {
            events.contains { $0.code == "FYRE-NAV-001" && $0.severity == .warning && $0.message.contains("/sheet") }
        }
        #expect(sawSheetStall == true)

        // 2. Push Detail #1, simulate it mounted in SwiftUI, then popToRoot WITHOUT unmounting -> FYRE-NAV-002 error fires.
        _ = host.loadVML(
            "<NavigationStack><VStack><Text>Detail</Text></VStack></NavigationStack>",
            into: session.id,
            url: detailURL,
            presentationHint: .push
        )
        #expect(await waitUntil { session.navigation.path.count == 1 } == true)
        let pushedEntryID = try #require(session.navigation.path.last?.id)
        session.noteDestinationMounted(entryID: pushedEntryID)

        _ = host.loadVML(
            "<NavigationStack><VStack><Text>Root</Text></VStack></NavigationStack>",
            into: session.id,
            url: rootURL,
            presentationHint: .popToRoot
        )
        let sawPopStall = await waitUntil {
            events.contains { $0.code == "FYRE-NAV-002" && $0.severity == .warning && $0.message.contains("/detail") }
        }
        #expect(sawPopStall == true)

        session.noteFyreViewMounted(false)
        await engine.shutdown()
    }

    // MARK: - Core & Rendering Conformance

    @Test("NodeView injects node and fyreContext BEFORE style modifiers so modifiers see the element's own node, not parent")
    func nodeViewStyleModifiersReceiveOwnNodeEnvironment() async throws {
        let recorder = EnvProbeRecorder()
        NodeEnvProbeModifier.activeRecorder = recorder
        defer { NodeEnvProbeModifier.activeRecorder = nil }

        let registry = FyreElementRegistry.standard()
        registry.registerViewModifier(NodeEnvProbeModifier.self)

        let host = LocalVMLMockHost()
        host.registerRoute("/env-order", vml: """
        <VStack id="parent-stack">
            <Button id="child-btn" style="nodeEnvProbe()">
                <Text>Tap</Text>
            </Button>
        </VStack>
        """)
        let engine = FyreEngine(host: host, registry: registry)
        let url = try #require(URL(string: "https://fyre.local/env-order"))
        let session = try await engine.openTab(url: url)
        #expect(await waitUntil { session.store.root != nil } == true)

        func findID(_ explicitID: String, in node: FyreNode) -> FyreNodeID? {
            if node.explicitID == explicitID { return node.id }
            for c in node.children { if let m = findID(explicitID, in: c) { return m } }
            return nil
        }
        let root = try #require(session.store.root)
        let parentID = try #require(findID("parent-stack", in: root))
        let childID = try #require(findID("child-btn", in: root))
        #expect(parentID != childID)

        await expectMatch(FyreView(session: session), size: CGSize(width: 320, height: 200)) {
            SwiftUI.VStack {
                SwiftUI.Button("Tap") {}
            }
        }
        #expect(recorder.modifierNodeIDs.contains(childID))
        #expect(!recorder.modifierNodeIDs.contains(parentID))
        #expect(recorder.contextNodeIDs.contains(childID))
        #expect(!recorder.contextNodeIDs.contains(parentID))

        await engine.shutdown()
    }

    /// A text without a style puts nothing into the environment.
    @Test("The style of a text finds its element, also if it comes later", arguments: [false, true])
    func styleOfTextFindsElement(comesLater: Bool) async throws {
        let recorder = EnvProbeRecorder()
        NodeEnvProbeModifier.activeRecorder = recorder
        defer { NodeEnvProbeModifier.activeRecorder = nil }
        let registry = FyreElementRegistry.standard()
        registry.registerViewModifier(NodeEnvProbeModifier.self)
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<VStack><Text \(comesLater ? "" : "style='nodeEnvProbe()'")>Text</Text></VStack>")
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 200))
        #expect(await waitUntil { session.hasRenderedBody && window.hasAppeared })
        let text = try #require(session.store.root?.nodesOfPage.values.first { $0.tagName == "Text" })
        if comesLater {
            #expect(recorder.modifierNodeIDs.isEmpty)
            host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: text.id, name: "style", value: "nodeEnvProbe()")])
        }
        #expect(await waitUntil { !recorder.modifierNodeIDs.isEmpty })
        #expect(Set(recorder.modifierNodeIDs) == [text.id] && Set(recorder.contextNodeIDs) == [text.id])
        window.close()
        await engine.shutdown()
    }

    @Test("NodeView applies .disabled(node.isDisabled) centrally from attribute and interactionStates")
    func nodeViewAppliesDisabledCentrally() async throws {
        let recorder = EnvProbeRecorder()
        let registry = FyreElementRegistry.standard()
        registry.registerView("DisabledProbe") { node in
            DisabledEnvProbeView(node: node, recorder: recorder)
        }

        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab()

        let doc = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [
                FyreSubtreeNode(
                    id: 2,
                    kind: .element,
                    tagName: "VStack",
                    children: [
                        FyreSubtreeNode(id: 10, kind: .element, tagName: "DisabledProbe"),
                        FyreSubtreeNode(id: 11, kind: .element, tagName: "DisabledProbe", attributes: ["disabled": "true"]),
                        FyreSubtreeNode(id: 12, kind: .element, tagName: "DisabledProbe", interactionStates: [.disabled]),
                    ]
                ),
            ]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: doc)])
        #expect(await waitUntil { session.store.node(for: 12) != nil } == true)

        await expectMatch(FyreView(session: session), size: CGSize(width: 300, height: 200)) {
            SwiftUI.VStack {
                SwiftUI.Text("Probe 10")
                SwiftUI.Text("Probe 11")
                SwiftUI.Text("Probe 12")
            }
        }

        #expect(recorder.enabledStates[10] == true)
        #expect(recorder.enabledStates[11] == false)
        #expect(recorder.enabledStates[12] == false)

        await engine.shutdown()
    }

    #if os(macOS)
    @Test("NodeView.onDisappear does NOT resurrect deleted or reset node geometry in GeometrySnapshot")
    func nodeViewOnDisappearNeverResurrectsDeletedGeometry() async throws {
        let host = ProgrammaticMockHost()
    let engine = FyreEngine(host: host, registry: .standard())
    let session = try await engine.openTab()
    host.emitMeasurement(tabID: session.id, mode: .untilStopped)

    let doc = FyreSubtreeNode(
        id: 1,
        kind: .document,
        children: [
            FyreSubtreeNode(
                id: 2,
                kind: .element,
                tagName: "VStack",
                children: [
                    FyreSubtreeNode(
                        id: 10,
                        kind: .element,
                        tagName: "Text",
                        children: [FyreSubtreeNode(id: 11, kind: .text, textValue: "Ephemeral")]
                    ),
                    FyreSubtreeNode(
                        id: 20,
                        kind: .element,
                        tagName: "Text",
                        children: [FyreSubtreeNode(id: 21, kind: .text, textValue: "Survivor")]
                    ),
                ]
            ),
        ]
    )
    host.emitOps(tabID: session.id, ops: [.resetDocument(root: doc)])
    #expect(await waitUntil { session.store.node(for: 10) != nil } == true)

    let window = HostedWindow(
        FyreView(session: session).frame(width: 400, height: 300),
        size: CGSize(width: 400, height: 300)
    )
    defer { window.close() }

    #expect(await waitUntil { session.geometry.isRendered(10) && session.geometry.isRendered(20) })
    let survivorBox = try #require(session.geometry.layoutBox(for: 20))

    // Remove node 10 from the store; SwiftUI unmounts its NodeView and fires .onDisappear.
    // The other text moves up into the freed space once that has happened.
    host.emitOps(tabID: session.id, ops: [.removeNode(nodeID: 10)])
    #expect(await waitUntil { session.geometry.layoutBox(for: 20) != survivorBox })

    // One more change makes the round trip through SwiftUI, so anything .onDisappear reported
    // for the removed node has arrived by now.
    host.emitOps(tabID: session.id, ops: [.setText(nodeID: 21, text: "Still here")])
    #expect(await waitUntil { session.geometry.renderedText(for: 20) == "Still here" })

    #expect(session.store.node(for: 10) == nil)
    #expect(session.geometry.layoutBox(for: 10) == nil)
    #expect(session.geometry.isRendered(10) == false)
    #expect(session.geometry.layoutBox(for: 20) != nil)

    await engine.shutdown()
    }

    @Test("A page without a stack is pushed like any other, and a sheet opens in front of it")
    func pageWithoutStack() async throws {
        let host = LocalVMLMockHost()
    let page1VML = "<VStack><Text>Page 1</Text></VStack>"
    let page2VML = "<VStack><Text>Page 2</Text></VStack>"
    let sheetVML = "<VStack style=\"padding(24)\"><Text>NO_NAVSTACK_SHEET</Text></VStack>"

    let url1 = try #require(URL(string: "https://fyre.local/plain1"))
    let url2 = try #require(URL(string: "https://fyre.local/plain2"))
    let sheetURL = try #require(URL(string: "https://fyre.local/plain-sheet"))

    host.registerRoute("/plain1", vml: page1VML)
    let engine = FyreEngine(host: host, registry: .standard())
    let session = try await engine.openTab(url: url1)
    #expect(await waitUntil { session.store.root != nil } == true)

    let window = HostedWindow(
        FyreView(session: session).frame(width: 500, height: 400),
        size: CGSize(width: 500, height: 400)
    )
    defer { window.close() }

    _ = host.loadVML(page2VML, into: session.id, url: url2, presentationHint: .push)
    #expect(await waitUntil { Self.isTextRendered("Page 2", in: session) })
    #expect(session.navigation.path.count == 1)
    #expect(session.hasMountedDestination)

    _ = host.loadVML(sheetVML, into: session.id, url: sheetURL, presentationHint: .sheet)
    #expect(await waitUntil { window.window.sheets.count == 1 })
    #expect(!session.navigation.modals.isEmpty)

    await engine.shutdown()
    }

    @Test("FyreView(url:engine:) unmounting mid-open cancels openTab cleanly without leaking a host tab")
    func fyreViewUnmountCancelsInFlightOpenTab() async throws {
        let host = SlowCreateTabHost()
    defer { host.releaseCreateTab() }
    let engine = FyreEngine(host: host, registry: .standard())
    try await engine.start()

    let mountState = FyreViewMountState()
    let url = try #require(URL(string: "https://fyre.local/slow"))
    let window = HostedWindow(
        FyreViewToggleHost(mountState: mountState, url: url, engine: engine)
            .frame(width: 400, height: 300),
        size: CGSize(width: 400, height: 300)
    )
    defer { window.close() }

    // SwiftUI starts `.task(id: initialURL)`, which enters host.createTab.
    await host.waitUntilCreateTabEntered()

    // Unmount FyreView inside the live SwiftUI hierarchy before createTab finishes.
    mountState.isMounted = false
    #expect(await waitUntil { host.wasCreateTabCancelled })

    // Release createTab -> FyreEngine must immediately close the zombie tab.
    host.releaseCreateTab()
    let cleaned = await waitUntil { host.openTabs.isEmpty && !host.closedTabs.isEmpty }
    #expect(cleaned == true)
    #expect(host.openTabs.isEmpty)

    await engine.shutdown()
    }

    /// Whether a `<Text>` with this content is on screen.
    private static func isTextRendered(_ text: String, in session: FyreTabSession) -> Bool {
        var stack = session.store.root.map { [$0] } ?? []
        while let node = stack.popLast() {
            if node.tagName == "Text", node.textContent == text, node.lastReportedIsRendered {
                return true
            }
            stack.append(contentsOf: node.children)
        }
        return false
    }
    #endif
}
