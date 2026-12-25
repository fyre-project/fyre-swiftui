#if !os(watchOS)
import Observation
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

// What a long page costs, only for #275. This file is never merged. On an iPhone, set TEST_RUNNER_PROBE_MODE=cost.

private let mode = ProcessInfo.processInfo.environment["PROBE_MODE"] ?? ""

private func say(_ text: String) {
    print("PROBE \(text)")
    fflush(stdout)
}

/// In millions, of the whole process. They do not depend on what else the Mac does. A virtual Mac does not count them.
private func instructions() -> Double {
    #if os(macOS)
    var info = rusage_info_v4()
    _ = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
    }
    return Double(info.ri_instructions) / 1_000_000
    #else
    return 0
    #endif
}

@MainActor
@Observable
private final class Row: Identifiable {
    let id: Int
    var text: String
    init(_ id: Int) { (self.id, text) = (id, "Row \(id)") }
}

private struct RowView: SwiftUI.View {
    let row: Row
    var body: some SwiftUI.View { SwiftUI.Text(row.text) }
}

private struct Rows: SwiftUI.View {
    let rows: [Row]
    var body: some SwiftUI.View { SwiftUI.ScrollView { SwiftUI.VStack { ForEach(rows) { RowView(row: $0) } } } }
}

@MainActor
@Suite("Probe long page", .oneAtATime, .enabled(if: mode.hasPrefix("cost") || ["profile", "runs"].contains(mode)))
struct ProbeLongPageTests {
    private typealias Page = (engine: FyreEngine, session: FyreTabSession, host: ProgrammaticMockHost)

