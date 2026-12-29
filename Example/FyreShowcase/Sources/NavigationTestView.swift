#if os(iOS)
import SwiftUI
import Synchronization
import FyreBridge
import FyreCraneMock
import FyreSwiftUI

/// Push navigation, inline destinations, title editing, long-list restoration, modal sheets, and native dialogs, for
/// `NavigationUITests`, `SheetsAndDialogsUITests`, and `AccessibilityUITests`.
struct NavigationTestView: View {
    static let launchArgument = "--navigation-test"
    private nonisolated static let site = URL(string: "https://fyre.local/")!

    @State private var session: FyreTabSession?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let session, session.canGoBack {
                    Button("Go Back") { session.goBack() }
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: 36)

            Divider()

            ZStack {
                if let session { FyreView(session: session) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task { session = try? await Self.open() }
    }

    private static func open() async throws -> FyreTabSession {
        let host = LocalVMLMockHost()
        let engine = FyreEngine(host: host)
        let dialogs = DialogTracker()

        host.registerRoute("/", vml: rootVML)
        host.registerRoute("/detail/1", vml: detail1VML)
        host.registerRoute("/detail/2", vml: detail2VML)
        host.registerRoute("/sheet", vml: sheetVML)
        host.registerRoute("/orders", vml: ordersVML)
        host.registerRoute("/order", vml: orderVML)

        host.onInput { [weak engine] host, tabID, event in
            guard let page = host.currentRoot(for: tabID) else { return }
            switch event {
            case .activate(let nodeID):
                guard let id = page.first(where: { $0.id == nodeID })?.attributes["id"] else { return }
                handleActivation(id, tabID: tabID, page: page, host: host, engine: engine, dialogs: dialogs)

            case .customEvent(let nodeID, "change", let json?, _):
                guard page.first(where: { $0.id == nodeID })?.attributes["id"] == "nav-detail-2",
                      let detail = try? JSONDecoder().decode(TitleChange.self, from: Data(json.utf8)),
                      detail.value != "Detail #1"
                else {
                    return
                }
                host.emitOps(tabID: tabID, ops: [.setAttribute(nodeID: nodeID, name: "title", value: detail.value)])

            default:
                break
            }
        }

        host.onDialogResponse { host, requestID, response in
            guard let pending = dialogs.take(requestID),
                  let page = host.currentRoot(for: pending.tabID)
            else {
                return
            }
            let summary: String = switch response {
            case .accepted(let text):
                if let text, !text.isEmpty { "accepted: \(text)" } else { "accepted" }
            case .dismissed:
                "dismissed"
            }
            if let op = page.textOp(for: "nav-dialog-status", text: "\(pending.kind) #\(requestID) -> \(summary)") {
                host.emitOps(tabID: pending.tabID, ops: [op])
            }
        }

        return try await engine.openTab(url: site)
    }

    private nonisolated static func handleActivation(
        _ id: String,
        tabID: FyreTabID,
        page: FyreSubtreeNode,
        host: LocalVMLMockHost,
        engine: FyreEngine?,
        dialogs: DialogTracker
    ) {
        switch id {
        case "btn-nav-detail-1":
            host.loadVML(detail1VML, into: tabID, url: site.appending(path: "detail/1"), presentationHint: .push)

        case "btn-nav-detail-2":
            host.loadVML(detail2VML, into: tabID, url: site.appending(path: "detail/2"), presentationHint: .push)

        case "btn-nav-sheet":
            host.loadVML(sheetVML, into: tabID, url: site.appending(path: "sheet"), presentationHint: .sheet)

        case "btn-nav-dismiss-sheet":
            Task { @MainActor [weak engine] in
                engine?.session(for: tabID)?.goBack()
            }

        case "btn-nav-memory":
            Task { @MainActor [weak engine] in
                engine?.handleMemoryPressure(.warning)
            }

        case "btn-dialog-alert":
            emitDialog(
                kind: .alert(message: "Hello from LocalVMLMockHost alert()!"),
                label: "alert()",
                tabID: tabID,
                page: page,
                host: host,
                dialogs: dialogs
            )

        case "btn-dialog-confirm":
            emitDialog(
                kind: .confirm(message: "Confirm native dialog action from VML?"),
                label: "confirm()",
                tabID: tabID,
                page: page,
                host: host,
                dialogs: dialogs
            )

        case "btn-dialog-prompt":
            emitDialog(
                kind: .prompt(
                    message: "Enter a custom tag for this showcase tab:",
                    defaultText: "Fyre SwiftUI"
                ),
                label: "prompt()",
                tabID: tabID,
                page: page,
                host: host,
                dialogs: dialogs
            )

        default:
            break
        }
    }

    private nonisolated static func emitDialog(
        kind: FyreDialogKind,
        label: String,
        tabID: FyreTabID,
        page: FyreSubtreeNode,
        host: LocalVMLMockHost,
        dialogs: DialogTracker
    ) {
        let requestID = dialogs.allocate(tabID: tabID, kind: label)
        if let op = page.textOp(for: "nav-dialog-status", text: "\(label) #\(requestID) pending") {
            host.emitOps(tabID: tabID, ops: [op])
        }
        host.emitDialog(FyreDialogRequest(id: requestID, tabID: tabID, kind: kind))
    }

    private nonisolated static let rootVML: String = """
    <NavigationStack id="preview-nav" navigationTitle="Navigation &amp; Sheets">
        <Form style='formStyle(.grouped).navigationTitle("Navigation &amp; Sheets")'>
            <Section>
                <Text template="header">Push Stack</Text>
                <Button id="btn-nav-detail-1" style="buttonStyle(.plain)">
                    <VStack alignment="leading" spacing="2" style="padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)">
                        <Text style="font(.body)">Detail Screen #1</Text>
                        <Text style="font(.caption).foregroundStyle(.secondary)">Push /detail/1 onto the stack</Text>
                    </VStack>
                </Button>
                <Button id="btn-nav-detail-2" style="buttonStyle(.plain)">
                    <VStack alignment="leading" spacing="2" style="padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)">
                        <Text style="font(.body)">Detail Screen #2</Text>
                        <Text style="font(.caption).foregroundStyle(.secondary)">Push /detail/2 with editable title</Text>
                    </VStack>
                </Button>
            </Section>

            <Section>
                <Text template="header">Declarative NavigationLink</Text>
                <NavigationLink id="nav-link-inline">
                    <VStack template="label" alignment="leading" spacing="2" style="padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)">
                        <Text style="font(.body)">Inline Client Destination</Text>
                        <Text style="font(.caption).foregroundStyle(.secondary)">Pushes template="destination" locally</Text>
                    </VStack>
                    <ScrollView template="destination" style='navigationTitle("Inline Destination")'>
                        <VStack spacing="12" style="padding(20)">
                            <Text style="font(.title2).bold()">Client-Only Destination</Text>
                        </VStack>
                    </ScrollView>
                </NavigationLink>
                <NavigationLink id="nav-link-orders" destination="/orders" style="buttonStyle(.plain)">
                    <VStack alignment="leading" spacing="2" style="padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)">
                        <Text style="font(.body)">Long List With a Note</Text>
                        <Text style="font(.caption).foregroundStyle(.secondary)">Preserves draft text and scroll position on back</Text>
                    </VStack>
                </NavigationLink>
            </Section>

            <Section>
                <Text template="header">Modal Presentation</Text>
                <Button id="btn-nav-sheet" style="buttonStyle(.plain)">
                    <VStack alignment="leading" spacing="2" style="padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)">
                        <Text style="font(.body)">Present Native Sheet</Text>
                        <Text style="font(.caption).foregroundStyle(.secondary)">Loads /sheet with presentationHint: .sheet</Text>
                    </VStack>
                </Button>
            </Section>

            <Section>
                <Text template="header">Native Dialog Bridge</Text>
                <HStack spacing="8" style="padding(.vertical, 4)">
                    <Button id="btn-dialog-alert" style="buttonStyle(.bordered)">
                        <Text>alert()</Text>
                    </Button>
                    <Button id="btn-dialog-confirm" style="buttonStyle(.bordered)">
                        <Text>confirm()</Text>
                    </Button>
                    <Button id="btn-dialog-prompt" style="buttonStyle(.bordered)">
                        <Text>prompt()</Text>
                    </Button>
                </HStack>
                <LabeledContent>
                    <Text template="label">Last Response</Text>
                    <Text id="nav-dialog-status" template="content" style="font(.callout).monospaced().foregroundStyle(.secondary)">none</Text>
                </LabeledContent>
            </Section>
        </Form>
    </NavigationStack>
    """

    private nonisolated static let detail1VML: String = """
    <NavigationStack id="preview-nav" navigationTitle="Detail #1">
        <ScrollView style='navigationTitle("Detail #1")'>
            <VStack spacing="12" style="padding(20)">
                <Text style="font(.title2).bold()">Detail Screen #1</Text>
            </VStack>
        </ScrollView>
    </NavigationStack>
    """

    private nonisolated static let detail2VML: String = """
    <NavigationStack id="preview-nav" navigationTitle="Detail #2">
        <ScrollView id="nav-detail-2" title="Detail #2" style='navigationTitle(editing: attr(title)).toolbarTitleDisplayMode(.inline)'>
            <VStack spacing="12" style="padding(20)">
                <Text style="font(.title2).bold()">Detail Screen #2</Text>
            </VStack>
        </ScrollView>
    </NavigationStack>
    """

    private nonisolated static let sheetVML: String = """
    <NavigationStack id="preview-nav" navigationTitle="Modal Sheet">
        <VStack spacing="16" style='padding(28).frame(minWidth: 300, idealWidth: 420, maxWidth: 480).navigationTitle("Modal Sheet")'>
            <Text style="font(.title2).bold()">Native Sheet Presentation</Text>
            <Button id="btn-nav-dismiss-sheet" style="buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 6)">
                <Text>Dismiss</Text>
            </Button>
        </VStack>
    </NavigationStack>
    """

    private nonisolated static let orderRows = (1...200).map {
        #"<NavigationLink destination="/order"><Text>Order \#($0)</Text></NavigationLink>"#
    }.joined()

    private nonisolated static let ordersVML: String = """
    <NavigationStack id="preview-nav" navigationTitle="Orders">
        <List id="nav-orders" style='navigationTitle("Orders")'>
            <Section>
                <Text template="header">Note</Text>
                <TextField id="nav-orders-note" prompt="Type a note" />
            </Section>
            <Section>
                <Text template="header">Orders</Text>
                \(orderRows)
            </Section>
        </List>
    </NavigationStack>
    """

    private nonisolated static let orderVML: String = """
    <NavigationStack id="preview-nav" navigationTitle="Order">
        <ScrollView style='navigationTitle("Order")'>
            <VStack spacing="12" style="padding(20)">
                <Text style="font(.title2).bold()">Now Go Back</Text>
                <Button id="btn-nav-memory" style="buttonStyle(.bordered)">
                    <Text>Let Memory Get Short</Text>
                </Button>
            </VStack>
        </ScrollView>
    </NavigationStack>
    """
}

private final class DialogTracker: Sendable {
    private struct State: Sendable {
        var nextID: UInt64 = 1
        var pending: [UInt64: (tabID: FyreTabID, kind: String)] = [:]
    }

    private let state = Mutex(State())

    func allocate(tabID: FyreTabID, kind: String) -> UInt64 {
        state.withLock {
            let id = $0.nextID
            $0.nextID &+= 1
            $0.pending[id] = (tabID: tabID, kind: kind)
            return id
        }
    }

    func take(_ requestID: UInt64) -> (tabID: FyreTabID, kind: String)? {
        state.withLock { $0.pending.removeValue(forKey: requestID) }
    }
}

private struct TitleChange: Decodable {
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
}
#endif
