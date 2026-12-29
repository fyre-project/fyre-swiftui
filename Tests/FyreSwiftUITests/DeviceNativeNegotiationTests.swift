import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

@Suite("Device Native Accept Negotiation Tests", .oneAtATime)
@MainActor
struct DeviceNativeNegotiationTests {
    private nonisolated static func vmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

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

    private nonisolated static func negotiatedVML(for accept: FyreAcceptHeader) -> String {
        let header = vmlEscape(accept.rawHeader)
        let profile = accept.profile

        switch profile.target {
        case .visionos:
            let spatial = profile.spatial?.rawValue ?? "window"
            if profile.spatial == .volume {
                return """
                <VStack id="volume-root" style="ornament(attachmentAnchor: .scene(.bottom), ornament: volumeControls)">
                  <HStack template="volumeControls" style="glassBackgroundEffect(in: .capsule)">
                    <Text id="accept-raw">\(header)</Text>
                    <Text>spatial=\(spatial)</Text>
                  </HStack>
                  <RealityView id="volume-reality">
                    <Box width="0.16" height="0.16" depth="0.16" color="#38BDF8" />
                    <Sphere radius="0.06" color="#A855F7" />
                    <Cone height="0.12" radius="0.05" color="#22C55E" />
                  </RealityView>
                </VStack>
                """
            }
            if profile.spatial == .immersive {
                return """
                <VStack id="immersive-root">
                  <Text id="accept-raw">\(header)</Text>
                  <RealityView id="immersive-reality">
                    <Sphere radius="0.24" color="#38BDF8" />
                    <Box width="0.18" height="0.18" depth="0.18" color="#A855F7" />
                    <Cylinder height="0.26" radius="0.08" color="#F97316" />
                    <Cone height="0.24" radius="0.11" color="#22C55E" />
                  </RealityView>
                </VStack>
                """
            }
            return """
            <VStack id="vision-root" style="ornament(attachmentAnchor: .scene(.bottom), ornament: visionBar)">
              <HStack template="visionBar" style="glassBackgroundEffect(in: .capsule)">
                <Text>spatial=\(spatial)</Text>
              </HStack>
              <Text id="accept-raw">\(header)</Text>
              <RealityView id="vision-reality">
                <Box width="0.11" height="0.11" depth="0.11" color="#38BDF8" />
                <Sphere radius="0.068" color="#A855F7" />
                <Cylinder height="0.13" radius="0.044" color="#F97316" />
                <Cone height="0.11" radius="0.052" color="#22C55E" />
              </RealityView>
            </VStack>
            """

        case .macos:
            return """
            <HSplitView id="mac-hsplit">
              <VStack alignment="leading" spacing="8">
                <Button id="btn-mac-inspector" style='buttonStyle(.bordered).keyboardShortcut("2", modifiers: .command)'>
                  <Text>Inspector</Text>
                </Button>
                <PasteButton id="mac-paste" />
                <Text id="mac-paste-status">Empty</Text>
              </VStack>
              <VSplitView id="mac-vsplit">
                <VStack alignment="leading" spacing="6">
                  <Text id="mac-mode-status">Mode: Studio</Text>
                  <Text id="accept-raw">\(header)</Text>
                </VStack>
                <VStack alignment="leading" spacing="6">
                  <Text id="mac-table-selection">Selected: target</Text>
                  <Table id="mac-table" selection="target">
                    <TableColumn title="Parameter" />
                    <TableColumn title="Value" />
                    <TableRow id="target">
                      <Text>target</Text>
                      <Text>macos</Text>
                    </TableRow>
                    <TableRow id="locale">
                      <Text>locale</Text>
                      <Text>\(vmlEscape(profile.locale))</Text>
                    </TableRow>
                  </Table>
                </VStack>
              </VSplitView>
            </HSplitView>
            """

        case .ipados, .ios:
            let title = profile.target == .ipados ? "iPadOS Adaptive Canvas" : "iOS Native Canvas"
            return """
            <ScrollView>
              <VStack alignment="leading" spacing="12">
                <Text>\(title)</Text>
                <Text id="accept-raw">\(header)</Text>
                <EditButton id="ios-edit-btn" />
                <MultiDatePicker id="ios-multidate" selection="2026-12-10">
                  <Text>Schedule Dates</Text>
                </MultiDatePicker>
                <ColorPicker id="ios-colorpicker" selection="#007AFF" supportsOpacity="false">
                  <Text>Accent</Text>
                </ColorPicker>
              </VStack>
            </ScrollView>
            """

        case .watchos:
            return """
            <TabView id="watch-tabs" style="tabViewStyle(.verticalPage)">
              <VStack id="watch-crown" crownValue="64" style="focusable(true).digitalCrownRotation(attr(crownValue))">
                <Text id="accept-raw">\(header)</Text>
              </VStack>
              <VStack>
                <TextFieldLink id="watch-textlink" prompt="Quick Note">
                  <Text>Dictate</Text>
                </TextFieldLink>
              </VStack>
            </TabView>
            """

        case .tvos:
            return """
            <ScrollView>
              <VStack style="focusSection()">
                <Text id="accept-raw">\(header)</Text>
                <Button id="btn-tv-card" style="buttonStyle(.card)">
                  <Text>Living Room Card</Text>
                </Button>
              </VStack>
            </ScrollView>
            """
        }
    }

