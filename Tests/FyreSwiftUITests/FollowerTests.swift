// Only a debug build tells who reads what.
#if os(macOS) && DEBUG
import AppKit
import Darwin
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// SwiftUI follows every object that the `body` of a view or a modifier has read, and each of these bodies costs time when a page opens and
/// closes. So each element may only have one that reads something (#275).
@MainActor
@Suite("Followers", .oneAtATime)
struct FollowerTests {
    @Test("SwiftUI follows an element for only one body", arguments: [
        "<Text>Text</Text>",
        "<Text style='font(.title).padding(4)'>Text</Text>",
        "<Text aria-label='Label'>Text</Text>",
        "<Image systemName='star' />",
        "<Button>Text</Button>",
        "<Button role='destructive' style='padding(4)'><Text>Text</Text></Button>",
        "<HStack><VStack alignment='leading'><Text>One</Text><Text>Two</Text></VStack><Spacer /></HStack>",
        "<Group><ZStack><Rectangle style='fill(.red)' /><Color name='red' /><LinearGradient colors='red,blue' /></ZStack></Group>",
        "<Grid><GridRow><Text>One</Text><Text>Two</Text></GridRow></Grid>",
        "<GroupBox title='Title'><LabeledContent value='1'>Label</LabeledContent></GroupBox>",
        "<Link destination='https://fyre.example/'><Label systemImage='star'>Text</Label></Link>",
        "<ProgressView value='0.5' />",
        "<Gauge value='0.5'>Text</Gauge>",
    ])
    func followsOnce(element: String) async throws {
        let few = try await Page("<VStack>\(String(repeating: element, count: 2))</VStack>")
        await few.close()
        let many = try await Page("<VStack>\(String(repeating: element, count: 22))</VStack>")
        await many.close()
        let bodies = Set(many.reads.ofElements.values.joined())
        #expect(bodies.count == 1, "\(bodies.sorted())")
        // The bodies of the page itself also read the tab, for example, but not more often because of the elements.
        for (body, count) in many.reads.ofOthers where !bodies.contains(body) {
            #expect(count - (few.reads.ofOthers[body] ?? 0) < 20, "\(body)")
        }
    }

