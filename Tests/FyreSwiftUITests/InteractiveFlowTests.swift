import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

@Suite("Interactive VML Flows, Forms, Collections & Transitions", .oneAtATime)
@MainActor
struct InteractiveFlowTests {
    // MARK: - Subtree Helpers

    private nonisolated static func findElement(_ elementID: String, in root: FyreSubtreeNode) -> FyreSubtreeNode? {
        var stack: [FyreSubtreeNode] = [root]
        while let current = stack.popLast() {
            if current.kind == .element && current.attributes["id"] == elementID {
                return current
            }
            for child in current.children.reversed() {
                stack.append(child)
            }
        }
        return nil
    }

    private nonisolated static func elementID(for targetID: FyreNodeID, in root: FyreSubtreeNode) -> String? {
        var stack: [FyreSubtreeNode] = [root]
        while let current = stack.popLast() {
            if current.id == targetID { return current.attributes["id"] }
            stack.append(contentsOf: current.children)
        }
        return nil
    }

    private nonisolated static func textUpdateOp(elementID: String, text: String, in root: FyreSubtreeNode) -> RenderOp? {
        guard let element = findElement(elementID, in: root) else { return nil }
        if let textChild = element.children.first(where: { $0.kind == .text }) {
            return .setText(nodeID: textChild.id, text: text)
        }
        return .setAttribute(nodeID: element.id, name: "verbatim", value: text)
    }

    private nonisolated static func attributeUpdateOp(elementID: String, name: String, value: String, in root: FyreSubtreeNode) -> RenderOp? {
        guard let element = findElement(elementID, in: root) else { return nil }
        return .setAttribute(nodeID: element.id, name: name, value: value)
    }

    private nonisolated static func vmlEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func waitUntil(
        sourceLocation: SourceLocation = #_sourceLocation,
        condition: @MainActor () -> Bool
    ) async throws {
        let isMet = await FyreTestSupport.waitUntil(condition: condition)
        try #require(isMet, "Timed out waiting for condition", sourceLocation: sourceLocation)
    }

    // MARK: - Script View Transitions

    @Test("A page script opens the next page as a push, on a sheet, as a cover, in place, and at the start")
    func scriptViewTransitionsOpenPushSheetCoverInPlaceAndPopToRoot() async throws {
        let startPath = "/start"
        let transitionsPath = "/transitions"
        let nextPath = "/next"

        let startVML = """
        <NavigationStack id="nav-root">
            <VStack>
                <NavigationLink id="nav-link-transitions" destination="\(transitionsPath)">
                    <Text>Transitions</Text>
                </NavigationLink>
            </VStack>
        </NavigationStack>
        """
        let transitionsVML = """
        <NavigationStack id="nav-root">
            <VStack>
                <Button id="btn-open-push"><Text>Push</Text></Button>
                <Button id="btn-open-sheet"><Text>Sheet</Text></Button>
                <Button id="btn-open-fullScreenCover"><Text>Cover</Text></Button>
                <Button id="btn-open-popToRoot"><Text>Pop to Root</Text></Button>
                <Button id="btn-open-in-place"><Text>In Place</Text></Button>
            </VStack>
        </NavigationStack>
        """
        let nextVML = """
        <NavigationStack id="nav-root">
            <VStack>
                <Button id="btn-back"><Text>Go Back</Text></Button>
            </VStack>
        </NavigationStack>
        """

        let host = LocalVMLMockHost()
        host.registerRoute(startPath, vml: startVML)
        host.registerRoute(transitionsPath, vml: transitionsVML)
        host.registerRoute(nextPath, vml: nextVML)

        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local\(startPath)"))
        try await waitUntil { session.store.root?.descendant(withID: "nav-link-transitions") != nil }

        host.onInput { host, tabID, event in
            guard case .activate(let nodeID) = event,
                  let root = host.currentRoot(for: tabID),
                  let tappedID = Self.elementID(for: nodeID, in: root)
            else {
                return
            }

            if tappedID.hasPrefix("btn-open-") {
                let type = String(tappedID.dropFirst("btn-open-".count))
                guard case .value(let transition) = host.runScript("document.startViewTransition", [type], in: tabID) else {
                    return
                }
                let address = type == "popToRoot" ? startPath : nextPath
                host.runScript("location.assign", [address], in: tabID)
                host.runScript("transition.updateCallbackDone", [transition], in: tabID)
            } else if tappedID == "btn-back" {
                Task { @MainActor in
                    session.goBack()
                }
            }
        }

        let navigation = session.navigation
        func press(_ id: String, until condition: @MainActor () -> Bool) async throws {
            let node = try #require(session.store.root?.descendant(withID: id))
            session.activate(node.id)
            try await waitUntil(condition: condition)
        }
        func path() -> [String] { navigation.path.map { navigation.current($0).url.path } }

        try await press("nav-link-transitions") { path() == [transitionsPath] }

        try await press("btn-open-push") { path() == [transitionsPath, nextPath] }
        try await press("btn-back") { path() == [transitionsPath] && session.url?.path == transitionsPath }
        try await press("btn-open-sheet") { navigation.modals.last?.url.path == nextPath && session.url?.path == nextPath }
        #expect(navigation.modals.map(\.presentationHint) == [.sheet])
        try await press("btn-back") { navigation.modals.isEmpty && session.url?.path == transitionsPath }
        try await press("btn-open-fullScreenCover") { navigation.modals.last?.url.path == nextPath && session.url?.path == nextPath }
        #expect(navigation.modals.map(\.presentationHint) == [.fullScreenCover])
        try await press("btn-back") { navigation.modals.isEmpty && session.url?.path == transitionsPath }
        try await press("btn-open-in-place") { path() == [nextPath] }
        try await press("btn-back") { path() == [transitionsPath] && session.url?.path == transitionsPath }
        try await press("btn-open-popToRoot") { path().isEmpty && session.url?.path == startPath }
        #expect(!session.canGoBack)

        await engine.shutdown()
    }