    @Test("Negotiates tailored VML via RFC 9110 Accept across all 6 Apple platforms and visionOS spatial modes")
    func negotiatesTailoredVMLForAllSixTargets() async throws {
        let host = LocalVMLMockHost()
        let capturedHeaders = Mutex<[String]>([])
        host.registerDynamicRoute("/device") { request in
            capturedHeaders.withLock { $0.append(request.accept.rawHeader) }
            return .vml(Self.negotiatedVML(for: request.accept))
        }
        try await host.start()
        let url = try #require(URL(string: "https://fyre.local/device"))

        let expectations: [(target: FyreTargetPlatform, spatial: FyreSpatialMode?, expectedTokens: [String])] = [
            (.visionos, .window, ["<RealityView", "<Box", "<Sphere", "<Cylinder", "<Cone", "ornament(", "glassBackgroundEffect(", "spatial=window"]),
            (.visionos, .volume, ["<RealityView", "ornament(", "glassBackgroundEffect(", "spatial=volume"]),
            (.visionos, .immersive, ["<RealityView", "spatial=immersive"]),
            (.macos, nil, ["<HSplitView", "<VSplitView", "<PasteButton", "<Table", "keyboardShortcut(", "target=macos"]),
            (.ipados, nil, ["<EditButton", "<MultiDatePicker", "<ColorPicker", "iPadOS Adaptive Canvas", "target=ipados"]),
            (.ios, nil, ["<EditButton", "<MultiDatePicker", "<ColorPicker", "iOS Native Canvas", "target=ios"]),
            (.watchos, nil, ["tabViewStyle(.verticalPage)", "digitalCrownRotation(attr(crownValue))", "<TextFieldLink", "target=watchos"]),
            (.tvos, nil, ["focusSection()", "buttonStyle(.card)", "target=tvos"]),
        ]

        for entry in expectations {
            var profile = FyreClientProfile.currentSystemDefault(target: entry.target, spatial: entry.spatial)
            if entry.target == .ios {
                profile.horizontalSizeClass = .compact
                profile.orientation = .portrait
            } else if entry.target == .ipados {
                profile.horizontalSizeClass = .regular
                profile.orientation = .landscape
            }
            let header = profile.acceptHeaderValue
            let parsed = try #require(FyreAcceptHeader.parse(header))
            #expect(parsed.profile.target == entry.target)
            #expect(parsed.profile.spatial == entry.spatial)

            let vml = Self.negotiatedVML(for: parsed)
            for token in entry.expectedTokens {
                #expect(vml.contains(token), "Expected \(entry.target.rawValue) VML to contain '\(token)'")
            }

            // Opening a tab with this profile negotiates through the real dynamic route and parses cleanly.
            let tabID = try await host.createTab(initialURL: url, profile: profile, geometry: GeometrySnapshot())
            let receivedHeader = try #require(host.lastRequestAcceptHeader(for: tabID))
            #expect(receivedHeader == header)
            let root = try #require(host.currentRoot(for: tabID))
            let acceptText = Self.findElement("accept-raw", in: root)?.children
                .filter { $0.kind == .text }
                .map(\.textValue)
                .joined()
            #expect(acceptText == header)
            await host.closeTab(tabID)
        }

        #expect(capturedHeaders.withLock(\.count) == expectations.count)
        await host.shutdown()
    }