    @Test("Closing an unrelated popover does not rebuild another page's dialog presenter")
    func popoverCloseElsewhere() async throws {
        let page = try await Page("<VStack><Text>Text</Text></VStack>")
        let reads = BodyReads()
        reads.start()
        defer { BodyReads.stop() }
        var didClose = false
        let token = NotificationCenter.default.addObserver(
            forName: NSPopover.didCloseNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { didClose = true }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let popover = UnrelatedPopover()
        let other = HostedWindow(UnrelatedPopoverHost(popover: popover), size: CGSize(width: 200, height: 150))
        #expect(await waitUntil { other.hasAppeared })
        popover.isOpen = true
        #expect(await waitUntil { other.window.childWindows?.isEmpty == false })
        popover.isOpen = false
        #expect(await waitUntil { didClose && other.window.childWindows?.isEmpty != false })
        other.close()
        await page.measure()
        let dialogReads = reads.dialogPresenterReads()
        await page.close()
        #expect(dialogReads == 0, "\(reads.ofOthers)")
    }

    enum Presentation: CaseIterable {
        case popover, sheet

        var style: String {
            switch self {
            case .popover: "popover(isPresented: attr(open), content: :content)"
            case .sheet: "sheet(isPresented: attr(open), content: :content, onDismiss: closed)"
            }
        }
    }

    @Test("Closing a page's own popover or sheet does not rebuild its dialog presenter again", arguments: Presentation.allCases)
    func ownPresentationClose(presentation: Presentation) async throws {
        let page = try await Page("""
        <VStack id="host" open="false" style="\(presentation.style)">
            <Text>Page</Text>
            <Text template="content" style="padding().onDisappear(perform: gone)">Overlay</Text>
        </VStack>
        """)
        defer { BodyReads.stop() }
        var didClosePopover = false
        let token = NotificationCenter.default.addObserver(
            forName: NSPopover.didCloseNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { didClosePopover = true }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let hasPageHost = await waitUntil { page.dialogHostCount == 1 }
        await page.measure()
        let pageHost = page.firstDialogHost

        // Calibrate one rebuild of the page's own FyreDialogPresenter while it is in front.
        let baseline = BodyReads()
        baseline.start()
        await page.touchDialogHosts()
        BodyReads.stop()
        let oneRebuild = pageHost.map { baseline.dialogPresenterReads(of: $0) } ?? 0

        await page.change(.setAttribute(nodeID: page.id("host"), name: "open", value: "true"))
        let didOpen = await waitUntil { page.isShowing(presentation) && page.dialogHostCount == 2 }
        await page.measure()

        let reads = BodyReads()
        reads.start()
        await page.change(.setAttribute(nodeID: page.id("host"), name: "open", value: "false"))
        let didClose = await waitUntil {
            switch presentation {
            case .popover:
                didClosePopover && !page.isShowing(.popover) && page.dialogHostCount == 1 && page.heard("gone")
            case .sheet:
                !page.isShowing(.sheet) && page.dialogHostCount == 1 && page.heard("closed") && page.heard("gone")
            }
        }
        await page.measure()
        await page.measure()
        BodyReads.stop()

        let pageHostReads = pageHost.map { reads.dialogPresenterReads(of: $0) } ?? -1
        let allDialogReads = reads.dialogPresenterReads()
        await page.close()

        #expect(hasPageHost)
        #expect(pageHost != nil)
        #expect(oneRebuild > 0)
        #expect(didOpen)
        #expect(didClose)
        #expect(
            pageHostReads == oneRebuild,
            "Expected 1 page DialogPresenter rebuild (\(oneRebuild) reads of pageHost), got \(pageHostReads); all DialogPresenter reads: \(allDialogReads)"
        )
    }

    /// SwiftUI compares it byte by byte for a while. What is between two values can be anything, so then everything in an element would be built again.
    @Test("What an element hands on has no gaps")
    func inheritedHasNoGaps() {
        func size<Value>(_ type: Value.Type) -> Int { MemoryLayout<Value>.size }
        for value in [FyreInherited(), FyreRenderContext.detached] as [Any] {
            let sizes = Mirror(reflecting: value).children.map { _openExistential(type(of: $0.value), do: size) }
            #expect(sizes.reduce(0, +) == _openExistential(type(of: value), do: size))
        }
    }

    enum Change: CaseIterable {
        case label, attribute, style, pointer, newChild, removedChild, textInside
    }

    @Test("When an element changes, SwiftUI builds nothing around it and nothing in it again", arguments: Change.allCases)
    func buildsOnlyWhatChanges(change: Change) async throws {
        let page = try await Page("""
        <Counted id="around"><VStack id="stack" aria-label="Label" style="padding(4)">
            <Text id="text">Text</Text><HStack><Counted id="inside" /></HStack>
        </VStack></Counted>
        """)
        let stack = page.id("stack"), text = page.id("text")
        let builds = page.builds
        #expect(Set(builds.keys) == [page.id("around"), page.id("inside")])
        let op: RenderOp = switch change {
        case .label: .setAttribute(nodeID: stack, name: "aria-label", value: "Other")
        case .attribute: .setAttribute(nodeID: stack, name: "spacing", value: "20")
        case .style: .setAttribute(nodeID: stack, name: "style", value: "padding(8).background(.red)")
        case .pointer: .setInteractionStates(nodeID: stack, states: .hover)
        case .newChild: .insertSubtree(parentID: stack, previousSiblingID: text, node: Page.text(100))
        case .removedChild: .removeNode(nodeID: text)
        case .textInside: .setText(nodeID: text + 1, text: "Other")
        }
        await page.change(op)
        #expect(page.builds == builds)
        await page.close()
    }
}

@MainActor
private final class Counter {
    var builds: [FyreNodeID: Int] = [:]
}

@MainActor
private final class Page {
    /// What bodies have read until the page was there.
    let reads = BodyReads()
    /// How often SwiftUI has built each `<Counted>`.
    var builds: [FyreNodeID: Int] { counter.builds }
    var dialogHostCount: Int { session.dialogHosts.count }
    var firstDialogHost: FyreDialogHost? { session.dialogHosts.first }
    private let counter = Counter()
    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private var window: HostedWindow<FyreView>?

