#if os(iOS)
import SwiftUI
import Synchronization
import FyreBridge
import FyreCraneMock
import FyreSwiftUI

/// Form controls, a host-state mirror, hardware key echo, and a `<WebForm>` backed by a local route, for `FormsUITests`
/// and `AccessibilityUITests`.
struct FormsTestView: View {
    static let launchArgument = "--forms-test"
    private nonisolated static let site = URL(string: "https://fyre.local/")!
    private nonisolated static let initialText = "Fyre SwiftUI"

    @State private var session: FyreTabSession?

    var body: some View {
        ZStack {
            if let session { FyreView(session: session) }
        }
        .task { session = try? await Self.open() }
    }

    private static func open() async throws -> FyreTabSession {
        let host = LocalVMLMockHost()
        let members = MemberCounter()
        host.registerDynamicRoute("/") { request in
            guard request.method == "POST" else { return .vml(vml(SignUp())) }
            let data = Dictionary(request.formData.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
            let name = data["name", default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty || name.lowercased() == "fyre" {
                let problem = name.isEmpty ? "Please enter a name." : "\u{201C}\(name)\u{201D} is taken. Please choose another name."
                return .vml(vml(SignUp(name: name, answer: problem, isWrong: true)), status: 422)
            }
            let news = data["news"] == nil ? "There is no newsletter for you." : "The newsletter comes weekly."
            let answer = "Welcome, \(name)! You are member number \(members.next()). \(news)"
            return .vml(vml(SignUp(answer: answer)))
        }
        host.onInput { host, tabID, event in
            guard let page = host.currentRoot(for: tabID) else { return }
            switch event {
            case .key(_, let key, _, isDown: true, _):
                if let op = page.textOp(for: "sync-key", text: key) {
                    host.emitOps(tabID: tabID, ops: [op])
                }

            case .activate(let nodeID):
                guard page.first(where: { $0.id == nodeID })?.attributes["id"] == "btn-forms-reset" else { return }
                host.loadVML(vml(SignUp()), into: tabID, url: site, presentationHint: .replace)

            case .editControl(let nodeID, let state, _, _, _):
                guard let id = page.first(where: { $0.id == nodeID })?.attributes["id"] else { return }
                let ops = editOps(for: id, state: state, in: page)
                if !ops.isEmpty { host.emitOps(tabID: tabID, ops: ops) }

            case .customEvent(let nodeID, "selectionchange", let json?, _):
                guard page.first(where: { $0.id == nodeID })?.attributes["id"] == "form-textfield",
                      let detail = try? JSONDecoder().decode(SelectionChange.self, from: Data(json.utf8)),
                      let op = page.textOp(for: "sync-cursor", text: "\(detail.selectionEnd)")
                else {
                    return
                }
                host.emitOps(tabID: tabID, ops: [op])

            default:
                break
            }
        }
        return try await FyreEngine(host: host).openTab(url: site)
    }

    private nonisolated static func editOps(
        for id: String,
        state: FyreControlState,
        in page: FyreSubtreeNode
    ) -> [RenderOp] {
        switch (id, state) {
        case ("form-textfield", .text(let value, _, _)):
            return [page.textOp(for: "sync-textfield", text: value.isEmpty ? "(empty)" : value)].compactMap(\.self)
        case ("form-securefield", .text(let value, _, _)):
            return [page.textOp(for: "sync-securefield", text: "\(value.count) chars")].compactMap(\.self)
        case ("form-toggle", .checked(let isOn)):
            return [page.textOp(for: "sync-toggle", text: isOn ? "true" : "false")].compactMap(\.self)
        case ("form-slider", .numeric(let value, _, _, _)):
            return [page.textOp(for: "sync-slider", text: String(format: "%.0f", value))].compactMap(\.self)
        case ("form-stepper", .numeric(let value, _, _, _)):
            let count = Int(value.rounded())
            return [
                page.textOp(for: "sync-stepper", text: "\(count)"),
                page.textOp(for: "form-stepper-label", text: "Batch Size: \(count)"),
            ].compactMap(\.self)
        case ("form-picker", .selection(let values)):
            return [page.textOp(for: "sync-picker", text: values.first ?? "(none)")].compactMap(\.self)
        case ("form-picker-segmented", .selection(let values)):
            return [page.textOp(for: "sync-picker-segmented", text: values.first ?? "(none)")].compactMap(\.self)
        default:
            return []
        }
    }

    private nonisolated static func vml(_ signUp: SignUp) -> String {
        let form = """
        <WebForm action="/" method="post">
            <Section>
                <Text template="header">A Form and Its Server</Text>
                <TextField id="signup-name" name="name" text="\(escape(signUp.name))" prompt="Name" style="autocorrectionDisabled()" required="true">
                    <Text>Name</Text>
                </TextField>
                <Toggle id="signup-news" name="news" isOn="true">
                    <Text>Newsletter</Text>
                </Toggle>
                <Text id="signup-answer" style="font(.callout).foregroundStyle(\(signUp.isWrong ? ".red" : ".secondary"))">\(escape(signUp.answer ?? "Try the name \u{201C}fyre\u{201D}, too. It is taken."))</Text>
                <Button id="signup-send" type="submit" style="keyboardShortcut(.defaultAction)">
                    <Text>Sign Up</Text>
                </Button>
                <Button id="signup-reset" type="reset">
                    <Text>Start Again</Text>
                </Button>
            </Section>
        </WebForm>
        """
        return """
        <Form style="formStyle(.grouped)">
            \(signUp.isAtTop ? form : "")
            <Section>
                <Text template="header">Text Inputs</Text>
                <TextField id="form-textfield" text="\(initialText)" prompt="Enter display name">
                    <Text>Display Name</Text>
                </TextField>
                <SecureField id="form-securefield" text="" prompt="Enter passphrase">
                    <Text>Passphrase</Text>
                </SecureField>
            </Section>

            <Section>
                <Text template="header">Preferences &amp; Controls</Text>
                <Toggle id="form-toggle" isOn="true">
                    <Text>Live Sync Enabled</Text>
                </Toggle>
                <Slider id="form-slider" value="42" min="0" max="100" step="1">
                    <Text template="label">Opacity</Text>
                    <Text template="minimumValueLabel">0</Text>
                    <Text template="maximumValueLabel">100</Text>
                </Slider>
                <Stepper id="form-stepper" value="3" min="0" max="20" step="1">
                    <Text id="form-stepper-label">Batch Size: 3</Text>
                </Stepper>
                <Picker id="form-picker" selection="swiftui">
                    <Text template="label">Render Target</Text>
                    <Group template="content">
                        <Text tag="swiftui">SwiftUI</Text>
                        <Text tag="metal">Metal</Text>
                        <Text tag="canvas">Canvas</Text>
                    </Group>
                </Picker>
                <Picker id="form-picker-segmented" selection="system" style="pickerStyle(.segmented)">
                    <Text template="label">Appearance</Text>
                    <Group template="content">
                        <Text tag="system">System</Text>
                        <Text tag="light">Light</Text>
                        <Text tag="dark">Dark</Text>
                    </Group>
                </Picker>
            </Section>

            <Section>
                <Text template="header">Host State Mirror</Text>
                <LabeledContent>
                    <Text template="label">Display Name</Text>
                    <Text id="sync-textfield" template="content" style="font(.callout).monospaced().foregroundStyle(.secondary)">\(initialText)</Text>
                </LabeledContent>
                <LabeledContent>
                    <Text template="label">Passphrase</Text>
                    <Text id="sync-securefield" template="content" style="font(.callout).monospaced().foregroundStyle(.secondary)">0 chars</Text>
                </LabeledContent>
                <LabeledContent>
                    <Text template="label">Live Sync</Text>
                    <Text id="sync-toggle" template="content" style="font(.callout).monospaced().foregroundStyle(.secondary)">true</Text>
                </LabeledContent>
                <LabeledContent>
                    <Text template="label">Opacity</Text>
                    <Text id="sync-slider" template="content" style="font(.callout).monospaced().foregroundStyle(.secondary)">42</Text>
                </LabeledContent>
                <LabeledContent>
                    <Text template="label">Batch Size</Text>
                    <Text id="sync-stepper" template="content" style="font(.callout).monospaced().foregroundStyle(.secondary)">3</Text>
                </LabeledContent>
                <LabeledContent>
                    <Text template="label">Render Target</Text>
                    <Text id="sync-picker" template="content" style="font(.callout).monospaced().foregroundStyle(.secondary)">swiftui</Text>
                </LabeledContent>
                <LabeledContent>
                    <Text template="label">Appearance</Text>
                    <Text id="sync-picker-segmented" template="content" style="font(.callout).monospaced().foregroundStyle(.secondary)">system</Text>
                </LabeledContent>
                <LabeledContent>
                    <Text template="label">Cursor</Text>
                    <Text id="sync-cursor" template="content" style="font(.callout).monospaced().foregroundStyle(.secondary)">none</Text>
                </LabeledContent>
                <LabeledContent>
                    <Text template="label">Last Key</Text>
                    <Text id="sync-key" template="content" style="font(.callout).monospaced().foregroundStyle(.secondary)">none</Text>
                </LabeledContent>
            </Section>

            <Section>
                <HStack>
                    <Spacer />
                    <Button id="btn-forms-reset" role="destructive" style="buttonStyle(.bordered)">
                        <Label systemImage="arrow.counterclockwise">
                            <Text>Reset All Controls</Text>
                        </Label>
                    </Button>
                </HStack>
            </Section>

            \(signUp.isAtTop ? "" : form)
        </Form>
        """
    }

    private nonisolated static func escape(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing("\"", with: "&quot;")
    }
}

private final class MemberCounter: Sendable {
    private let count = Mutex(0)

    func next() -> Int {
        count.withLock {
            $0 += 1
            return $0
        }
    }
}

private struct SignUp: Sendable {
    var name = ""
    var answer: String?
    var isWrong = false

    var isAtTop: Bool { answer != nil }
}

private struct SelectionChange: Decodable {
    let selectionEnd: Int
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
