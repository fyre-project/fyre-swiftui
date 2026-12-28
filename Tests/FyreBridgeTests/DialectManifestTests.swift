import Foundation
import Testing
import FyreBridge
@testable import FyreCraneMock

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

@Suite("The dialect manifest and the DevTools")
struct DialectManifestTests {
    // MARK: - Round-Trip

    @Test("DialectManifest wire encode/decode round-trips all fields and all ControlStateSchema values")
    func dialectManifestWireRoundTrip() throws {
        let elements: [FyreElementDefinitionSpec] = try FyreControlStateSchema.allCases.enumerated().map { idx, schema in
            FyreElementDefinitionSpec(
                tagName: "Control\(idx)_\(schema)",
                observedAttributes: ["value", "disabled", "attr\(idx)"],
                formRole: try #require(FyreFormRole(rawValue: UInt8(idx % 4))),
                formRoleAttributes: idx.isMultiple(of: 2) ? ["selection", "attr\(idx)"] : [],
                controlStateSchema: schema,
                valueAlias: idx.isMultiple(of: 2) ? "alias\(idx)" : "",
                sendsEachMember: idx.isMultiple(of: 2),
                defaultMin: idx.isMultiple(of: 2) ? "0" : nil,
                defaultMax: idx.isMultiple(of: 2) ? "\(idx)" : nil,
                linkAttributes: idx.isMultiple(of: 2) ? ["destination", "href"] : [],
                linkOpens: try #require(FyreLinkOpens(rawValue: UInt8(idx % 3))),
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
            attributeReferences: ["sheet.isPresented", "focused.0"],
            fileModifiers: ["fileImporter"],
            nativeFunctions: ["scrollToTop", "sharePayload"],
            capabilityIDs: [FyreCapabilityID.clipboard, FyreCapabilityID.haptics],
            validationMessages: [FyreValidationMessage(key: "tooLong", text: "Use at most {maxlength} characters.")]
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
        prefixEncoder.writeU8(FyreFormRole.none.rawValue)
        prefixEncoder.writeStringList([])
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
            bearerToken: "0123456789abcdef",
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
        // A form control says its value in `value` and its alias only, and the engine says so.
        let oldControl = FyreDialectManifest(
            dialect: "swiftui",
            elements: [FyreElementDefinitionSpec(tagName: "Stars", formRole: .control, controlStateSchema: .numeric, valueAttributes: ["stars"])]
        )
        let refusal = await #expect(throws: FyreHostBridgeError.self) {
            try await host.registerDialectManifest(oldControl)
        }
        #expect("\(String(describing: refusal))".contains("<Stars>") && "\(String(describing: refusal))".contains("valueAlias:"))

        let manifest = FyreDialectManifest(
            dialect: "swiftui",
            contentType: "text/swiftui+vml",
            vssMediaType: "text/swiftui+vss",
            elements: [
                FyreElementDefinitionSpec(tagName: "Link", observedAttributes: ["href"], defaultAriaRole: "link"),
                FyreElementDefinitionSpec(
                    tagName: "RatingBar",
                    observedAttributes: ["value", "min", "max", "step"],
                    formRole: .control,
                    controlStateSchema: .numeric,
                    minAttributes: ["min"],
                    maxAttributes: ["max"],
                    stepAttributes: ["step"],
                    defaultAriaRole: "slider",
                    jsProperties: ["value"],
                    dispatchedEvents: ["input", "change"]
                ),
                FyreElementDefinitionSpec(
                    tagName: "PinInput",
                    observedAttributes: ["value"],
                    formRole: .control,
                    controlStateSchema: .text,
                    valueIsSecret: true,
                    defaultAriaRole: "textbox"
                ),
                FyreElementDefinitionSpec(
                    tagName: "ConsentChip",
                    observedAttributes: ["value", "agreed"],
                    formRole: .control,
                    controlStateSchema: .checked,
                    valueAlias: "agreed",
                    defaultAriaRole: "checkbox"
                ),
                FyreElementDefinitionSpec(
                    tagName: "TagSelector",
                    observedAttributes: ["values"],
                    formRole: .control,
                    controlStateSchema: .selection,
                    valueAlias: "values",
                    stateAttributes: [FyreStateAttribute(.multiple, "multiple")],
                    defaultAriaRole: "listbox"
                ),
                FyreElementDefinitionSpec(
                    tagName: "BirthdayInput",
                    observedAttributes: ["value"],
                    formRole: .control,
                    controlStateSchema: .date,
                    defaultValue: "2000-01-01",
                    stateAttributes: [FyreStateAttribute(.dayOnly, "")]
                ),
                FyreElementDefinitionSpec(
                    tagName: "VacationDates",
                    observedAttributes: ["dates"],
                    formRole: .control,
                    controlStateSchema: .multiDate,
                    valueAlias: "dates"
                ),
                FyreElementDefinitionSpec(
                    tagName: "SwatchPicker",
                    observedAttributes: ["color"],
                    formRole: .control,
                    controlStateSchema: .color,
                    valueAlias: "color"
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
              <Link destination="https://fyre.dev">Docs</Link>
              <RatingBar value="3.5" min="0" max="5" step="0.5" />
              <PinInput value="4242" />
              <ConsentChip agreed="true" />
              <TagSelector values="swift,zig" multiple="true" />
              <BirthdayInput />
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
        #expect(birthday.controlState == .date(iso8601: "2000-01-01"))

        let vacation = try #require(findElement(named: "VacationDates", in: root))
        #expect(vacation.controlState == .multiDate(iso8601Values: ["2026-12-24", "2026-12-25"]))

        let swatch = try #require(findElement(named: "SwatchPicker", in: root))
        #expect(swatch.controlState == .color(cssValue: "#ff3366"))

        await host.shutdown()
    }

    // MARK: - DevTools

    @Test("LocalVMLMockHost and ProgrammaticMockHost startDevTools/stopDevTools are backed by crane-mock")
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
        #expect(started.bearerToken.count == 64)
        #expect(localHost.queryDevToolsInfo() == started)

        await localHost.stopDevTools()
        #expect(localHost.queryDevToolsInfo() == nil)

        // Restart DevTools and verify shutdown auto-stops it.
        _ = try await localHost.startDevTools(FyreDevToolsOptions(enabled: true, host: "127.0.0.1", port: 9442))
        #expect(localHost.queryDevToolsInfo()?.port == 9442)
        #expect(localHost.queryDevToolsInfo()?.bearerToken == "")
        await localHost.shutdown()
        #expect(localHost.queryDevToolsInfo() == nil)

        // ProgrammaticMockHost also drives crane-mock DevTools state.
        let progHost = ProgrammaticMockHost()
        try await progHost.start()
        let progInfo = try #require(try await progHost.startDevTools(opts))
        #expect(progInfo.mcpURL == started.mcpURL)
        // Each start makes a new token.
        #expect(progInfo.bearerToken != started.bearerToken)
        #expect(progHost.queryDevToolsInfo() == progInfo)
        await progHost.stopDevTools()
        #expect(progHost.queryDevToolsInfo() == nil)
        await progHost.shutdown()
    }
}
