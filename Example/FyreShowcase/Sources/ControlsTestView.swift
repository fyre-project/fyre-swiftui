#if os(iOS)
import SwiftUI
import Synchronization
import FyreBridge
import FyreCraneMock
import FyreSwiftUI

/// Counter diffs, a `<Menu>` with `accessibilityFocused`, a `<PasteButton>`, and a `scrollPosition` list, for
/// `CounterUITests`, `MenuUITests`, `LayoutUITests`, and `AccessibilityUITests`.
struct ControlsTestView: View {
    static let launchArgument = "--controls-test"
    private nonisolated static let site = URL(string: "https://fyre.local/")!

    @State private var session: FyreTabSession?

    var body: some View {
        ZStack {
            if let session { FyreView(session: session) }
        }
        .task { session = try? await Self.open() }
    }

    private static func open() async throws -> FyreTabSession {
        let host = LocalVMLMockHost()
        let counter = CounterTracker()
        host.registerRoute("/", vml: pageVML)
        host.onInput { host, tabID, event in
            guard let page = host.currentRoot(for: tabID) else { return }
            switch event {
            case .activate(let nodeID):
                guard let id = page.first(where: { $0.id == nodeID })?.attributes["id"] else { return }
                handleActivation(id, tabID: tabID, page: page, host: host, counter: counter)

            case .customEvent(let nodeID, "paste", let json, _):
                guard page.first(where: { $0.id == nodeID })?.attributes["id"] == "btn-system-paste",
                      let op = page.textOp(for: "paste-status", text: pastedSummary(json))
                else {
                    return
                }
                host.emitOps(tabID: tabID, ops: [op])

            case .customEvent(let nodeID, "change", let json?, _):
                guard page.first(where: { $0.id == nodeID })?.attributes["id"] == "layout-rows",
                      let detail = try? JSONDecoder().decode(RowChange.self, from: Data(json.utf8))
                else {
                    return
                }
                showRow(detail.value, tabID: tabID, page: page, host: host)

            default:
                break
            }
        }
        return try await FyreEngine(host: host).openTab(url: site)
    }

    private nonisolated static func handleActivation(
        _ id: String,
        tabID: FyreTabID,
        page: FyreSubtreeNode,
        host: LocalVMLMockHost,
        counter: CounterTracker
    ) {
        switch id {
        case "btn-counter-decrement":
            updateCounter(delta: -1, reset: false, tabID: tabID, page: page, host: host, counter: counter)
        case "btn-counter-increment":
            updateCounter(delta: 1, reset: false, tabID: tabID, page: page, host: host, counter: counter)
        case "btn-counter-sub-ten":
            updateCounter(delta: -10, reset: false, tabID: tabID, page: page, host: host, counter: counter)
        case "btn-counter-add-ten":
            updateCounter(delta: 10, reset: false, tabID: tabID, page: page, host: host, counter: counter)
        case "btn-counter-reset":
            updateCounter(delta: 0, reset: true, tabID: tabID, page: page, host: host, counter: counter)
        case "btn-menu-share":
            if let op = page.textOp(for: "menu-status", text: "Share selected") {
                host.emitOps(tabID: tabID, ops: [op])
            }
        case "btn-menu-duplicate":
            if let op = page.textOp(for: "menu-status", text: "Duplicate selected") {
                host.emitOps(tabID: tabID, ops: [op])
            }
        case "btn-menu-archive":
            if let op = page.textOp(for: "menu-status", text: "Archive selected") {
                host.emitOps(tabID: tabID, ops: [op])
            }
        case "btn-menu-delete":
            if let op = page.textOp(for: "menu-status", text: "Delete selected (destructive)") {
                host.emitOps(tabID: tabID, ops: [op])
            }
        case "btn-layout-row":
            showRow("layout-row-40", tabID: tabID, page: page, host: host)
        default:
            break
        }
    }

    private nonisolated static func updateCounter(
        delta: Int,
        reset: Bool,
        tabID: FyreTabID,
        page: FyreSubtreeNode,
        host: LocalVMLMockHost,
        counter: CounterTracker
    ) {
        let state = counter.apply(delta: delta, reset: reset)
        let word = state.interactions == 1 ? "interaction" : "interactions"
        let status = state.interactions == 0
            ? "Ready - 0 interactions"
            : "Synced via RenderCommit - \(state.interactions) \(word)"
        let ops = [
            page.textOp(for: "counter-value", text: "\(state.value)"),
            page.textOp(for: "counter-status", text: status),
        ].compactMap(\.self)
        if !ops.isEmpty { host.emitOps(tabID: tabID, ops: ops) }
    }

    private nonisolated static func showRow(
        _ row: String,
        tabID: FyreTabID,
        page: FyreSubtreeNode,
        host: LocalVMLMockHost
    ) {
        let number = row.replacing("layout-row-", with: "")
        let ops = [
            page.attributeOp(for: "layout-rows", name: "row", value: row),
            page.textOp(for: "layout-top-row", text: "Row \(number) is at the top"),
        ].compactMap(\.self)
        if !ops.isEmpty { host.emitOps(tabID: tabID, ops: ops) }
    }

    private nonisolated static func pastedSummary(_ detailJSON: String?) -> String {
        guard let detailJSON,
              let detail = try? JSONDecoder().decode(PasteDetail.self, from: Data(detailJSON.utf8)),
              let text = detail.text?.first, !text.isEmpty
        else {
            return "Pasted empty clipboard"
        }
        return "Pasted: \(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))"
    }

    private nonisolated static let layoutRows = (1...100).map {
        #"<Text id="layout-row-\#($0)" style="frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)">Row \#($0)</Text>"#
    }.joined()

