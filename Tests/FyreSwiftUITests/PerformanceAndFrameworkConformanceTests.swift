import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

private extension Trait where Self == ConditionTrait {
    /// For time limits, which only mean something in a release build on a quiet machine.
    static var benchmark: Self {
        .enabled(
            if: ProcessInfo.processInfo.environment["FYRE_BENCHMARK"] != nil,
            "Time limits are checked by scripts/benchmark.sh"
        )
    }
}

@Suite("Performance Budgets, Leak Checks, PrivacyInfo & 6-Framework VML Conformance", .oneAtATime)
struct PerformanceAndFrameworkConformanceTests {
    private static func percentile(_ sortedValues: [Double], p: Double) -> Double {
        guard !sortedValues.isEmpty else { return 0 }
        let idx = min(sortedValues.count - 1, max(0, Int((Double(sortedValues.count - 1) * p).rounded())))
        return sortedValues[idx]
    }

    /// A store holding 100 rows with a text each: row `n` has ID `10 + n`, and its text `1_000 + n`.
    @MainActor
    private static func makeHundredRowStore() -> FyreNodeStore {
        let rows = (1...100).map { index in
            FyreSubtreeNode(
                id: FyreNodeID(10 + index),
                kind: .element,
                tagName: "HStack",
                attributes: ["id": "row-\(index)", "style": "padding(8)"],
                children: [FyreSubtreeNode(id: FyreNodeID(1_000 + index), kind: .text, textValue: "Item \(index)")]
            )
        }
        let root = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [FyreSubtreeNode(id: 2, kind: .element, tagName: "VStack", children: rows)]
        )
        let store = FyreNodeStore()
        #expect(store.apply(RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: root)])) == .applied)
        return store
    }

    // MARK: - Performance & Memory Budgets

    @Test("Modifier cold parse stays under budget (<50µs median)", .benchmark)
    @MainActor
    func modifierColdParseBudget() {
        let registry = FyreElementRegistry.standard()
        let parser = ModifierParser(registry: registry)
        let samples: [String] = (0..<200).map { i in
            "font(.headline).bold().padding(\(4 + (i % 16))).foregroundStyle(.primary).opacity(\(Double(50 + (i % 50)) / 100.0)).clipShape(.rect(cornerRadius: \(4 + (i % 12))))"
        }

        // Warm up registry & allocator once.
        _ = parser.parse("padding(8).bold()")
        parser.clearCache()

        let clock = ContinuousClock()
        var durationsMicros: [Double] = []
        durationsMicros.reserveCapacity(samples.count)

        for style in samples {
            let start = clock.now
            let result = parser.parse(style)
            let elapsed = start.duration(to: clock.now)
            #expect(!result.hasIssues)
            let micros = Double(elapsed.components.seconds) * 1_000_000.0
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000.0
            durationsMicros.append(micros)
        }

        durationsMicros.sort()
        let p50 = Self.percentile(durationsMicros, p: 0.50)

        #expect(p50 < 50.0, "Cold modifier parse p50 exceeded 50 µs budget: \(p50) µs")
    }

    @Test("Incremental DOM diff mutation-to-store latency meets p50 < 4ms / p95 < 8ms budget", .benchmark)
    @MainActor
    func mutationBurstLatencyBudget() {
        let store = Self.makeHundredRowStore()

        let clock = ContinuousClock()
        var latenciesMs: [Double] = []
        latenciesMs.reserveCapacity(500)

        for seq in 2...501 {
            let targetIdx = (seq % 100) + 1
            let rowID = FyreNodeID(10 + targetIdx)
            let textID = FyreNodeID(1_000 + targetIdx)
            let commit = RenderCommit(
                tabID: 1,
                sequence: UInt64(seq),
                ops: [
                    .setText(nodeID: textID, text: "Updated #\(seq)"),
                    .setAttribute(nodeID: rowID, name: "style", value: "padding(\(4 + (seq % 8)))"),
                ]
            )
            let start = clock.now
            let result = store.apply(commit)
            let elapsed = start.duration(to: clock.now)
            #expect(result == .applied)
            let ms = Double(elapsed.components.seconds) * 1_000.0
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
            latenciesMs.append(ms)
        }

        latenciesMs.sort()
        let p50 = Self.percentile(latenciesMs, p: 0.50)
        let p95 = Self.percentile(latenciesMs, p: 0.95)
        #expect(p50 < 4.0, "Mutation p50 exceeded 4 ms budget: \(p50) ms")
        #expect(p95 < 8.0, "Mutation p95 exceeded 8 ms budget: \(p95) ms")
    }

    @Test("A 200-op commit applies in under 4ms", .benchmark)
    @MainActor
    func largeCommitBudget() {
        let store = Self.makeHundredRowStore()
        let clock = ContinuousClock()
        let durations = (2...51).map { sequence in
            let ops = (1...100).flatMap { index -> [RenderOp] in
                [
                    .setText(nodeID: FyreNodeID(1_000 + index), text: "Burst \(sequence)"),
                    .setAttribute(nodeID: FyreNodeID(10 + index), name: "dataRevision", value: "\(sequence)"),
                ]
            }
            let commit = RenderCommit(tabID: 1, sequence: UInt64(sequence), ops: ops)
            return clock.measure { #expect(store.apply(commit) == .applied) }
        }
        let median = durations.sorted()[durations.count / 2]
        #expect(median < .milliseconds(4), "A 200-op commit took \(median)")
    }

    @Test("Adding 10,000 rows in the middle of 10,000 others takes less than 100 ms", .benchmark)
    @MainActor
    func rowsInTheMiddleBudget() {
        let count: FyreNodeID = 10_000
        func row(_ id: FyreNodeID) -> FyreSubtreeNode {
            FyreSubtreeNode(id: id, kind: .element, tagName: "Text", attributes: ["id": "row-\(id)"])
        }
        let list = FyreSubtreeNode(id: 100_000, kind: .element, tagName: "List", children: (1...count).map(row))
        let ops = (1...count).map { index -> RenderOp in
            let previous = index == 1 ? count / 2 : count + index - 1
            return .insertSubtree(parentID: list.id, previousSiblingID: previous, node: row(count + index))
        }
        let durations = (1...9).map { _ in
            let store = FyreNodeStore()
            #expect(store.apply(RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: list)])) == .applied)
            return processorTime {
                #expect(store.apply(RenderCommit(tabID: 1, sequence: 2, ops: ops)) == .applied)
            }
        }
        let median = durations.sorted()[durations.count / 2]
        #expect(median < .milliseconds(100), "Adding \(count) rows took \(median)")
    }

    @Test("Checking 10,000 operations takes less than a tenth of the time of the whole commit", .benchmark, arguments: [
        "changes", "additions", "removals",
    ])
    @MainActor
    func commitCheckBudget(kind: String) async throws {
        let count: FyreNodeID = 10_000
        func row(_ id: FyreNodeID) -> FyreSubtreeNode {
            let text = FyreSubtreeNode(id: id + 1, kind: .text, textValue: "Item \(id)")
            return FyreSubtreeNode(id: id, kind: .element, tagName: "Text", attributes: ["id": "row-\(id)"], children: [text])
        }
        let rows = (1...count).map { row($0 * 10) }
        let ops = (1...count).map { index -> RenderOp in
            let id = index * 10
            return switch kind {
            case "changes" where index.isMultiple(of: 2): .setAttribute(nodeID: id, name: "class", value: "new")
            case "changes": .setText(nodeID: id + 1, text: "New")
            case "additions": .insertSubtree(parentID: 1, previousSiblingID: count * 10 + id - 10, node: row(count * 10 + id))
            default: .removeNode(nodeID: id)
            }
        }

        let engine = FyreEngine(host: ProgrammaticMockHost())
        var shares: [Double] = []
        for _ in 1...9 {
            let session = try await engine.openTab()
            let page = FyreSubtreeNode(id: 1, kind: .element, tagName: "VStack", children: rows)
            session.receiveCommit(RenderCommit(tabID: session.id, sequence: 1, ops: [.resetDocument(root: page)]))
            var nodes: [FyreNodeID: FyreNode] = [:]
            for id in 1...(count * 10 + 1) { nodes[id] = session.store.node(for: id) }

            let commit = RenderCommit(tabID: session.id, sequence: 2, ops: ops)
            let check = processorTime { #expect(CommitCheck.problem(with: commit, on: nodes) == nil) }
            let whole = processorTime { session.receiveCommit(commit) }
            #expect(session.store.lastSequence == 2)
            shares.append(check / whole)
            await engine.closeTab(session)
        }
        await engine.shutdown()
        let share = shares.sorted()[shares.count / 2]
        #expect(share < 0.1, "The check took \(share) of the time")
    }

    @Test("Multi-tab creation, navigation bursts, live diffs, and teardown leave zero retained objects")
    @MainActor
    func zeroLeaksAcrossTabNavigationAndTeardown() async throws {
        weak var weakEngine: FyreEngine?
        weak var weakSession: FyreTabSession?
        weak var weakStore: FyreNodeStore?
        weak var weakRootNode: FyreNode?

        do {
            let host = LocalVMLMockHost()
            for page in 1...5 {
                let url = URL(string: "https://fyre.local/page/\(page)")!
                host.registerRoute(
                    url.absoluteString,
                    vml: """
                    <VStack id="p-\(page)" spacing="8" style="padding(12)">
                      <Text id="title-\(page)" style="font(.headline).bold()">Page \(page)</Text>
                      <Button id="btn-\(page)">Action</Button>
                    </VStack>
                    """
                )
            }

            let engine = FyreEngine(host: host)
            weakEngine = engine

            var sessions: [FyreTabSession] = []
            for idx in 1...6 {
                let url = URL(string: "https://fyre.local/page/\(((idx - 1) % 5) + 1)")!
                let session = try await engine.openTab(url: url)
                #expect(await waitUntil { session.store.root != nil } == true)
                sessions.append(session)
            }

            let probeSession = sessions[0]
            weakSession = probeSession
            weakStore = probeSession.store
            weakRootNode = probeSession.store.root

            // Navigation bursts + live diffs on probe tab.
            for page in 2...5 {
                probeSession.navigate(to: URL(string: "https://fyre.local/page/\(page)")!)
                #expect(await waitUntil {
                    probeSession.navigation.activeURL?.path == "/page/\(page)"
                } == true)
            }
            for step in 1...40 {
                if let textID = probeSession.store.root?.children.first?.children.first?.children.first?.id {
                    host.emitOps(tabID: probeSession.id, ops: [.setText(nodeID: textID, text: "Burst \(step)")])
                }
            }
            probeSession.scrollTo(containerNodeID: 1, x: 0, y: 120)

            for session in sessions {
                await engine.closeTab(session)
            }
            sessions.removeAll()
            await engine.shutdown()
        }

        // Allow any trailing MainActor deinit tasks to settle.
        for _ in 0..<20 {
            await Task.yield()
        }
        #expect(weakRootNode == nil)
        #expect(weakStore == nil)
        #expect(weakSession == nil)
        #expect(weakEngine == nil)
    }

    // MARK: - 6-Framework VML Conformance Suite

    @Test("Conforms across Phoenix LiveView, htmx, Livewire, Rails/Hotwire, React (fyre-react-dom), and Svelte VML patterns")
    @MainActor
    func sixFrameworkVMLConformanceSuite() async throws {
        let host = LocalVMLMockHost()

        // 1. Phoenix LiveView (text/swiftui+vml): live_patch + live diffs + Unicode/IME
        let liveViewURL = URL(string: "https://fyre.local/liveview")!
        host.registerRoute(
            liveViewURL.absoluteString,
            vml: """
            <VStack id="lv-root" spacing="12" style="padding(16)">
              <Text id="lv-title" style="font(.title).bold()">Phoenix LiveView</Text>
              <TextField id="lv-input" value="José — &quot;Hello&quot;" style="textFieldStyle(.plain)" />
              <Button id="lv-inc" phx-click="increment" style="buttonStyle(.borderedProminent)">Count: 0</Button>
            </VStack>
            """
        )

        // 2. htmx: hx-get / hx-swap subtree replacement + aria-live
        let htmxURL = URL(string: "https://fyre.local/htmx")!
        host.registerRoute(
            htmxURL.absoluteString,
            vml: """
            <VStack id="htmx-root" spacing="10" style="padding(16)">
              <Text id="htmx-status" aria-live="polite" style="font(.caption)">Idle</Text>
              <Button id="htmx-swap" hx-get="/fragment" style="buttonStyle(.bordered)">Swap Fragment</Button>
            </VStack>
            """
        )

        // 3. Livewire: wire:model controlled toggle + text field
        let livewireURL = URL(string: "https://fyre.local/livewire")!
        host.registerRoute(
            livewireURL.absoluteString,
            vml: """
            <Form id="lw-form">
              <Section>
                <TextField id="lw-email" wire:model="email" value="dev@fyre.dev" />
                <Toggle id="lw-optin" wire:model="optIn" isOn="false">Subscribe</Toggle>
              </Section>
            </Form>
            """
        )

        // 4. Rails / Hotwire Turbo: NavigationStack + dialog round-trip
        let railsURL = URL(string: "https://fyre.local/rails")!
        let railsDetailURL = URL(string: "https://fyre.local/rails/posts/1")!
        host.registerRoute(
            railsURL.absoluteString,
            vml: """
            <NavigationStack>
              <VStack id="rails-index" spacing="8" style="navigationTitle(&quot;Posts&quot;)">
                <Button id="rails-open">Open Post #1</Button>
              </VStack>
            </NavigationStack>
            """
        )
        host.registerRoute(
            railsDetailURL.absoluteString,
            vml: """
            <VStack id="rails-detail" spacing="8" style="padding(16)">
              <Text style="font(.headline)">Turbo Frame Post #1</Text>
            </VStack>
            """
        )

        // 5. React (exact VML serialized by js/fyre-react-dom)
        let reactURL = URL(string: "https://fyre.local/react")!
        host.registerRoute(
            reactURL.absoluteString,
            vml: """
            <VStack class="container" for="counter" style="padding(16)"><Text style="font(.title).bold()">Server-Pushed Counter</Text><Text id="counter-display">42</Text><Text id="status" aria-live="polite">Connected</Text></VStack>
            """
        )

        // 6. Svelte: fine-grained reactive text & style toggles
        let svelteURL = URL(string: "https://fyre.local/svelte")!
        host.registerRoute(
            svelteURL.absoluteString,
            vml: """
            <HStack id="svelte-root" spacing="12" style="padding(12)">
              <Text id="svelte-count" style="font(.title2).monospacedDigit()">0</Text>
              <Button id="svelte-plus" style="buttonStyle(.borderedProminent)">+</Button>
            </HStack>
            """
        )

        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: liveViewURL)

        // Verify all 6 routes load cleanly with zero diagnostics & valid modifiers.
        let routes: [(URL, String)] = [
            (liveViewURL, "lv-root"),
            (htmxURL, "htmx-root"),
            (livewireURL, "lw-form"),
            (railsURL, "rails-index"),
            (reactURL, "counter-display"),
            (svelteURL, "svelte-root"),
        ]

        for (url, expectedID) in routes {
            session.navigate(to: url)
            let loaded = await waitUntil {
                session.navigation.activeURL == url && Self.findNode(id: expectedID, in: session.store.root) != nil
            }
            #expect(loaded == true, "Framework route \(url.path) failed to load expected node '\(expectedID)'")

            // Validate every style attribute parses cleanly with zero issues.
            Self.walk(session.store.root) { node in
                if let style = node.style, !style.isEmpty {
                    let parsed = engine.modifierParser.parse(style)
                    #expect(!parsed.hasIssues, "Unexpected modifier issue on \(url.path) <\(node.tagName)>: \(parsed.issues)")
                }
            }
        }

        // Exercise LiveView Unicode & IME input round-trip.
        session.navigate(to: liveViewURL)
        #expect(await waitUntil { Self.findNode(id: "lv-input", in: session.store.root) != nil } == true)
        let lvInput = try #require(Self.findNode(id: "lv-input", in: session.store.root))
        session.dispatchIME(lvInput.id, phase: .start, text: "にほん")
        session.dispatchIME(lvInput.id, phase: .end, text: "日本語")
        session.editControl(lvInput.id, state: .text(value: "日本語\n\"quoted\""))
        #expect(lvInput.controlState == .text(value: "日本語\n\"quoted\""))

        // Exercise Rails push navigation + dialog confirmation round-trip.
        session.navigate(to: railsURL)
        #expect(await waitUntil { Self.findNode(id: "rails-index", in: session.store.root) != nil } == true)
        session.navigate(to: railsDetailURL)
        #expect(await waitUntil { Self.findNode(id: "rails-detail", in: session.store.root) != nil } == true)

        let dialogConfirmed = Mutex<Bool>(false)
        host.onDialogResponse { _, _, response in
            if case .accepted = response {
                dialogConfirmed.withLock { $0 = true }
            }
        }
        let dialogReq = FyreDialogRequest(id: 77, tabID: session.id, kind: .confirm(message: "Delete post?"))
        host.emitDialog(dialogReq)
        #expect(await waitUntil { session.activeDialog?.id == 77 } == true)
        session.respondToDialog(requestID: 77, response: .accepted(text: nil))
        #expect(await waitUntil { dialogConfirmed.withLock { $0 } } == true)
        #expect(session.debugDiagnostics.isEmpty)

        await engine.shutdown()
    }

    // MARK: - PrivacyInfo.xcprivacy Verification

    /// The APIs for which an app has to give a reason.
    /// https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api
    private static let restrictedAPIs = [
        "NSPrivacyAccessedAPICategoryFileTimestamp": [
            "contentModificationDate", "fileModificationDate", "creationDate", "fstat", "lstat", "getattrlist",
        ],
        "NSPrivacyAccessedAPICategorySystemBootTime": ["systemUptime", "mach_absolute_time"],
        "NSPrivacyAccessedAPICategoryDiskSpace": [
            "volumeAvailableCapacity", "volumeTotalCapacity", "systemFreeSize", "systemSize", "statfs", "statvfs",
        ],
        "NSPrivacyAccessedAPICategoryActiveKeyboards": ["activeInputModes"],
        "NSPrivacyAccessedAPICategoryUserDefaults": ["UserDefaults"],
    ]

    /// Apple's reasons to look at the date or the size of a file: `C617.1` is for files in the app's own container, such as our
    /// caches, and `3B52.1` for files that the user has chosen.
    @Test("The privacy manifests name every restricted API that the code calls, and no tracking", arguments: [
        (["Sources/FyreCraneMock", "Vendor/CraneMock.xcframework/macos-arm64_x86_64"], ["C617.1"]),
        (["Sources/FyreSwiftUI"], ["C617.1", "3B52.1"]),
    ])
    func privacyManifestsMatchTheCode(folders: [String], reasons: [String]) throws {
        let package = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let code = try folders.flatMap { folder in
            let files = FileManager.default.enumerator(at: package.appending(path: folder), includingPropertiesForKeys: nil)
            return try #require(files).compactMap { $0 as? URL }.filter { ["swift", "a"].contains($0.pathExtension) }
        }.map { try Data(contentsOf: $0) }
        let called = Self.restrictedAPIs.filter { _, names in
            names.contains { name in code.contains { $0.range(of: Data(name.utf8)) != nil } }
        }

        let manifest = try Data(contentsOf: package.appending(path: "\(folders[0])/PrivacyInfo.xcprivacy"))
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: manifest, format: nil) as? [String: Any]
        )
        let declared = try #require(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        #expect(Set(declared.compactMap { $0["NSPrivacyAccessedAPIType"] as? String }) == Set(called.keys))
        #expect(declared.compactMap { $0["NSPrivacyAccessedAPITypeReasons"] as? [String] } == [reasons])

        #expect(plist["NSPrivacyTracking"] as? Bool == false)
        #expect((plist["NSPrivacyTrackingDomains"] as? [Any])?.isEmpty == true)
        #expect((plist["NSPrivacyCollectedDataTypes"] as? [Any])?.isEmpty == true)
    }

    @MainActor
    private static func findNode(id explicitID: String, in root: FyreNode?) -> FyreNode? {
        guard let root else { return nil }
        var stack: [FyreNode] = [root]
        while let current = stack.popLast() {
            if current.kind == .element && current.explicitID == explicitID {
                return current
            }
            for child in current.children.reversed() {
                stack.append(child)
            }
        }
        return nil
    }

    @MainActor
    private static func walk(_ root: FyreNode?, _ body: (FyreNode) -> Void) {
        guard let root else { return }
        var stack: [FyreNode] = [root]
        while let current = stack.popLast() {
            body(current)
            for child in current.children.reversed() {
                stack.append(child)
            }
        }
    }
}