    @Test("Live engine.setClientProfile renegotiates color-scheme, orientation, contrast, locale, and timezone")
    func renegotiatesOnRuntimeProfileChanges() async throws {
        let host = LocalVMLMockHost()
        let url = try #require(URL(string: "https://fyre.local/device"))
        let lastRenderedHeader = Mutex<String?>(nil)

        host.registerDynamicRoute("/device") { request in
            lastRenderedHeader.withLock { $0 = request.accept.rawHeader }
            return .vml(Self.negotiatedVML(for: request.accept))
        }
        host.onClientProfileChanged { host, tabID, profile in
            guard tabID != 0 else { return }
            let accept = FyreAcceptHeader(profile)
            let shouldReload = lastRenderedHeader.withLock { current -> Bool in
                guard current != accept.rawHeader else { return false }
                current = accept.rawHeader
                return true
            }
            guard shouldReload else { return }
            host.loadVML(
                Self.negotiatedVML(for: accept),
                into: tabID,
                url: url,
                presentationHint: .replace
            )
        }

        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: url)
        #expect(await waitUntil { session.store.root != nil })
        #expect(session.debugDiagnostics.isEmpty, "Unexpected diagnostics: \(session.debugDiagnostics.map(\.message))")

        let initialHeader = try #require(host.lastRequestAcceptHeader(for: session.id))
        #expect(initialHeader.hasPrefix("text/swiftui+vml; target="))

        var updated = session.clientProfile
        updated.colorScheme = (updated.colorScheme == .dark) ? .light : .dark
        updated.orientation = (updated.orientation == .portrait) ? .landscape : .portrait
        updated.contrast = .increased
        updated.locale = "fr-FR"
        updated.timeZone = "Europe/Paris"

        engine.setClientProfile(updated)