    // MARK: - Navigation Stack, Modal Sheet & Dialog Responses

    @Test("Navigation stack, modal sheet, and dialog response callbacks update live status")
    func navigationStackModalSheetAndDialogResponsesWorkEndToEnd() async throws {
        let navURL = try #require(URL(string: "https://fyre.local/nav"))
        let detail1URL = try #require(URL(string: "https://fyre.local/detail/1"))
        let detail2URL = try #require(URL(string: "https://fyre.local/detail/2"))
        let sheetURL = try #require(URL(string: "https://fyre.local/sheet"))

        let rootVML = """
        <NavigationStack id="nav-stack">
            <VStack>
                <Button id="btn-detail-1"><Text>Detail 1</Text></Button>
                <Button id="btn-sheet"><Text>Sheet</Text></Button>
                <Button id="btn-dialog-alert"><Text>Alert</Text></Button>
                <Button id="btn-dialog-confirm"><Text>Confirm</Text></Button>
                <Button id="btn-dialog-prompt"><Text>Prompt</Text></Button>
                <Text id="dialog-status">none</Text>
            </VStack>
        </NavigationStack>
        """
        let detail1VML = """
        <NavigationStack id="nav-stack">
            <VStack>
                <Button id="btn-detail-2"><Text>Detail 2</Text></Button>
            </VStack>
        </NavigationStack>
        """
        let detail2VML = """
        <NavigationStack id="nav-stack">
            <VStack>
                <Button id="btn-pop-root"><Text>Pop to Root</Text></Button>
            </VStack>
        </NavigationStack>
        """
        let sheetVML = """
        <NavigationStack id="nav-stack">
            <VStack>
                <Button id="btn-dismiss-sheet"><Text>Dismiss</Text></Button>
            </VStack>
        </NavigationStack>
        """

        struct DialogTracker: Sendable {
            var nextID: UInt64 = 1
            var pending: [UInt64: (tabID: FyreTabID, label: String)] = [:]
        }

        let dialogs = Mutex(DialogTracker())
        let host = LocalVMLMockHost()
        host.registerRoute("/nav", vml: rootVML)
        host.registerRoute("/detail/1", vml: detail1VML)
        host.registerRoute("/detail/2", vml: detail2VML)
        host.registerRoute("/sheet", vml: sheetVML)

        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: navURL)
        try await waitUntil { session.store.root?.descendant(withID: "btn-detail-1") != nil }

        host.onInput { host, tabID, event in
            guard case .activate(let nodeID) = event,
                  let root = host.currentRoot(for: tabID),
                  let tappedID = Self.elementID(for: nodeID, in: root)
            else {
                return
            }

            switch tappedID {
            case "btn-detail-1":
                host.loadVML(detail1VML, into: tabID, url: detail1URL, presentationHint: .push)
            case "btn-detail-2":
                host.loadVML(detail2VML, into: tabID, url: detail2URL, presentationHint: .push)
            case "btn-pop-root":
                host.loadVML(rootVML, into: tabID, url: navURL, presentationHint: .popToRoot)
            case "btn-sheet":
                host.loadVML(sheetVML, into: tabID, url: sheetURL, presentationHint: .sheet)
            case "btn-dismiss-sheet":
                Task { @MainActor in session.goBack() }
            case "btn-dialog-alert":
                let id = dialogs.withLock { tracker -> UInt64 in
                    let id = tracker.nextID
                    tracker.nextID += 1
                    tracker.pending[id] = (tabID, "alert()")
                    return id
                }
                host.emitDialog(FyreDialogRequest(id: id, tabID: tabID, kind: .alert(message: "Hello")))
            case "btn-dialog-confirm":
                let id = dialogs.withLock { tracker -> UInt64 in
                    let id = tracker.nextID
                    tracker.nextID += 1
                    tracker.pending[id] = (tabID, "confirm()")
                    return id
                }
                host.emitDialog(FyreDialogRequest(id: id, tabID: tabID, kind: .confirm(message: "Confirm?")))
            case "btn-dialog-prompt":
                let id = dialogs.withLock { tracker -> UInt64 in
                    let id = tracker.nextID
                    tracker.nextID += 1
                    tracker.pending[id] = (tabID, "prompt()")
                    return id
                }
                host.emitDialog(FyreDialogRequest(id: id, tabID: tabID, kind: .prompt(message: "Tag?", defaultText: "Fyre")))
            default:
                break
            }
        }

        host.onDialogResponse { host, requestID, response in
            guard let info = dialogs.withLock({ $0.pending.removeValue(forKey: requestID) }),
                  let root = host.currentRoot(for: info.tabID)
            else {
                return
            }
            let summary: String
            switch response {
            case .accepted(let text):
                summary = text.map { "\(info.label) accepted: \($0)" } ?? "\(info.label) accepted"
            case .dismissed:
                summary = "\(info.label) dismissed"
            }
            if let op = Self.textUpdateOp(elementID: "dialog-status", text: summary, in: root) {
                host.emitOps(tabID: info.tabID, ops: [op])
            }
        }

