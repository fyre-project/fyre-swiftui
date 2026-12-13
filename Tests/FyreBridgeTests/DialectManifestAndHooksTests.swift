import Foundation
import Synchronization
import Testing
@testable import FyreBridge

private struct TestCapabilityProvider: FyreCapabilityProvider {
    let capabilityID: String
}

private func findElement(named tagName: String, in node: FyreSubtreeNode) -> FyreSubtreeNode? {
    if node.kind == .element && node.tagName == tagName {
        return node
    }
    for child in node.children {
        if let found = findElement(named: tagName, in: child) {
            return found
        }
    }
    return nil
}

@Suite("DialectManifest Wire Codec, JS->Native Hooks & DevTools v0.2.0 Tests")
struct DialectManifestAndHooksTests {
    // MARK: - FYRE_WIRE_V1 Round-Trip

    @Test("DialectManifest wire encode/decode round-trips all fields and all 8 ControlStateSchema values")
    func dialectManifestWireRoundTrip() throws {
        let elements: [FyreElementDefinitionSpec] = FyreControlStateSchema.allCases.enumerated().map { idx, schema in
            FyreElementDefinitionSpec(
                tagName: "Control\(idx)_\(schema)",
                observedAttributes: ["value", "disabled", "attr\(idx)"],
                formAssociated: schema != .none,
                controlStateSchema: schema,
                defaultAriaRole: schema == .none ? "group" : "textbox",
                templateSlots: ["label", "slot.\(idx)"],
                contextSpecificModifiers: idx.isMultiple(of: 2),
                jsProperties: ["value", "prop\(idx)"],
                jsMethods: ["focus", "reset\(idx)"],
                dispatchedEvents: ["input", "change"]
            )
        }

        let manifest = FyreDialectManifest(
            dialect: "swiftui",
            contentType: "text/swiftui+vml",
            vssMediaType: "text/swiftui+vss",
            elements: elements,
            modifiers: ["padding", "foregroundStyle", "glassEffect"],
            nativeFunctions: ["scrollToTop", "sharePayload"],
            capabilityIDs: [FyreCapabilityID.clipboard, FyreCapabilityID.haptics]
        )

        let encoded = FyreWireCodec.encodeDialectManifest(manifest)
        #expect(encoded.count > 16)

        let decoded = try FyreWireCodec.decodeDialectManifest(encoded)
        #expect(decoded == manifest)

        // Verify CRANE_WIRE_KIND_DIALECT_MANIFEST (6) JSON formatter in crane-mock.
        let json = try FyreWireCodec.dialectManifestToJSON(manifest)
        #expect(json.contains("\"dialect\":\"swiftui\""))
        #expect(json.contains("\"contentType\":\"text/swiftui+vml\""))
        #expect(json.contains("\"vssMediaType\":\"text/swiftui+vss\""))
        #expect(json.contains("\"capabilityIds\":[\"fyre.clipboard\",\"fyre.haptics\"]"))
        #expect(json.contains("\"nativeFunctions\":[\"scrollToTop\",\"sharePayload\"]"))
    }