    init(_ vml: String) async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView("Counted") { [counter] node in
            counter.builds[node.id, default: 0] += 1
            return node.childrenViews()
        }
        engine = FyreEngine(host: host, registry: registry)
        session = try await engine.openTab()
        reads.start()
        var nextID: FyreNodeID = 1
        await change(.resetDocument(root: try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID)))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 600))
        self.window = window
        #expect(await waitUntil { session.hasRenderedBody && window.hasAppeared })
        await session.measurement.measure()
        BodyReads.stop()
    }

    func measure() async {
        await session.measurement.measure()
    }

    func touchDialogHosts() async {
        session.dialogHosts = session.dialogHosts
        await session.measurement.measure()
    }

    func isShowing(_ presentation: FollowerTests.Presentation) -> Bool {
        guard let window = window?.window else { return false }
        return switch presentation {
        case .popover: window.childWindows?.isEmpty == false
        case .sheet: window.attachedSheet != nil
        }
    }

    func heard(_ eventName: String) -> Bool {
        host.recordedInputs.contains {
            if case .customEvent(_, let name, _, _) = $0.event { name == eventName } else { false }
        }
    }

    func close() async {
        window?.close()
        await engine.shutdown()
    }

    static func text(_ id: FyreNodeID) -> FyreSubtreeNode {
        FyreSubtreeNode(id: id, kind: .element, tagName: "Text", children: [
            FyreSubtreeNode(id: id + 1, kind: .text, textValue: "New"),
        ])
    }

    func id(_ name: String) -> FyreNodeID {
        session.store.root!.nodesOfPage.values.first { $0.explicitID == name }!.id
    }

    /// Changes the page, and waits until SwiftUI has shown that. Only then, the elements say where they are.
    func change(_ op: RenderOp) async {
        let commit = host.emitOps(tabID: session.id, ops: [op])
        let hasChanged = await waitUntil { self.session.store.lastSequence >= commit.sequence }
        #expect(hasChanged)
        await session.measurement.measure()
    }
}

/// Notes what a `body` reads while SwiftUI runs it. An action or a test can read as much as it wants.
private final class BodyReads {
    /// The bodies that have read something of an element.
    private(set) var ofElements: [FyreNodeID: Set<String>] = [:]
    /// How often each body has read something else, such as the tab.
    private(set) var ofOthers: [String: Int] = [:]
    /// How often each body has read a specific non-element object.
    private(set) var ofObjects: [ObjectIdentifier: [String: Int]] = [:]
    /// The functions that have been on the stack, by their address there. To look one up takes long.
    private var functions: [UInt: Function] = [:]

    private enum Function {
        /// The way in which SwiftUI runs the `body` of a view or a modifier.
        case body(String)
        case swiftUI, other
    }

    func start() {
        FyreObservationRegistrar.onRead = { self.note($0) }
    }

    static func stop() {
        FyreObservationRegistrar.onRead = nil
    }

    func dialogPresenterReads() -> Int {
        ofOthers.filter { $0.key.contains("DialogPresenter") }.values.reduce(0, +)
    }

    func dialogPresenterReads(of object: AnyObject) -> Int {
        ofObjects[ObjectIdentifier(object), default: [:]]
            .filter { $0.key.contains("DialogPresenter") }
            .values
            .reduce(0, +)
    }

    private func note(_ object: AnyObject) {
        let calls = Thread.callStackReturnAddresses.map { function(at: $0.uintValue) }
        for (call, caller) in zip(calls, calls.dropFirst()) {
            // A body can also use another one like any function.
            guard case .body(let name) = call, case .swiftUI = caller else { continue }
            if let node = object as? FyreNode {
                // The page itself also reads its outermost node.
                let id = MainActor.assumeIsolated { node.kind == .document ? nil : node.id }
                if let id { ofElements[id, default: []].insert(name) }
            } else {
                ofOthers[name, default: 0] += 1
                ofObjects[ObjectIdentifier(object), default: [:]][name, default: 0] += 1
            }
            return
        }
    }

    private func function(at address: UInt) -> Function {
        if let function = functions[address] { return function }
        var info = Dl_info()
        dladdr(UnsafeRawPointer(bitPattern: address), &info)
        let library = info.dli_fname.map { String(cString: $0) } ?? "", name = info.dli_sname.map { String(cString: $0) } ?? ""
        let function: Function = if library.contains("/SwiftUI") {
            .swiftUI
        } else if name.contains("P4body"), name.hasSuffix("TW") {
            .body(name)
        } else {
            .other
        }
        functions[address] = function
        return function
    }
}

@MainActor
@Observable
private final class UnrelatedPopover {
    var isOpen = false
}

private struct UnrelatedPopoverHost: View {
    let popover: UnrelatedPopover

    var body: some View {
        SwiftUI.Text("Other").popover(isPresented: Bindable(popover).isOpen) {
            SwiftUI.Text("Popover").padding()
        }
    }
}
#endif