        // Push /detail/1 -> /detail/2 -> popToRoot
        session.activate(try #require(session.store.root?.descendant(withID: "btn-detail-1")).id)
        try await waitUntil { session.navigation.path.count == 1 }

        session.activate(try #require(session.store.root?.descendant(withID: "btn-detail-2")).id)
        try await waitUntil { session.navigation.path.count == 2 }

        session.activate(try #require(session.store.root?.descendant(withID: "btn-pop-root")).id)
        try await waitUntil { session.navigation.path.isEmpty }

        // Present modal sheet and dismiss back to root
        session.activate(try #require(session.store.root?.descendant(withID: "btn-sheet")).id)
        try await waitUntil { !session.navigation.modals.isEmpty }

        session.activate(try #require(session.store.root?.descendant(withID: "btn-dismiss-sheet")).id)
        try await waitUntil {
            session.navigation.modals.isEmpty
                && session.store.root?.descendant(withID: "btn-dialog-prompt") != nil
        }

        // Prompt -> accepted with text
        session.activate(try #require(session.store.root?.descendant(withID: "btn-dialog-prompt")).id)
        try await waitUntil { session.activeDialog != nil }
        session.respondToDialog(.accepted(text: "Rocket"))
        try await waitUntil {
            session.store.root?.descendant(withID: "dialog-status")?.textContent.contains("accepted: Rocket") == true
        }

        // Confirm -> dismissed
        session.activate(try #require(session.store.root?.descendant(withID: "btn-dialog-confirm")).id)
        try await waitUntil { session.activeDialog != nil }
        session.respondToDialog(.dismissed)
        try await waitUntil {
            session.store.root?.descendant(withID: "dialog-status")?.textContent.contains("dismissed") == true
        }

        // Alert -> accepted
        session.activate(try #require(session.store.root?.descendant(withID: "btn-dialog-alert")).id)
        try await waitUntil { session.activeDialog != nil }
        session.respondToDialog(.accepted(text: nil))
        try await waitUntil {
            session.store.root?.descendant(withID: "dialog-status")?.textContent.contains("accepted") == true
        }

        await engine.shutdown()
    }

    // MARK: - Forms, Buttons/Menus & Indicators

    #if !os(tvOS)
    @Test("Forms, Buttons/Menus, WebForm submission, and Indicators synchronize state end-to-end")
    func formsButtonsAndIndicatorsWorkEndToEnd() async throws {
        let buttonsVML = """
        <ScrollView>
            <VStack spacing="12">
                <Button id="btn-demo-prominent" style="buttonStyle(.borderedProminent)">
                    <Text>Prominent</Text>
                </Button>
                <Text id="buttons-last-action">idle</Text>

                <ControlGroup>
                    <Button id="btn-cg-bold"><Text>Bold</Text></Button>
                    <Button id="btn-cg-italic"><Text>Italic</Text></Button>
                </ControlGroup>
                <Text id="buttons-cg-status">None</Text>

                <Menu>
                    <Text template="label">Actions</Text>
                    <Button id="btn-menu-share"><Text>Share</Text></Button>
                </Menu>
                <Text id="buttons-menu-status">None</Text>

                <Toggle id="toggle-buttons-disabled" isOn="false">
                    <Text>Disable Target</Text>
                </Toggle>
                <Button id="btn-disabled-target" style="buttonStyle(.borderedProminent).disabled(false)">
                    <Text>Submit</Text>
                </Button>
            </VStack>
        </ScrollView>
        """

        struct FormsPage: Sendable {
            static func vml(name: String = "", answer: String = "Enter a name") -> String {
                """
                <Form style="formStyle(.grouped)">
                    <Section>
                        <TextField id="form-textfield" text="Fyre" prompt="Display Name"><Text>Display Name</Text></TextField>
                        <SecureField id="form-securefield" text="" prompt="Passphrase"><Text>Passphrase</Text></SecureField>
                        <TextEditor id="form-texteditor" text="Notes" />
                        <Toggle id="form-toggle" isOn="true"><Text>Live Sync</Text></Toggle>
                        <Slider id="form-slider" value="42" min="0" max="100" step="1"><Text template="label">Opacity</Text></Slider>
                        <Stepper id="form-stepper" value="3" min="0" max="20" step="1"><Text id="form-stepper-label">Batch Size: 3</Text></Stepper>
                        <Picker id="form-picker" selection="swiftui">
                            <Text template="label">Render Target</Text>
                            <Group template="content">
                                <Text tag="swiftui">SwiftUI</Text>
                                <Text tag="metal">Metal</Text>
                            </Group>
                        </Picker>
                        <Picker id="form-picker-segmented" selection="system" style="pickerStyle(.segmented)">
                            <Text template="label">Appearance</Text>
                            <Group template="content">
                                <Text tag="system">System</Text>
                                <Text tag="dark">Dark</Text>
                            </Group>
                        </Picker>
                        <DatePicker id="form-datepicker" selection="2026-12-09" displayedComponents="date"><Text>Target Release</Text></DatePicker>
                        <ColorPicker id="form-colorpicker" selection="#3b82f6" supportsOpacity="true"><Text>Accent Color</Text></ColorPicker>
                    </Section>
                    <Section>
                        <Text id="sync-textfield">Fyre</Text>
                        <Text id="sync-securefield">0 chars</Text>
                        <Text id="sync-texteditor">5 chars</Text>
                        <Text id="sync-toggle">true</Text>
                        <Text id="sync-slider">42</Text>
                        <Text id="sync-stepper">3</Text>
                        <Text id="sync-picker">swiftui</Text>
                        <Text id="sync-picker-segmented">system</Text>
                        <Text id="sync-datepicker">2026-12-09</Text>
                        <Text id="sync-colorpicker">#3b82f6</Text>
                    </Section>
                    <WebForm action="/forms" method="post">
                        <Section>
                            <TextField id="signup-name" name="name" text="\(InteractiveFlowTests.vmlEscape(name))" prompt="Name"><Text>Name</Text></TextField>
                            <Toggle id="signup-news" name="news" isOn="true"><Text>Newsletter</Text></Toggle>
                            <Text id="signup-answer">\(InteractiveFlowTests.vmlEscape(answer))</Text>
                            <Button id="signup-send" type="submit"><Text>Sign Up</Text></Button>
                        </Section>
                    </WebForm>
                </Form>
                """
            }
        }

        let indicatorsVML = """
        <ScrollView>
            <VStack spacing="12">
                <Text id="ind-progress-label">65%</Text>
                <ProgressView id="ind-progress" value="0.65" total="1.0" style="progressViewStyle(.linear)" />
                <Button id="btn-prog-plus"><Text>+15%</Text></Button>
                <Button id="btn-prog-complete"><Text>100%</Text></Button>

                <Slider id="ind-gauge-slider" value="72" min="0" max="100" step="1"><Text template="label">Gauge</Text></Slider>
                <Gauge id="ind-gauge-linear" value="72" min="0" max="100" style="gaugeStyle(.accessoryLinear)">
                    <Text template="label">Load</Text>
                    <Text id="ind-gauge-val-1" template="currentValueLabel">72</Text>
                </Gauge>
                <Gauge id="ind-gauge-circular" value="72" min="0" max="100" style="gaugeStyle(.accessoryCircular)">
                    <Text template="label">CPU</Text>
                    <Text id="ind-gauge-val-2" template="currentValueLabel">72</Text>
                </Gauge>
                <Gauge id="ind-gauge-capacity" value="72" min="0" max="100" style="gaugeStyle(.linearCapacity)">
                    <Text template="label">Capacity</Text>
                    <Text id="ind-gauge-val-3" template="currentValueLabel">72</Text>
                </Gauge>

                <ContentUnavailableView systemImage="wifi.slash" description="Offline">
                    <Text>You Are Offline</Text>
                    <VStack template="actions">
                        <Button id="btn-ind-retry"><Text>Retry</Text></Button>
                        <Text id="ind-retry-status">Idle - 0 retries</Text>
                    </VStack>
                </ContentUnavailableView>
            </VStack>
        </ScrollView>
        """

        struct InteractiveControlsState: Sendable {
            var formatting: Set<String> = []
            var memberCount = 0
            var progress = 0.65
            var retryCount = 0
        }

        let stateBox = Mutex(InteractiveControlsState())
        let host = LocalVMLMockHost()
        host.registerRoute("/buttons", vml: buttonsVML)
        host.registerDynamicRoute("/forms") { request in
            guard request.method == "POST" else { return .vml(FormsPage.vml()) }
            let fields = Dictionary(request.formData.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
            let name = fields["name", default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty || name.lowercased() == "fyre" {
                return .vml(FormsPage.vml(name: name, answer: "Please choose another name."), status: 422)
            }
            let memberNumber = stateBox.withLock { state -> Int in
                state.memberCount += 1
                return state.memberCount
            }
            let news = fields["news"] == nil ? "No newsletter." : "The newsletter comes weekly."
            return .vml(FormsPage.vml(answer: "Welcome, \(name)! You are member number \(memberNumber). \(news)"))
        }
        host.registerRoute("/indicators", vml: indicatorsVML)

        host.onInput { host, tabID, event in
            guard let root = host.currentRoot(for: tabID) else { return }
            var ops: [RenderOp] = []

            switch event {
            case .activate(let nodeID):
                guard let id = Self.elementID(for: nodeID, in: root) else { return }
                switch id {
                case "btn-demo-prominent":
                    if let op = Self.textUpdateOp(elementID: "buttons-last-action", text: "Tapped .borderedProminent button", in: root) {
                        ops.append(op)
                    }
                case "btn-cg-bold", "btn-cg-italic":
                    let label = id == "btn-cg-bold" ? "Bold" : "Italic"
                    let status = stateBox.withLock { state -> String in
                        if state.formatting.contains(label) {
                            state.formatting.remove(label)
                        } else {
                            state.formatting.insert(label)
                        }
                        let ordered = ["Bold", "Italic"].filter { state.formatting.contains($0) }
                        return ordered.isEmpty ? "None" : ordered.joined(separator: ", ")
                    }
                    if let op = Self.textUpdateOp(elementID: "buttons-cg-status", text: status, in: root) {
                        ops.append(op)
                    }
                case "btn-menu-share":
                    if let op = Self.textUpdateOp(elementID: "buttons-menu-status", text: "Share selected", in: root) {
                        ops.append(op)
                    }
                case "btn-prog-plus", "btn-prog-complete":
                    let next = stateBox.withLock { state -> Double in
                        state.progress = (id == "btn-prog-complete") ? 1.0 : min(1.0, state.progress + 0.15)
                        return state.progress
                    }
                    let pct = "\(Int((next * 100).rounded()))%"
                    let raw = String(format: "%.2f", next)
                    if let op = Self.textUpdateOp(elementID: "ind-progress-label", text: pct, in: root) { ops.append(op) }
                    if let op = Self.attributeUpdateOp(elementID: "ind-progress", name: "value", value: raw, in: root) { ops.append(op) }
                case "btn-ind-retry":
                    let retries = stateBox.withLock { state -> Int in
                        state.retryCount += 1
                        return state.retryCount
                    }
                    let word = retries == 1 ? "retry" : "retries"
                    if let op = Self.textUpdateOp(elementID: "ind-retry-status", text: "Attempted \(retries) \(word) - still offline", in: root) {
                        ops.append(op)
                    }
                default:
                    break
                }

            case .editControl(let nodeID, let controlState, _, _, _):
                guard let id = Self.elementID(for: nodeID, in: root) else { return }
                switch (id, controlState) {
                case ("toggle-buttons-disabled", .checked(let isDisabled)):
                    let style = "buttonStyle(.borderedProminent).disabled(\(isDisabled ? "true" : "false"))"
                    if let op = Self.attributeUpdateOp(elementID: "btn-disabled-target", name: "style", value: style, in: root) {
                        ops.append(op)
                    }
                case ("form-textfield", .text(let value, _, _)):
                    if let op = Self.textUpdateOp(elementID: "sync-textfield", text: value, in: root) { ops.append(op) }
                case ("form-securefield", .text(let value, _, _)):
                    if let op = Self.textUpdateOp(elementID: "sync-securefield", text: "\(value.count) chars", in: root) { ops.append(op) }
                case ("form-texteditor", .text(let value, _, _)):
                    if let op = Self.textUpdateOp(elementID: "sync-texteditor", text: "\(value.count) chars", in: root) { ops.append(op) }
                case ("form-toggle", .checked(let isOn)):
                    if let op = Self.textUpdateOp(elementID: "sync-toggle", text: isOn ? "true" : "false", in: root) { ops.append(op) }
                case ("form-slider", .numeric(let value, _, _, _)):
                    if let op = Self.textUpdateOp(elementID: "sync-slider", text: String(format: "%.0f", value), in: root) { ops.append(op) }
                case ("form-stepper", .numeric(let value, _, _, _)):
                    let intVal = Int(value.rounded())
                    if let op = Self.textUpdateOp(elementID: "sync-stepper", text: "\(intVal)", in: root) { ops.append(op) }
                    if let op = Self.textUpdateOp(elementID: "form-stepper-label", text: "Batch Size: \(intVal)", in: root) { ops.append(op) }
                case ("form-picker", .selection(let values)):
                    if let op = Self.textUpdateOp(elementID: "sync-picker", text: values.first ?? "", in: root) { ops.append(op) }
                case ("form-picker-segmented", .selection(let values)):
                    if let op = Self.textUpdateOp(elementID: "sync-picker-segmented", text: values.first ?? "", in: root) { ops.append(op) }
                case ("form-datepicker", .date(let iso)):
                    if let op = Self.textUpdateOp(elementID: "sync-datepicker", text: iso, in: root) { ops.append(op) }
                case ("form-colorpicker", .color(let hex)):
                    if let op = Self.textUpdateOp(elementID: "sync-colorpicker", text: hex, in: root) { ops.append(op) }
                case ("ind-gauge-slider", .numeric(let value, _, _, _)):
                    let text = "\(Int(value.rounded()))"
                    for gaugeID in ["ind-gauge-linear", "ind-gauge-circular", "ind-gauge-capacity"] {
                        if let op = Self.attributeUpdateOp(elementID: gaugeID, name: "value", value: text, in: root) { ops.append(op) }
                    }
                    for labelID in ["ind-gauge-val-1", "ind-gauge-val-2", "ind-gauge-val-3"] {
                        if let op = Self.textUpdateOp(elementID: labelID, text: text, in: root) { ops.append(op) }
                    }
                default:
                    break
                }

            default:
                break
            }

            if !ops.isEmpty {
                host.emitOps(tabID: tabID, ops: ops)
            }
        }

        let engine = FyreEngine(host: host)

        // 1. Buttons & Menus
        let btnSession = try await engine.openTab(url: URL(string: "https://fyre.local/buttons"))
        try await waitUntil { btnSession.store.root?.descendant(withID: "btn-demo-prominent") != nil }

        btnSession.activate(try #require(btnSession.store.root?.descendant(withID: "btn-demo-prominent")).id)
        try await waitUntil {
            btnSession.store.root?.descendant(withID: "buttons-last-action")?.textContent == "Tapped .borderedProminent button"
        }

        btnSession.activate(try #require(btnSession.store.root?.descendant(withID: "btn-cg-bold")).id)
        btnSession.activate(try #require(btnSession.store.root?.descendant(withID: "btn-cg-italic")).id)
        try await waitUntil {
            btnSession.store.root?.descendant(withID: "buttons-cg-status")?.textContent == "Bold, Italic"
        }

        btnSession.activate(try #require(btnSession.store.root?.descendant(withID: "btn-menu-share")).id)
        try await waitUntil {
            btnSession.store.root?.descendant(withID: "buttons-menu-status")?.textContent == "Share selected"
        }

        btnSession.editControl(try #require(btnSession.store.root?.descendant(withID: "toggle-buttons-disabled")).id, state: .checked(true))
        try await waitUntil {
            btnSession.store.root?.descendant(withID: "btn-disabled-target")?.attributes["style"]?.contains(".disabled(true)") == true
        }

        // 2. Forms controls + WebForm server submission
        let formsSession = try await engine.openTab(url: URL(string: "https://fyre.local/forms"))
        try await waitUntil { formsSession.store.root?.descendant(withID: "form-textfield") != nil }
        let formsRoot = try #require(formsSession.store.root)

        formsSession.editControl(try #require(formsRoot.descendant(withID: "form-textfield")).id, state: .text(value: "Alice", selectionStart: nil, selectionEnd: nil))
        formsSession.editControl(try #require(formsRoot.descendant(withID: "form-securefield")).id, state: .text(value: "secret", selectionStart: nil, selectionEnd: nil))
        formsSession.editControl(try #require(formsRoot.descendant(withID: "form-texteditor")).id, state: .text(value: "hello world", selectionStart: nil, selectionEnd: nil))
        formsSession.editControl(try #require(formsRoot.descendant(withID: "form-toggle")).id, state: .checked(false))
        formsSession.editControl(try #require(formsRoot.descendant(withID: "form-slider")).id, state: .numeric(value: 88, min: 0, max: 100, step: 1))
        formsSession.editControl(try #require(formsRoot.descendant(withID: "form-stepper")).id, state: .numeric(value: 7, min: 0, max: 20, step: 1))
        formsSession.editControl(try #require(formsRoot.descendant(withID: "form-picker")).id, state: .selection(values: ["metal"]))
        formsSession.editControl(try #require(formsRoot.descendant(withID: "form-picker-segmented")).id, state: .selection(values: ["dark"]))
        formsSession.editControl(try #require(formsRoot.descendant(withID: "form-datepicker")).id, state: .date(iso8601: "2027-01-15"))
        formsSession.editControl(try #require(formsRoot.descendant(withID: "form-colorpicker")).id, state: .color(cssValue: "#ff00aa"))

        try await waitUntil {
            guard let root = formsSession.store.root else { return false }
            return root.descendant(withID: "sync-textfield")?.textContent == "Alice"
                && root.descendant(withID: "sync-securefield")?.textContent == "6 chars"
                && root.descendant(withID: "sync-texteditor")?.textContent == "11 chars"
                && root.descendant(withID: "sync-toggle")?.textContent == "false"
                && root.descendant(withID: "sync-slider")?.textContent == "88"
                && root.descendant(withID: "sync-stepper")?.textContent == "7"
                && root.descendant(withID: "form-stepper-label")?.textContent == "Batch Size: 7"
                && root.descendant(withID: "sync-picker")?.textContent == "metal"
                && root.descendant(withID: "sync-picker-segmented")?.textContent == "dark"
                && root.descendant(withID: "sync-datepicker")?.textContent == "2027-01-15"
                && root.descendant(withID: "sync-colorpicker")?.textContent == "#ff00aa"
        }

        for (name, answer) in [("fyre", "choose another name"), ("Ada", "member number 1. The newsletter comes weekly.")] {
            let field = try #require(formsSession.store.root?.descendant(withID: "signup-name"))
            formsSession.editControl(field.id, state: .text(value: name))
            let button = try #require(formsSession.store.root?.descendant(withID: "signup-send"))
            formsSession.activate(button.id)
            try await waitUntil {
                formsSession.store.root?.descendant(withID: "signup-answer")?.textContent.contains(answer) == true
            }
        }

        // 3. Indicators
        let indSession = try await engine.openTab(url: URL(string: "https://fyre.local/indicators"))
        try await waitUntil { indSession.store.root?.descendant(withID: "btn-prog-plus") != nil }

        indSession.activate(try #require(indSession.store.root?.descendant(withID: "btn-prog-plus")).id)
        try await waitUntil {
            indSession.store.root?.descendant(withID: "ind-progress-label")?.textContent == "80%"
                && indSession.store.root?.descendant(withID: "ind-progress")?.attributes["value"] == "0.80"
        }

        indSession.activate(try #require(indSession.store.root?.descendant(withID: "btn-prog-complete")).id)
        try await waitUntil {
            indSession.store.root?.descendant(withID: "ind-progress-label")?.textContent == "100%"
        }

        indSession.activate(try #require(indSession.store.root?.descendant(withID: "btn-ind-retry")).id)
        try await waitUntil {
            indSession.store.root?.descendant(withID: "ind-retry-status")?.textContent == "Attempted 1 retry - still offline"
        }

        indSession.editControl(
            try #require(indSession.store.root?.descendant(withID: "ind-gauge-slider")).id,
            state: .numeric(value: 55, min: 0, max: 100, step: 1)
        )
        try await waitUntil {
            indSession.store.root?.descendant(withID: "ind-gauge-val-1")?.textContent == "55"
                && indSession.store.root?.descendant(withID: "ind-gauge-linear")?.attributes["value"] == "55"
        }

        #expect(btnSession.debugDiagnostics.isEmpty)
        #expect(formsSession.debugDiagnostics.isEmpty)
        #expect(indSession.debugDiagnostics.isEmpty)

        await engine.shutdown()
    }
    #endif

    // MARK: - Collections Filter & Card Selection

    #if !os(tvOS)
    @Test("Collections filter clears hidden selected row and card-button selection updates live pill")
    func collectionsFilterAndCardSelectionWork() async throws {
        struct CatalogItem: Sendable {
            let id: String
            let title: String
            let group: String
        }
        struct CollectionsFixture: Sendable {
            static let catalog = [
                CatalogItem(id: "row-layout", title: "Layout", group: "shipped"),
                CatalogItem(id: "row-collections", title: "Collections", group: "shipped"),
                CatalogItem(id: "row-table", title: "Table", group: "shipped"),
                CatalogItem(id: "row-symbols", title: "Symbols", group: "shipped"),
                CatalogItem(id: "row-charts", title: "Charts", group: "next"),
                CatalogItem(id: "row-shaders", title: "Shaders", group: "next"),
            ]

            static func tableVML(filter: String, selectedRow: String?) -> String {
                let visible = filter == "all" ? catalog : catalog.filter { $0.group == filter }
                let rows = visible.map { item in
                    """
                    <TableRow id="\(item.id)">
                        <Text>\(item.title)</Text>
                        <Text>\(item.group)</Text>
                    </TableRow>
                    """
                }.joined(separator: "\n")
                let readout = selectedRow.map { "Selected: \($0)" } ?? "Selected: None"
                return """
                <ScrollView>
                    <VStack spacing="12">
                        <HStack>
                            <Button id="btn-col-filter-all"><Text>All</Text></Button>
                            <Button id="btn-col-filter-shipped"><Text>Shipped</Text></Button>
                            <Button id="btn-col-filter-next"><Text>Up Next</Text></Button>
                            <Text id="col-filter-count">\(visible.count) shown</Text>
                        </HStack>
                        <Text id="col-table-selection">\(readout)</Text>
                        <Table id="col-table" selection="\(selectedRow ?? "")">
                            <TableColumn title="Name" />
                            <TableColumn title="Group" />
                            \(rows)
                        </Table>
                    </VStack>
                </ScrollView>
                """
            }

            static func cardVML(filter: String, selectedRow: String?) -> String {
                let visible = filter == "all" ? catalog : catalog.filter { $0.group == filter }
                let cards = visible.map { item in
                    """
                    <Button id="btn-card-select-\(item.id)" style="buttonStyle(.card)">
                        <VStack id="col-card-\(item.id)">
                            <Text>\(item.title)</Text>
                        </VStack>
                    </Button>
                    """
                }.joined(separator: "\n")
                let readout = selectedRow.map { "Selected: \($0)" } ?? "Selected: None"
                return """
                <ScrollView>
                    <VStack spacing="12">
                        <HStack>
                            <Button id="btn-col-filter-all"><Text>All</Text></Button>
                            <Button id="btn-col-filter-shipped"><Text>Shipped</Text></Button>
                            <Button id="btn-col-filter-next"><Text>Up Next</Text></Button>
                            <Text id="col-filter-count">\(visible.count) shown</Text>
                        </HStack>
                        <Text id="col-table-selection">\(readout)</Text>
                        <HStack>\(cards)</HStack>
                    </VStack>
                </ScrollView>
                """
            }
        }

        struct CollectionsState: Sendable {
            var filter = "all"
            var selectedRow: String?
            var cardMode = false
        }

        let stateBox = Mutex(CollectionsState())
        let url = try #require(URL(string: "https://fyre.local/collections"))
        let host = LocalVMLMockHost()
        host.registerRoute("/collections", vml: CollectionsFixture.tableVML(filter: "all", selectedRow: nil))

        host.onInput { host, tabID, event in
            guard let root = host.currentRoot(for: tabID) else { return }
            switch event {
            case .editControl(let nodeID, .selection(let values), _, _, _):
                guard Self.elementID(for: nodeID, in: root) == "col-table" else { return }
                let selected = values.first
                stateBox.withLock { $0.selectedRow = selected }
                let label = selected.map { "Selected: \($0)" } ?? "Selected: None"
                if let op = Self.textUpdateOp(elementID: "col-table-selection", text: label, in: root) {
                    host.emitOps(tabID: tabID, ops: [op])
                }

            case .activate(let nodeID):
                guard let id = Self.elementID(for: nodeID, in: root) else { return }
                if id.hasPrefix("btn-col-filter-") {
                    let nextFilter = String(id.dropFirst("btn-col-filter-".count))
                    let visibleIDs = Set(
                        (nextFilter == "all" ? CollectionsFixture.catalog : CollectionsFixture.catalog.filter { $0.group == nextFilter }).map(\.id)
                    )
                    let snapshot = stateBox.withLock { state -> CollectionsState in
                        state.filter = nextFilter
                        if let current = state.selectedRow, !visibleIDs.contains(current) {
                            state.selectedRow = nil
                        }
                        return state
                    }
                    let vml = snapshot.cardMode
                        ? CollectionsFixture.cardVML(filter: snapshot.filter, selectedRow: snapshot.selectedRow)
                        : CollectionsFixture.tableVML(filter: snapshot.filter, selectedRow: snapshot.selectedRow)
                    host.loadVML(vml, into: tabID, url: url, presentationHint: .replace)
                } else if id.hasPrefix("btn-card-select-") {
                    let rowID = String(id.dropFirst("btn-card-select-".count))
                    stateBox.withLock { $0.selectedRow = rowID }
                    if let op = Self.textUpdateOp(elementID: "col-table-selection", text: "Selected: \(rowID)", in: root) {
                        host.emitOps(tabID: tabID, ops: [op])
                    }
                }

            default:
                break
            }
        }

        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: url)
        try await waitUntil { session.store.root?.descendant(withID: "col-table") != nil }

        // Select a shipped row in Table
        let table = try #require(session.store.root?.descendant(withID: "col-table"))
        session.editControl(table.id, state: .selection(values: ["row-table"]))
        try await waitUntil {
            session.store.root?.descendant(withID: "col-table-selection")?.textContent == "Selected: row-table"
        }

        // Filtering to "shipped" keeps "row-table" selected
        session.activate(try #require(session.store.root?.descendant(withID: "btn-col-filter-shipped")).id)
        try await waitUntil {
            session.store.root?.descendant(withID: "col-filter-count")?.textContent == "4 shown"
        }
        #expect(session.store.root?.descendant(withID: "col-table-selection")?.textContent == "Selected: row-table")

        // Filtering to "next" hides "row-table" and clears selection readout
        session.activate(try #require(session.store.root?.descendant(withID: "btn-col-filter-next")).id)
        try await waitUntil {
            session.store.root?.descendant(withID: "col-filter-count")?.textContent == "2 shown"
        }
        #expect(session.store.root?.descendant(withID: "col-table-selection")?.textContent == "Selected: None")

        // Card-button selection updates the live selection pill and clears when filtered out
        stateBox.withLock { state in
            state.cardMode = true
            state.filter = "all"
            state.selectedRow = nil
        }
        let cardCommit = try #require(
            host.loadVML(CollectionsFixture.cardVML(filter: "all", selectedRow: nil), into: session.id, url: url, presentationHint: .replace)
        )
        try await waitUntil { session.store.lastSequence >= cardCommit.sequence }

        session.activate(try #require(session.store.root?.descendant(withID: "btn-card-select-row-table")).id)
        try await waitUntil {
            session.store.root?.descendant(withID: "col-table-selection")?.textContent == "Selected: row-table"
        }

        session.activate(try #require(session.store.root?.descendant(withID: "btn-col-filter-next")).id)
        try await waitUntil {
            session.store.root?.descendant(withID: "col-filter-count")?.textContent == "2 shown"
                && session.store.root?.descendant(withID: "col-table-selection")?.textContent == "Selected: None"
        }

        await engine.shutdown()
    }
    #endif

    // MARK: - Live Counter, Shape Trim, Symbol variableValue & Missing Route

    #if !os(tvOS)
    @Test("Interactive VML inputs update counter, Circle trim, SF Symbol variableValue, and preserve root on 404")
    func liveSliderUpdatesShapeTrimSymbolVariableValueAndMissingRoute() async throws {
        let vml = """
        <VStack spacing="12" style="padding(16)">
            <Text id="counter-value">0</Text>
            <Button id="btn-add-ten"><Text>+10</Text></Button>

            <Circle id="trim-circle" style="trim(from: 0, to: 0.72).stroke(.blue, lineWidth: 6).frame(width: 60, height: 60)" />
            <Text id="trim-label">72%</Text>
            <Slider id="trim-slider" value="72" min="0" max="100" step="1">
                <Text template="label">Trim</Text>
            </Slider>

            <Image id="sym-wifi" systemName="wifi" variableValue="0.50" />
            <Slider id="var-slider" value="50" min="0" max="100" step="1">
                <Text template="label">Signal</Text>
            </Slider>

            <Button id="btn-missing-route"><Text>Missing</Text></Button>
        </VStack>
        """

        let count = Mutex(0)
        let host = LocalVMLMockHost()
        host.registerRoute("/interactive", vml: vml)
        let missingURL = try #require(URL(string: "https://fyre.local/missing-404"))

        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/interactive"))
        try await waitUntil { session.store.root?.descendant(withID: "btn-add-ten") != nil }

        host.onInput { host, tabID, event in
            guard let root = host.currentRoot(for: tabID) else { return }
            switch event {
            case .activate(let nodeID):
                switch Self.elementID(for: nodeID, in: root) {
                case "btn-add-ten":
                    let next = count.withLock { val -> Int in
                        val += 10
                        return val
                    }
                    if let op = Self.textUpdateOp(elementID: "counter-value", text: "\(next)", in: root) {
                        host.emitOps(tabID: tabID, ops: [op])
                    }
                case "btn-missing-route":
                    Task { @MainActor in
                        session.navigate(to: missingURL)
                    }
                default:
                    break
                }

            case .editControl(let nodeID, .numeric(let value, _, _, _), _, _, _):
                switch Self.elementID(for: nodeID, in: root) {
                case "trim-slider":
                    let pct = Int(value.rounded())
                    let frac = String(format: "%.2f", value / 100.0)
                    var ops: [RenderOp] = []
                    if let op = Self.textUpdateOp(elementID: "trim-label", text: "\(pct)%", in: root) { ops.append(op) }
                    if let op = Self.attributeUpdateOp(
                        elementID: "trim-circle",
                        name: "style",
                        value: "trim(from: 0, to: \(frac)).stroke(.blue, lineWidth: 6).frame(width: 60, height: 60)",
                        in: root
                    ) {
                        ops.append(op)
                    }
                    host.emitOps(tabID: tabID, ops: ops)

                case "var-slider":
                    let frac = String(format: "%.2f", value / 100.0)
                    if let op = Self.attributeUpdateOp(elementID: "sym-wifi", name: "variableValue", value: frac, in: root) {
                        host.emitOps(tabID: tabID, ops: [op])
                    }

                default:
                    break
                }

            default:
                break
            }
        }

        #if os(macOS)
        let window = HostedWindow(
            FyreView(session: session).frame(width: 480, height: 480),
            size: CGSize(width: 480, height: 480)
        )
        defer { window.close() }
        try await waitUntil { window.hasAppeared }
        #endif

        // 1. Counter +10 -> 10
        session.activate(try #require(session.store.root?.descendant(withID: "btn-add-ten")).id)
        try await waitUntil {
            session.store.root?.descendant(withID: "counter-value")?.textContent == "10"
        }

        // 2. Trim slider updates Circle style and label
        session.editControl(
            try #require(session.store.root?.descendant(withID: "trim-slider")).id,
            state: .numeric(value: 35, min: 0, max: 100, step: 1)
        )
        try await waitUntil {
            session.store.root?.descendant(withID: "trim-label")?.textContent == "35%"
                && session.store.root?.descendant(withID: "trim-circle")?.attributes["style"]?.contains("trim(from: 0, to: 0.35)") == true
        }

        // 3. Variable value slider updates SF Symbol variableValue attribute
        session.editControl(
            try #require(session.store.root?.descendant(withID: "var-slider")).id,
            state: .numeric(value: 80, min: 0, max: 100, step: 1)
        )
        try await waitUntil {
            session.store.root?.descendant(withID: "sym-wifi")?.attributes["variableValue"] == "0.80"
        }

        #if os(macOS)
        window.layout()
        await Task.yield()
        #endif
        #expect(session.debugDiagnostics.isEmpty)

        // 4. Missing route triggers 404 navigation error without losing existing tree
        session.activate(try #require(session.store.root?.descendant(withID: "btn-missing-route")).id)
        try await waitUntil { session.lastNavigationError != nil }
        #expect(session.store.root != nil)

        await engine.shutdown()
    }
    #endif

    // MARK: - Live NaN Slider/Gauge Diagnostic & Reload Recovery

    @Test("NaN Slider and Gauge emit FYRE-ATTR-001 during live render and reload restores clean route")
    func nanSliderAndGaugeEmitAttr001AndReloadRecoversCleanly() async throws {
        let cleanVML = """
        <VStack spacing="12" style="padding(16)">
            <Text id="lab-scenario">scenario: clean</Text>
            <Button id="btn-inject-nan"><Text>Inject NaN</Text></Button>
        </VStack>
        """
        let nanVML = """
        <VStack spacing="12" style="padding(16)">
            <Text id="lab-scenario">scenario: nan</Text>
            <Slider id="lab-nan-slider" value="NaN" min="100" max="0">
                <Text template="label">Sanitized Slider</Text>
            </Slider>
            <Gauge id="lab-nan-gauge" value="NaN" min="100" max="0">
                <Text template="label">Sanitized Gauge</Text>
            </Gauge>
        </VStack>
        """

        let labURL = try #require(URL(string: "https://fyre.local/lab"))
        let host = LocalVMLMockHost()
        host.registerRoute("/lab", vml: cleanVML)
        host.onInput { host, tabID, event in
            guard case .activate(let nodeID) = event,
                  let root = host.currentRoot(for: tabID),
                  Self.elementID(for: nodeID, in: root) == "btn-inject-nan"
            else {
                return
            }
            host.loadVML(nanVML, into: tabID, url: labURL, presentationHint: .replace)
        }

        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: labURL)
        try await waitUntil { session.store.root?.descendant(withID: "btn-inject-nan") != nil }

        session.activate(try #require(session.store.root?.descendant(withID: "btn-inject-nan")).id)
        try await waitUntil {
            session.store.root?.descendant(withID: "lab-scenario")?.textContent == "scenario: nan"
        }

        #if !os(watchOS)
        do {
            let window = HostedWindow(
                FyreView(session: session).frame(width: 480, height: 360),
                size: CGSize(width: 480, height: 360)
            )
            defer { window.close() }
            try await waitUntil {
                session.debugDiagnostics.contains { $0.code == "FYRE-ATTR-001" }
            }
        }
        #endif
        #expect(
            session.debugDiagnostics.contains { $0.code == "FYRE-ATTR-001" },
            "Expected FYRE-ATTR-001 from NaN Slider/Gauge, got: \(session.debugDiagnostics.map { "[\($0.code ?? $0.category)] \($0.message)" })"
        )

        session.reload()
        try await waitUntil {
            session.store.root?.descendant(withID: "lab-scenario")?.textContent == "scenario: clean"
                && session.store.root?.descendant(withID: "lab-nan-slider") == nil
        }

        await engine.shutdown()
    }
}