    @Test("DialectManifest decoder rejects bad magic, truncated buffers, and invalid schema tags")
    func dialectManifestDecoderValidation() {
        #expect(throws: CraneWireError.invalidMagic) {
            _ = try FyreWireCodec.decodeDialectManifest(Data("BAD!".utf8))
        }
        #expect(throws: CraneWireError.unexpectedEOF) {
            _ = try FyreWireCodec.decodeDialectManifest(Data([0x01, 0x52]))
        }

        // Corrupt controlStateSchema byte to invalid value 99.
        let minimal = FyreDialectManifest(
            dialect: "swiftui",
            elements: [FyreElementDefinitionSpec(tagName: "Box", controlStateSchema: .numeric)]
        )
        var bytes = [UInt8](FyreWireCodec.encodeDialectManifest(minimal))
        var prefixEncoder = CraneWireEncoder()
        prefixEncoder.writeU32(CraneWireEncoder.wireMagic)
        prefixEncoder.writeString("swiftui")
        prefixEncoder.writeString("text/swiftui+vml")
        prefixEncoder.writeString("text/swiftui+vss")
        prefixEncoder.writeU32(1)
        prefixEncoder.writeString("Box")
        prefixEncoder.writeStringList([])
        prefixEncoder.writeBool(false)
        let schemaOffset = prefixEncoder.bytes.count
        #expect(bytes[schemaOffset] == FyreControlStateSchema.numeric.rawValue)
        bytes[schemaOffset] = 99
        #expect(throws: CraneWireError.invalidTag) {
            _ = try FyreWireCodec.decodeDialectManifest(Data(bytes))
        }
    }

    @Test("DevToolsOptions and DevToolsInfo wire encode/decode round-trips cleanly")
    func devToolsWireRoundTrip() throws {
        let options = FyreDevToolsOptions(
            enabled: true,
            host: "127.0.0.1",
            port: 9229,
            enableMCP: true,
            mcpPort: 9230
        )
        let optData = FyreWireCodec.encodeDevToolsOptions(options)
        var optDecoder = CraneWireDecoder(pointer: optData.withUnsafeBytes { $0.bindMemory(to: UInt8.self).baseAddress }, count: optData.count)
        let decodedOpts = try optDecoder.readDevToolsOptions()
        #expect(decodedOpts == options)

        var infoEncoder = CraneWireEncoder()
        let expectedInfo = FyreDevToolsInfo(
            inspectorURL: URL(string: "ws://127.0.0.1:9229/devtools/page/1"),
            frontendURL: URL(string: "http://127.0.0.1:9229/"),
            mcpURL: URL(string: "http://127.0.0.1:9230/mcp"),
            port: 9229
        )
        infoEncoder.writeDevToolsInfo(expectedInfo, active: true)
        let decodedInfo = try FyreWireCodec.decodeDevToolsInfo(Data(infoEncoder.bytes))
        #expect(decodedInfo.active == true)
        #expect(decodedInfo.info == expectedInfo)
    }

    // MARK: - Manifest Registration, Query & Control-State Schema Inference

    @Test("LocalVMLMockHost registers DialectManifest (including PascalCase Link), queries via CRANE_QUERY_DIALECT_MANIFEST, and infers custom form control states")
    func localVMLManifestRegistrationAndControlStateInference() async throws {
        let host = LocalVMLMockHost()
        try await host.start()
        defer { Task { await host.shutdown() } }

        // Reject reserved lowercase envelope tag "vml" and "link".
        let badManifest = FyreDialectManifest(
            dialect: "swiftui",
            elements: [FyreElementDefinitionSpec(tagName: "link")]
        )
        await #expect(throws: FyreHostBridgeError.self) {
            try await host.registerDialectManifest(badManifest)
        }

        let manifest = FyreDialectManifest(
            dialect: "swiftui",
            contentType: "text/swiftui+vml",
            vssMediaType: "text/swiftui+vss",
            elements: [
                FyreElementDefinitionSpec(tagName: "Link", observedAttributes: ["href"], defaultAriaRole: "link"),
                FyreElementDefinitionSpec(
                    tagName: "RatingBar",
                    observedAttributes: ["value", "min", "max", "step"],
                    formAssociated: true,
                    controlStateSchema: .numeric,
                    defaultAriaRole: "slider",
                    jsProperties: ["value"],
                    dispatchedEvents: ["input", "change"]
                ),
                FyreElementDefinitionSpec(
                    tagName: "PinInput",
                    observedAttributes: ["value"],
                    formAssociated: true,
                    controlStateSchema: .text,
                    defaultAriaRole: "textbox"
                ),
                FyreElementDefinitionSpec(
                    tagName: "ConsentChip",
                    observedAttributes: ["checked"],
                    formAssociated: true,
                    controlStateSchema: .checked,
                    defaultAriaRole: "checkbox"
                ),
                FyreElementDefinitionSpec(
                    tagName: "TagSelector",
                    observedAttributes: ["values"],
                    formAssociated: true,
                    controlStateSchema: .selection,
                    defaultAriaRole: "listbox"
                ),
                FyreElementDefinitionSpec(
                    tagName: "BirthdayInput",
                    observedAttributes: ["value"],
                    formAssociated: true,
                    controlStateSchema: .date
                ),
                FyreElementDefinitionSpec(
                    tagName: "VacationDates",
                    observedAttributes: ["dates"],
                    formAssociated: true,
                    controlStateSchema: .multiDate
                ),
                FyreElementDefinitionSpec(
                    tagName: "SwatchPicker",
                    observedAttributes: ["color"],
                    formAssociated: true,
                    controlStateSchema: .color
                ),
            ],
            modifiers: ["padding", "foregroundStyle"],
            nativeFunctions: ["scrollToTop"],
            capabilityIDs: [FyreCapabilityID.clipboard]
        )

        try await host.registerDialectManifest(manifest)
        let queried = try #require(await host.queryDialectManifest())
        #expect(queried == manifest)

        // Verify manifest-driven controlState inference during VML parsing in crane-mock.
        let tabID = try await host.createTab(initialURL: nil, geometry: GeometrySnapshot())
        host.loadVML(
            """
            <VStack>
              <Link href="https://fyre.dev">Docs</Link>
              <RatingBar value="3.5" min="0" max="5" step="0.5" />
              <PinInput value="4242" />
              <ConsentChip checked="true" />
              <TagSelector values="swift,zig" />
              <BirthdayInput value="2026-12-13" />
              <VacationDates dates="2026-12-24,2026-12-25" />
              <SwatchPicker color="#FF3366" />
            </VStack>
            """,
            into: tabID,
            url: URL(string: "https://fyre.local/custom-controls")
        )

        let root = try #require(host.currentRoot(for: tabID))
        let rating = try #require(findElement(named: "RatingBar", in: root))
        #expect(rating.controlState == .numeric(value: 3.5, min: 0.0, max: 5.0, step: 0.5))

        let pin = try #require(findElement(named: "PinInput", in: root))
        #expect(pin.controlState == .text(value: "4242", selectionStart: nil, selectionEnd: nil))

        let chip = try #require(findElement(named: "ConsentChip", in: root))
        #expect(chip.controlState == .checked(true))

        let selector = try #require(findElement(named: "TagSelector", in: root))
        #expect(selector.controlState == .selection(values: ["swift", "zig"]))

        let birthday = try #require(findElement(named: "BirthdayInput", in: root))
        #expect(birthday.controlState == .date(iso8601: "2026-12-13"))

        let vacation = try #require(findElement(named: "VacationDates", in: root))
        #expect(vacation.controlState == .multiDate(iso8601Values: ["2026-12-24", "2026-12-25"]))

        let swatch = try #require(findElement(named: "SwatchPicker", in: root))
        #expect(swatch.controlState == .color(cssValue: "#FF3366"))

        await host.shutdown()
    }

    // MARK: - Capability & Native Function Hooks (Deadlock-Free Round-Trips)

    @Test("LocalVMLMockHost & ProgrammaticMockHost invokeCapability and invokeNativeFunction round-trip without deadlock")
    func capabilityAndNativeFunctionHooksRoundTrip() async throws {
        let hosts: [any FyreEngineHost] = [LocalVMLMockHost(), ProgrammaticMockHost()]

        for host in hosts {
            try await host.start()
            await host.registerCapability(TestCapabilityProvider(capabilityID: FyreCapabilityID.clipboard))

            // Without hook installed, invokeCapability rejects cleanly.
            await #expect(throws: FyreHostBridgeError.self) {
                _ = try await host.invokeCapability(
                    id: FyreCapabilityID.clipboard,
                    method: "readText",
                    payloadJSON: Data("{}".utf8)
                )
            }

            let clipboardStorage = Mutex<String>("")
            await host.setCapabilityInvokeHook { capabilityID, method, payloadJSON in
                if capabilityID == FyreCapabilityID.clipboard && method == "writeText" {
                    let obj = (try? JSONSerialization.jsonObject(with: payloadJSON) as? [String: Any]) ?? [:]
                    let text = obj["text"] as? String ?? ""
                    clipboardStorage.withLock { $0 = text }
                    return Data("{\"ok\":true}".utf8)
                }
                if capabilityID == FyreCapabilityID.clipboard && method == "readText" {
                    let current = clipboardStorage.withLock { $0 }
                    return Data("{\"value\":\"\(current)\"}".utf8)
                }
                return Data("{\"error\":\"unknown\"}".utf8)
            }

            let writeResp = try await host.invokeCapability(
                id: FyreCapabilityID.clipboard,
                method: "writeText",
                payloadJSON: Data("{\"text\":\"hello-crane\"}".utf8)
            )
            #expect(String(data: writeResp, encoding: .utf8) == "{\"ok\":true}")

            let readResp = try await host.invokeCapability(
                id: FyreCapabilityID.clipboard,
                method: "readText",
                payloadJSON: Data("{}".utf8)
            )
            #expect(String(data: readResp, encoding: .utf8) == "{\"value\":\"hello-crane\"}")

            // Unregistered capability ID rejected by crane-mock.
            await #expect(throws: FyreHostBridgeError.self) {
                _ = try await host.invokeCapability(
                    id: "fyre.unregistered",
                    method: "ping",
                    payloadJSON: Data("{}".utf8)
                )
            }

            // Native function hook round-trip + invalid tab error.
            let tabID = try await host.createTab(initialURL: nil, geometry: GeometrySnapshot())
            await host.setNativeFunctionInvokeHook { invokedTab, invokedNode, name, argJSON in
                let argText = String(data: argJSON, encoding: .utf8) ?? ""
                return Data("{\"tab\":\(invokedTab),\"node\":\(invokedNode),\"fn\":\"\(name)\",\"arg\":\(argText)}".utf8)
            }

            let fnResp = try await host.invokeNativeFunction(
                tabID: tabID,
                nodeID: 42,
                name: "scrollToTop",
                argumentJSON: Data("{\"animated\":true}".utf8)
            )
            #expect(
                String(data: fnResp, encoding: .utf8)
                    == "{\"tab\":\(tabID),\"node\":42,\"fn\":\"scrollToTop\",\"arg\":{\"animated\":true}}"
            )

            // Non-existent tab returns noSuchTab.
            await #expect(throws: FyreHostBridgeError.noSuchTab(999_999)) {
                _ = try await host.invokeNativeFunction(
                    tabID: 999_999,
                    nodeID: 1,
                    name: "scrollToTop",
                    argumentJSON: Data("{}".utf8)
                )
            }

            // Concurrent burst across multiple tasks completes without deadlock.
            try await withThrowingTaskGroup(of: Data.self) { group in
                for i in 0..<16 {
                    group.addTask {
                        try await host.invokeNativeFunction(
                            tabID: tabID,
                            nodeID: FyreNodeID(i + 1),
                            name: "burst",
                            argumentJSON: Data("\(i)".utf8)
                        )
                    }
                }
                var count = 0
                for try await data in group {
                    #expect(!data.isEmpty)
                    count += 1
                }
                #expect(count == 16)
            }

            await host.setCapabilityInvokeHook(nil)
            await host.setNativeFunctionInvokeHook(nil)
            await host.shutdown()
        }
    }

    // MARK: - DevTools v0.2.0 Lifecycle Backed by crane-mock

    @Test("LocalVMLMockHost and ProgrammaticMockHost startDevTools/stopDevTools are backed by crane-mock v0.2.0")
    func devToolsLifecycleBackedByCraneMock() async throws {
        let localHost = LocalVMLMockHost()
        try await localHost.start()
        #expect(localHost.queryDevToolsInfo() == nil)

        let opts = FyreDevToolsOptions(
            enabled: true,
            host: "127.0.0.1",
            port: 9440,
            enableMCP: true,
            mcpPort: 9441
        )
        let started = try #require(try await localHost.startDevTools(opts))
        #expect(started.port == 9440)
        #expect(started.inspectorURL?.absoluteString == "ws://127.0.0.1:9440/devtools/page/1")
        #expect(started.frontendURL?.absoluteString == "http://127.0.0.1:9440/")
        #expect(started.mcpURL?.absoluteString == "http://127.0.0.1:9441/mcp")
        #expect(localHost.queryDevToolsInfo() == started)

        await localHost.stopDevTools()
        #expect(localHost.queryDevToolsInfo() == nil)

        // Restart DevTools and verify shutdown auto-stops it.
        _ = try await localHost.startDevTools(FyreDevToolsOptions(enabled: true, host: "127.0.0.1", port: 9442))
        #expect(localHost.queryDevToolsInfo()?.port == 9442)
        await localHost.shutdown()
        #expect(localHost.queryDevToolsInfo() == nil)

        // ProgrammaticMockHost also drives crane-mock DevTools state.
        let progHost = ProgrammaticMockHost()
        try await progHost.start()
        let progInfo = try #require(try await progHost.startDevTools(opts))
        #expect(progInfo == started)
        #expect(progHost.queryDevToolsInfo() == started)
        await progHost.stopDevTools()
        #expect(progHost.queryDevToolsInfo() == nil)
        await progHost.shutdown()
    }
}