        #expect(await waitUntil {
            session.store.root?.descendant(withID: "accept-raw")?.textContent.contains("locale=fr-FR") == true
        })
        let refreshedHeader = try #require(session.store.root?.descendant(withID: "accept-raw")?.textContent)
        #expect(refreshedHeader.contains("color-scheme=\(updated.colorScheme.rawValue)"))
        #expect(refreshedHeader.contains("orientation=\(updated.orientation.rawValue)"))
        #expect(refreshedHeader.contains("contrast=increased"))
        #expect(refreshedHeader.contains("locale=fr-FR"))
        #expect(refreshedHeader.contains(#"tz="Europe/Paris""#))
        #expect(session.clientProfile.acceptHeaderValue.contains(#"tz="Europe/Paris""#))
        #expect(session.debugDiagnostics.isEmpty)

        await engine.shutdown()
    }

    @Test("macOS keyboardShortcut buttons, Table selection, and PasteButton custom events work end-to-end")
    func macOSKeyboardShortcutsTableAndPasteButton() async throws {
        let host = LocalVMLMockHost()
        let url = try #require(URL(string: "https://fyre.local/mac"))
        host.registerDynamicRoute("/mac") { request in
            .vml(Self.negotiatedVML(for: request.accept))
        }
        host.onInput { host, tabID, event in
            guard let root = host.currentRoot(for: tabID) else { return }
            switch event {
            case .activate(let nodeID):
                guard Self.elementID(for: nodeID, in: root) == "btn-mac-inspector",
                      let op = Self.textUpdateOp(elementID: "mac-mode-status", text: "Mode: Inspector", in: root)
                else {
                    return
                }
                host.emitOps(tabID: tabID, ops: [op])

            case .editControl(let nodeID, .selection(let values), _, _, _):
                guard Self.elementID(for: nodeID, in: root) == "mac-table" else { return }
                let label = values.first.map { "Selected: \($0)" } ?? "Selected: None"
                if let op = Self.textUpdateOp(elementID: "mac-table-selection", text: label, in: root) {
                    host.emitOps(tabID: tabID, ops: [op])
                }

            case .customEvent(let nodeID, "paste", let detailJSON, _):
                guard Self.elementID(for: nodeID, in: root) == "mac-paste" else { return }
                let detail = detailJSON.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                let pasted = (detail?["text"] as? [String])?.first ?? ""
                if let op = Self.textUpdateOp(elementID: "mac-paste-status", text: "Pasted: \(pasted)", in: root) {
                    host.emitOps(tabID: tabID, ops: [op])
                }

            default:
                break
            }
        }

        let engine = FyreEngine(host: host)
        engine.setClientProfile(.currentSystemDefault(target: .macos))
        let session = try await engine.openTab(url: url)
        #expect(await waitUntil { session.store.root?.descendant(withID: "btn-mac-inspector") != nil })

        #if os(macOS)
        let window = HostedWindow(
            FyreView(session: session).frame(width: 720, height: 480),
            size: CGSize(width: 720, height: 480)
        )
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared })
        #endif

        // 1. Activate keyboardShortcut("2", modifiers: .command) button
        let inspectorBtn = try #require(session.store.root?.descendant(withID: "btn-mac-inspector"))
        session.activate(inspectorBtn.id)
        #expect(await waitUntil {
            session.store.root?.descendant(withID: "mac-mode-status")?.textContent == "Mode: Inspector"
        })

        // 2. Select Table row via FyreControlState.selection
        let tableNode = try #require(session.store.root?.descendant(withID: "mac-table"))
        session.editControl(tableNode.id, state: .selection(values: ["locale"]))
        #expect(await waitUntil {
            session.store.root?.descendant(withID: "mac-table-selection")?.textContent == "Selected: locale"
        })

        // 3. Dispatch PasteButton custom event
        let pasteNode = try #require(session.store.root?.descendant(withID: "mac-paste"))
        session.dispatchCustomEvent(pasteNode.id, name: "paste", detail: ["text": ["Hello from Fyre Clipboard"]])
        #expect(await waitUntil {
            session.store.root?.descendant(withID: "mac-paste-status")?.textContent.contains("Hello from Fyre Clipboard") == true
        })

        #expect(session.debugDiagnostics.isEmpty)
        await engine.shutdown()
    }

    @Test("iOS ColorPicker applies incremental tint without resetting document, and editable List handles move and delete")
    func iOSColorPickerIncrementalCommitAndEditableList() async throws {
        struct IOSListState: Sendable {
            var accentHex = "#007AFF"
            var items = [
                "Dynamic Island Live Sync",
                "ProMotion 120Hz Diffs",
                "CoreHaptics Feedback",
                "Adaptive Split View",
            ]

            static func cardStyle(_ hex: String) -> String {
                "padding(14).frame(maxWidth: .infinity, alignment: .leading).tint(\(hex))"
            }

            static func headerStyle(_ hex: String) -> String {
                "font(.headline).foregroundStyle(\(hex))"
            }

            func renderVML() -> String {
                let rows = items.enumerated().map { idx, item in
                    """
                      <HStack id="ios-row-\(idx)" spacing="8">
                        <Text>\(DeviceNativeNegotiationTests.vmlEscape(item))</Text>
                      </HStack>
                    """
                }.joined(separator: "\n")
                return """
                <ScrollView>
                  <VStack id="ios-card" alignment="leading" spacing="10" style="\(Self.cardStyle(accentHex))">
                    <HStack>
                      <Label id="ios-card-header" systemImage="list.bullet" style="\(Self.headerStyle(accentHex))">
                        <Text>Editable List</Text>
                      </Label>
                      <Spacer />
                      <EditButton id="ios-edit-btn" />
                    </HStack>
                    <List id="ios-editable-list" style="frame(height: 220)">
                      <Section id="ios-editable-section" style="onDelete(perform: delete).onMove(perform: move)">
                        <Text id="ios-section-header" template="header">Capabilities (\(items.count))</Text>
                \(rows)
                      </Section>
                    </List>
                    <ColorPicker id="ios-colorpicker" selection="\(accentHex)" supportsOpacity="false">
                      <Text id="ios-colorpicker-label">Live Theme Tint (\(accentHex))</Text>
                    </ColorPicker>
                    <MultiDatePicker id="ios-multidate" selection="2026-12-10">
                      <Text>Schedule Dates</Text>
                    </MultiDatePicker>
                  </VStack>
                </ScrollView>
                """
            }
        }

        let stateBox = Mutex(IOSListState())
        let host = LocalVMLMockHost()
        let url = try #require(URL(string: "https://fyre.local/ios"))
        host.registerDynamicRoute("/ios") { _ in
            .vml(stateBox.withLock(\.self).renderVML())
        }
        host.onInput { host, tabID, event in
            guard let root = host.currentRoot(for: tabID) else { return }
            switch event {
            case .editControl(let nodeID, .color(let cssValue), _, _, _):
                guard Self.elementID(for: nodeID, in: root) == "ios-colorpicker" else { return }
                let hex = cssValue.uppercased()
                stateBox.withLock { $0.accentHex = hex }
                var ops: [RenderOp] = []
                if let labelOp = Self.textUpdateOp(elementID: "ios-colorpicker-label", text: "Live Theme Tint (\(hex))", in: root) {
                    ops.append(labelOp)
                }
                if let picker = Self.findElement("ios-colorpicker", in: root) {
                    ops.append(.setAttribute(nodeID: picker.id, name: "selection", value: hex))
                }
                if let card = Self.findElement("ios-card", in: root) {
                    ops.append(.setAttribute(nodeID: card.id, name: "style", value: IOSListState.cardStyle(hex)))
                }
                if let header = Self.findElement("ios-card-header", in: root) {
                    ops.append(.setAttribute(nodeID: header.id, name: "style", value: IOSListState.headerStyle(hex)))
                }
                host.emitOps(tabID: tabID, ops: ops)

            case .customEvent(let nodeID, "move", let detailJSON, _):
                guard Self.elementID(for: nodeID, in: root) == "ios-editable-section",
                      let detailJSON,
                      let obj = try? JSONSerialization.jsonObject(with: Data(detailJSON.utf8)) as? [String: Any],
                      let rawOffsets = obj["fromOffsets"] as? [Int],
                      let toOffset = obj["toOffset"] as? Int
                else {
                    return
                }
                let updated = stateBox.withLock { state -> IOSListState in
                    let validOffsets = rawOffsets.filter { $0 >= 0 && $0 < state.items.count }
                    let clampedDestination = min(max(toOffset, 0), state.items.count)
                    let moving = validOffsets.sorted().map { state.items[$0] }
                    let removedBefore = validOffsets.filter { $0 < clampedDestination }.count
                    for idx in Set(validOffsets).sorted(by: >) {
                        state.items.remove(at: idx)
                    }
                    let insertAt = min(max(clampedDestination - removedBefore, 0), state.items.count)
                    state.items.insert(contentsOf: moving, at: insertAt)
                    return state
                }
                host.loadVML(updated.renderVML(), into: tabID, url: url, presentationHint: .replace)

            case .customEvent(let nodeID, "delete", let detailJSON, _):
                guard Self.elementID(for: nodeID, in: root) == "ios-editable-section",
                      let detailJSON,
                      let obj = try? JSONSerialization.jsonObject(with: Data(detailJSON.utf8)) as? [String: Any],
                      let rawIndices = obj["indices"] as? [Int]
                else {
                    return
                }
                let updated = stateBox.withLock { state -> IOSListState in
                    for idx in Set(rawIndices.filter { $0 >= 0 && $0 < state.items.count }).sorted(by: >) {
                        state.items.remove(at: idx)
                    }
                    return state
                }
                host.loadVML(updated.renderVML(), into: tabID, url: url, presentationHint: .replace)

            default:
                break
            }
        }

        let engine = FyreEngine(host: host)
        var iosProfile = FyreClientProfile.currentSystemDefault(target: .ios)
        iosProfile.horizontalSizeClass = .compact
        iosProfile.orientation = .portrait
        engine.setClientProfile(iosProfile)

        let session = try await engine.openTab(url: url)
        #expect(await waitUntil { session.store.root?.descendant(withID: "ios-colorpicker") != nil })

        let initialRoot = try #require(session.store.root)
        let initialRootInstanceID = initialRoot.instanceID
        let pickerNode = try #require(initialRoot.descendant(withID: "ios-colorpicker"))
        let editableSection = try #require(initialRoot.descendant(withID: "ios-editable-section"))
        #expect(editableSection.style?.contains("onDelete(perform: delete)") == true)
        #expect(editableSection.style?.contains("onMove(perform: move)") == true)

        // 1. ColorPicker updates card tint & label incrementally WITHOUT replacing the root.
        session.editControl(pickerNode.id, state: .color(cssValue: "#FF2D55"))
        #expect(await waitUntil {
            session.store.root?.descendant(withID: "ios-card")?.style?.contains("tint(#FF2D55)") == true
        })

        let postColorRoot = try #require(session.store.root)
        #expect(postColorRoot.instanceID == initialRootInstanceID, "ColorPicker tick must NOT emit .resetDocument")
        #expect(postColorRoot.descendant(withID: "ios-card-header")?.style?.contains("foregroundStyle(#FF2D55)") == true)
        #expect(postColorRoot.descendant(withID: "ios-colorpicker-label")?.textContent.contains("#FF2D55") == true)
        #expect(postColorRoot.descendant(withID: "ios-colorpicker")?.attributes["selection"] == "#FF2D55")

        // 2. Editable List section handles `move` and `delete` custom events cleanly.
        session.dispatchCustomEvent(editableSection.id, name: "move", detail: ["fromOffsets": [0], "toOffset": 3])
        #expect(await waitUntil {
            session.store.root?.descendant(withID: "ios-row-0")?.textContent.contains("ProMotion 120Hz Diffs") == true
        })

        let refreshedSection = try #require(session.store.root?.descendant(withID: "ios-editable-section"))
        session.dispatchCustomEvent(refreshedSection.id, name: "delete", detail: ["indices": [0]])
        #expect(await waitUntil {
            session.store.root?.descendant(withID: "ios-section-header")?.textContent == "Capabilities (3)"
        })
        #expect(session.debugDiagnostics.isEmpty)

        await engine.shutdown()
    }
}