    private nonisolated static let pageVML: String = """
    <ScrollView>
        <VStack spacing="20" style="padding(20).padding(.bottom, 40).frame(maxWidth: 640).frame(maxWidth: .infinity)">
            <VStack alignment="leading" spacing="6" style="frame(maxWidth: .infinity, alignment: .leading)">
                <Text style="font(.title).bold()">Counter</Text>
                <Text style="font(.subheadline).foregroundStyle(.secondary)">Atomic RenderOp.setText diffs</Text>
            </VStack>

            <VStack spacing="16" style="padding(20).frame(maxWidth: .infinity).background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 16))">
                <VStack spacing="6">
                    <Text id="counter-value" style="font(Font.system(size: 64, weight: .semibold, design: .rounded)).monospacedDigit()">0</Text>
                    <Text id="counter-status" style="font(.callout).foregroundStyle(.secondary)">Ready - 0 interactions</Text>
                </VStack>

                <HStack spacing="12">
                    <Button id="btn-counter-decrement" style="buttonStyle(.bordered).controlSize(.large).buttonBorderShape(.capsule)">
                        <Label systemImage="minus">
                            <Text>-1</Text>
                        </Label>
                    </Button>
                    <Button id="btn-counter-increment" style="buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule)">
                        <Label systemImage="plus">
                            <Text>+1</Text>
                        </Label>
                    </Button>
                </HStack>

                <HStack spacing="10">
                    <Button id="btn-counter-sub-ten" style="buttonStyle(.bordered)">
                        <Label systemImage="backward.fill">
                            <Text>-10</Text>
                        </Label>
                    </Button>
                    <Button id="btn-counter-add-ten" style="buttonStyle(.bordered)">
                        <Label systemImage="forward.fill">
                            <Text>+10</Text>
                        </Label>
                    </Button>
                    <Spacer />
                    <Button id="btn-counter-reset" role="destructive" style="buttonStyle(.borderless)">
                        <Label systemImage="arrow.counterclockwise">
                            <Text>Reset</Text>
                        </Label>
                    </Button>
                </HStack>
            </VStack>

            <VStack alignment="leading" spacing="12" style="padding(16).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 16))">
                <Text style="font(.headline)">Menu</Text>
                <HStack>
                    <Menu>
                        <Label template="label" systemImage="ellipsis.circle">
                            <Text>Choose Action</Text>
                        </Label>
                        <Button id="btn-menu-share">
                            <Label systemImage="square.and.arrow.up">
                                <Text>Share</Text>
                            </Label>
                        </Button>
                        <Button id="btn-menu-duplicate" style="accessibilityFocused(attr(isFocused))">
                            <Label systemImage="doc.on.doc">
                                <Text>Duplicate</Text>
                            </Label>
                        </Button>
                        <Button id="btn-menu-archive">
                            <Label systemImage="archivebox">
                                <Text>Archive</Text>
                            </Label>
                        </Button>
                        <Divider />
                        <Button id="btn-menu-delete" role="destructive">
                            <Label systemImage="trash">
                                <Text>Delete</Text>
                            </Label>
                        </Button>
                    </Menu>
                    <Spacer />
                </HStack>
                <Text id="menu-status" style="font(.caption).monospaced().foregroundStyle(.secondary)">Last menu action: None</Text>
            </VStack>

            <VStack alignment="leading" spacing="12" style="padding(16).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 16))">
                <Text style="font(.headline)">Paste</Text>
                <PasteButton id="btn-system-paste" />
                <Text id="paste-status" style="font(.caption).monospaced().foregroundStyle(.secondary)">Nothing pasted yet</Text>
            </VStack>

            <VStack alignment="leading" spacing="10" style="padding(16).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 16))">
                <Text style="font(.headline)">Scroll Position</Text>
                <HStack>
                    <Text id="layout-top-row" style="font(.subheadline).monospacedDigit()">Row 1 is at the top</Text>
                    <Spacer />
                    <Button id="btn-layout-row" style="buttonStyle(.bordered).controlSize(.small)">Go to Row 40</Button>
                </HStack>
                <ScrollView id="layout-rows" row="layout-row-1" style='scrollPosition(id: attr(row), anchor: .top).frame(height: 200).accessibilityIdentifier("layout-rows")'>
                    <LazyVStack alignment="leading" spacing="0" style="scrollTargetLayout()">
                        \(layoutRows)
                    </LazyVStack>
                </ScrollView>
            </VStack>
        </VStack>
    </ScrollView>
    """
}

private final class CounterTracker: Sendable {
    struct Snapshot: Sendable {
        var value = 0
        var interactions = 0
    }

    private let state = Mutex(Snapshot())

    func apply(delta: Int, reset: Bool) -> Snapshot {
        state.withLock {
            if reset {
                $0.value = 0
                $0.interactions = 0
            } else {
                $0.value += delta
                $0.interactions += 1
            }
            return $0
        }
    }
}

private struct PasteDetail: Decodable {
    let text: [String]?
}

private struct RowChange: Decodable {
    let value: String
}

private extension FyreSubtreeNode {
    func first(where fits: (FyreSubtreeNode) -> Bool) -> FyreSubtreeNode? {
        var waiting = [self]
        while let node = waiting.popLast() {
            if fits(node) { return node }
            waiting += node.children.reversed()
        }
        return nil
    }

    func textOp(for id: String, text: String) -> RenderOp? {
        guard let child = first(where: { $0.attributes["id"] == id })?.children.first(where: { $0.kind == .text }) else {
            return nil
        }
        return .setText(nodeID: child.id, text: text)
    }

    func attributeOp(for id: String, name: String, value: String) -> RenderOp? {
        guard let node = first(where: { $0.attributes["id"] == id }) else { return nil }
        return .setAttribute(nodeID: node.id, name: name, value: value)
    }
}
#endif