    private static func open(_ children: [FyreSubtreeNode]) async throws -> Page {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        let stack = FyreSubtreeNode(id: 3, kind: .element, tagName: "VStack", children: children)
        let scroll = FyreSubtreeNode(id: 2, kind: .element, tagName: "ScrollView", children: [stack])
        let commit = host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [scroll])),
        ])
        #expect(await waitUntil { session.store.lastSequence >= commit.sequence })
        return (engine, session, host)
    }

    /// The text inside has the number 100,000 larger.
    private static func text(_ id: Int, _ text: String) -> FyreSubtreeNode {
        FyreSubtreeNode(id: FyreNodeID(id), kind: .element, tagName: "Text", children: [
            FyreSubtreeNode(id: FyreNodeID(100_000 + id), kind: .text, textValue: text),
        ])
    }

    private static func texts(_ count: Int) -> [FyreSubtreeNode] { (0..<count).map { text(10 + $0, "Row \($0)") } }

    /// Each has eight elements, as a row of a page often has.
    private static func cards(_ count: Int) -> [FyreSubtreeNode] {
        (0..<count).map { index in
            let id = 10 + 10 * index
            let titles = FyreSubtreeNode(id: FyreNodeID(id + 2), kind: .element, tagName: "VStack", attributes: ["alignment": "leading"], children: [
                text(id + 3, "Title \(index)"), text(id + 4, "What it is about"),
            ])
            let button = FyreSubtreeNode(id: FyreNodeID(id + 6), kind: .element, tagName: "Button", children: [text(id + 7, "Open")])
            return FyreSubtreeNode(id: FyreNodeID(id), kind: .element, tagName: "HStack", children: [
                FyreSubtreeNode(id: FyreNodeID(id + 1), kind: .element, tagName: "Image", attributes: ["systemName": "star"]),
                titles, FyreSubtreeNode(id: FyreNodeID(id + 5), kind: .element, tagName: "Spacer"), button,
            ])
        }
    }

    /// Opens a window with the view, changes something in it, closes it, and says how long that took.
    private func time<Content: SwiftUI.View>(
        _ name: String, _ view: Content, change: () async -> Void = {}, isThere: @escaping @MainActor () -> Bool = { true }
    ) async {
        var steps: [(time: ContinuousClock.Instant, work: Double)] = []
        func note() { steps.append((.now, instructions())) }
        note()
        var window: HostedWindow<Content>? = HostedWindow(view, size: CGSize(width: 390, height: 600))
        weak let hosting = window?.hosting
        _ = await waitUntil(timeout: .seconds(300)) { window?.hasAppeared == true && isThere() }
        window?.layout()
        note()
        await change()
        window?.layout()
        note()
        window?.close()
        window = nil
        _ = await waitUntil(timeout: .seconds(60)) { hosting == nil }
        note()
        let costs = zip(steps, steps.dropFirst()).map { "\(Int($0.time.duration(to: $1.time) / .milliseconds(1))) ms (\(Int($1.work - $0.work)) M)" }
        say("\(name): open \(costs[0]), change \(costs[1]), close \(costs[2]), gone \(hosting == nil)")
    }

    private func time(_ name: String, _ page: Page, text id: Int) async {
        await time(name, FyreView(session: page.session), change: {
            let commit = page.host.emitOps(tabID: page.session.id, ops: [.setText(nodeID: FyreNodeID(100_000 + id), text: "Other")])
            _ = await waitUntil { page.session.store.lastSequence >= commit.sequence }
        }, isThere: { page.session.hasRenderedBody })
        await page.engine.shutdown()
    }

    /// What each part of a text costs. All variants take turns, because other work on the Mac takes a different time in each minute.
    @Test(.enabled(if: mode == "cost-parts"))
    func costOfParts() async throws {
        say(ProcessInfo.processInfo.operatingSystemVersionString)
        let variants: [(name: String, off: Set<String>)] = [
            ("as it is", []), ("with the old listeners", ["newtext"]), ("without the outer style", ["outer"]),
            ("without both styles", ["outer", "inner"]), ("with an empty background instead of the tracker", ["tracker"]),
            ("without the tracker", ["track"]), ("without accessibility", ["bridge"]), ("without links", ["links"]),
            ("without the environment", ["env"]), ("without all", ["outer", "inner", "track", "bridge", "links", "env"]),
        ]
        for round in 0..<6 {
            // Each round begins with another one.
            for index in variants.indices {
                let (name, off) = variants[(index + round * 3) % variants.count]
                ProbeParts.off = off
                await time("2000 texts, \(name)", try await Self.open(Self.texts(2_000)), text: 1_010)
            }
            ProbeParts.off = []
            await time("2000 texts, plain SwiftUI", Rows(rows: (0..<2_000).map(Row.init)))
        }
        for _ in 0..<3 {
            for off in [Set<String>(), ["newtext"]] {
                ProbeParts.off = off
                await time("4000 texts, \(off.isEmpty ? "as it is" : "with the old listeners")", try await Self.open(Self.texts(4_000)), text: 2_010)
            }
        }
        ProbeParts.off = []
    }

    /// What the parts of the view cost that says where an element is, and how long the page takes to answer.
    @Test(.enabled(if: mode == "cost-tracker"))
    func costOfTracker() async throws {
        say(ProcessInfo.processInfo.operatingSystemVersionString)
        let variants: [(name: String, off: Set<String>)] = [
            ("as it is", []), ("measures only while somebody asks", ["geometry"]), ("without the listener", ["receive"]),
            ("measures only while somebody asks, without the listener", ["geometry", "receive"]),
            ("without appearing", ["appear"]), ("only an empty layout", ["nothing", "receive"]), ("only the background", ["tracker"]),
            ("nothing", ["track"]),
        ]
        for round in 0..<6 {
            for index in variants.indices {
                let (name, off) = variants[(index + round * 3) % variants.count]
                ProbeParts.off = off
                let page = try await Self.open(Self.texts(2_000))
                var answers: [String] = []
                await time("2000 texts, \(name)", FyreView(session: page.session), change: {
                    // Without a view that has appeared, nobody would answer.
                    guard off.isDisjoint(with: ["appear", "nothing", "tracker", "track"]) else { return }
                    for _ in 0..<3 {
                        let start = ContinuousClock.now
                        await page.session.measure()
                        answers.append("\(Int(start.duration(to: .now) / .milliseconds(1)))")
                    }
                }, isThere: { page.session.hasRenderedBody })
                say("answers in \(answers.joined(separator: ", ")) ms, \(name)")
                await page.engine.shutdown()
            }
        }
        ProbeParts.off = []
    }

    @Test(.enabled(if: mode == "cost"))
    func cost() async throws {
        say(ProcessInfo.processInfo.operatingSystemVersionString)
        for count in [100, 500, 1_000, 2_000, 4_000] {
            await time("\(count) texts in plain SwiftUI", Rows(rows: (0..<count).map(Row.init)))
            await time("\(count) texts of a page", try await Self.open(Self.texts(count)), text: 10 + count / 2)
        }
        for count in [50, 100, 200, 400] {
            await time("\(count) cards of a page", try await Self.open(Self.cards(count)), text: 10 + 10 * (count / 2) + 3)
        }
    }

    /// How often SwiftUI runs each body until 50 texts are there, and for the change of one.
    @Test(.enabled(if: mode == "runs"))
    func runs() async throws {
        func tell(_ name: String) async {
            _ = await waitUntilStill { ProbeRuns.counts.values.reduce(0, +) }
            say("\(name): \(ProbeRuns.counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
            ProbeRuns.counts = [:]
        }
        for round in 0..<3 {
            let page = try await Self.open(Self.texts(50))
            ProbeRuns.counts = [:]
            let window = HostedWindow(FyreView(session: page.session), size: CGSize(width: 390, height: 600))
            _ = await waitUntil { window.hasAppeared && page.session.hasRenderedBody }
            await tell("runs \(round), open")
            let commit = page.host.emitOps(tabID: page.session.id, ops: [.setText(nodeID: 100_020, text: "Other")])
            _ = await waitUntil { page.session.store.lastSequence >= commit.sequence }
            await tell("runs \(round), change")
            page.host.emitOps(tabID: page.session.id, ops: [.setAttribute(nodeID: 3, name: "aria-label", value: "Label")])
            _ = await waitUntil { page.session.store.lastSequence > commit.sequence }
            await tell("runs \(round), label of the stack")
            await page.session.measurement.measure()
            await tell("runs \(round), measured")
            window.close()
            await page.engine.shutdown()
        }
    }

    #if os(macOS)
    private func sample(_ name: String, seconds: Int) -> Process {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/sample")
        process.arguments = ["\(getpid())", "\(seconds)", "5", "-mayDie", "-file", "\(name).sample.txt"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        return process
    }

    /// Where the time goes when 2,000 texts come and go, in a page and in plain SwiftUI. `sample` needs some seconds until it begins, so
    /// they come again and again.
    @Test(.enabled(if: mode == "profile"))
    func profile() async throws {
        let page = try await Self.open(Self.texts(2_000))
        await repeatedly("page", FyreView(session: page.session)) { page.session.hasRenderedBody }
        await page.engine.shutdown()
        await repeatedly("plain", Rows(rows: (0..<2_000).map(Row.init)))
    }

    private func repeatedly(
        _ name: String, _ view: some SwiftUI.View, isThere: @escaping @MainActor () -> Bool = { true }
    ) async {
        let process = sample(name, seconds: 40)
        let start = ContinuousClock.now
        var times: [String] = []
        while process.isRunning, start.duration(to: .now) < .seconds(90) {
            let begin = ContinuousClock.now
            let window = HostedWindow(view, size: CGSize(width: 390, height: 600))
            _ = await waitUntil(timeout: .seconds(300)) { window.hasAppeared && isThere() }
            window.layout()
            let middle = ContinuousClock.now
            window.close()
            await Task.yield()
            times.append("\(Int(begin.duration(to: middle) / .milliseconds(1)))/\(Int(middle.duration(to: .now) / .milliseconds(1)))")
        }
        say("profile of \(name), open/close in ms: \(times.joined(separator: ", "))")
        _ = await waitUntil(timeout: .seconds(120)) { !process.isRunning }
    }
    #endif
}
#endif
