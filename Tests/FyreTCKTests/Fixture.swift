import Foundation
import FyreBridge
@testable import FyreCraneMock

/// A JSON object of the conformance kit. A field that is missing or has another type fails the test.
struct Fixture {
    enum Problem: Error {
        case field(String, in: String)
    }

    let fields: [String: Any]

    init(_ fields: [String: Any]) {
        self.fields = fields
    }

    init(contentsOf url: URL) throws {
        guard let fields = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
            throw Problem.field("the whole file", in: url.lastPathComponent)
        }
        self.fields = fields
    }

    func has(_ name: String) -> Bool {
        fields[name].map { !($0 is NSNull) } ?? false
    }

    func get<Value>(_ name: String, as type: Value.Type = Value.self) throws -> Value {
        guard let value = fields[name] as? Value else {
            throw Problem.field(name, in: "\(fields["id"] ?? fields["name"] ?? fields.keys.sorted())")
        }
        return value
    }

    /// The field, or `nil` if it is `null` or missing.
    func optional<Value>(_ name: String, as type: Value.Type = Value.self) throws -> Value? {
        has(name) ? try get(name) : nil
    }

    func object(_ name: String) throws -> Fixture { Fixture(try get(name)) }
    func objects(_ name: String) throws -> [Fixture] { try get(name, as: [[String: Any]].self).map(Fixture.init) }
    func string(_ name: String) throws -> String { try get(name) }
    func strings(_ name: String) throws -> [String] { try get(name) }
    func bool(_ name: String) throws -> Bool { try get(name) }
    func int(_ name: String) throws -> Int { try get(name) }
    func double(_ name: String) throws -> Double { try get(name) }
    func number(_ name: String) throws -> UInt64 { try get(name, as: NSNumber.self).uint64Value }
    func numbers(_ name: String) throws -> [UInt64] { try get(name, as: [NSNumber].self).map(\.uint64Value) }
    func url(_ name: String) throws -> URL { URL(string: try string(name)) ?? CraneWireDecoder.fallbackURL }

    func bytes(_ name: String) throws -> Data {
        let digits = Array(try string(name))
        return Data(stride(from: 0, to: digits.count, by: 2).compactMap { UInt8(String(digits[$0...($0 + 1)]), radix: 16) })
    }

    /// The case of an enumeration with this number on the wire.
    func choice<Value>(_ name: String, of values: [Value]) throws -> Value {
        let index = try int(name)
        guard values.indices.contains(index) else { throw Problem.field(name, in: "\(index)") }
        return values[index]
    }
}

// MARK: - The Records of the Wire

extension Fixture {
    func node() throws -> FyreSubtreeNode {
        let attributes = try optional("attributes", as: [[String: Any]].self)?.map(Fixture.init) ?? []
        return FyreSubtreeNode(
            id: try number("id"),
            kind: FyreNodeKind(rawValue: UInt8(try int("kind"))) ?? .element,
            tagName: try string("tag_name"),
            textValue: try optional("text_value") ?? "",
            attributes: Dictionary(uniqueKeysWithValues: try attributes.map { (try $0.string("key"), try $0.string("value")) }),
            controlState: has("control_state") ? try object("control_state").controlState() : .none,
            interactionStates: FyreInteractionStates(rawValue: UInt32(try optional("interaction_states", as: Int.self) ?? 0)),
            resolvedStyleStatements: try optional("resolved_style_statements"),
            preparedModifiers: FyrePreparedModifiers(rawValue: UInt8(try optional("prepared_modifiers", as: Int.self) ?? 0)),
            children: try objects("children").map { try $0.node() }
        )
    }

    func controlState() throws -> FyreControlState {
        switch try string("kind") {
        case "none": .none
        case "text": .text(
            value: try string("value"),
            selectionStart: try optional("selection_start"),
            selectionEnd: try optional("selection_end")
        )
        case "checked": .checked(try bool("value"))
        case "selection": .selection(values: try strings("values"))
        case "numeric": .numeric(
            value: try double("value"),
            min: try optional("min"),
            max: try optional("max"),
            step: try optional("step")
        )
        case "date": .date(iso8601: try string("value"))
        case "multi_date": .multiDate(iso8601Values: try strings("values"))
        case "color": .color(cssValue: try string("value"))
        case "files": .files(try strings("values"))
        case "json": .json(try string("value"))
        case let kind: throw Problem.field("kind", in: kind)
        }
    }

    func document() throws -> FyreDocument {
        FyreDocument(
            url: try optional("url", as: String.self).flatMap(URL.init(string:)) ?? CraneWireDecoder.fallbackURL,
            title: try optional("title"),
            isFromCache: try optional("is_from_cache") ?? false,
            clearsSavedTemplates: try optional("clears_saved_templates") ?? false,
            lifecycleTemplates: try optional("templates", as: [[String: Any]].self)?.map(Fixture.init).map { template in
                FyreDocument.LifecycleTemplate(
                    kind: try template.choice("kind", of: [.launch, .connecting, .disconnected, .error]),
                    presentation: try template.choice("presentation", of: [.automatic, .overlay, .replace]),
                    root: try template.object("root").node()
                )
            } ?? [],
            root: try object("root").node()
        )
    }

    func renderOp() throws -> RenderOp {
        switch try string("op") {
        case "reset_document": .resetDocument(try document())
        case "insert_subtree": .insertSubtree(
            parentID: try number("parent_id"),
            previousSiblingID: try optional("previous_sibling_id", as: NSNumber.self)?.uint64Value,
            node: try object("node").node()
        )
        case "remove_node": .removeNode(nodeID: try number("node_id"))
        case "set_attribute":
            .setAttribute(nodeID: try number("node_id"), name: try string("name"), value: try string("value"))
        case "remove_attribute": .removeAttribute(nodeID: try number("node_id"), name: try string("name"))
        case "set_text": .setText(nodeID: try number("node_id"), text: try string("text"))
        case "set_control_state": .setControlState(
            nodeID: try number("node_id"),
            state: try object("state").controlState(),
            acknowledgedEditRevision: try number("acknowledged_edit_revision")
        )
        case "set_focus": .setFocus(nodeID: try optional("node_id", as: NSNumber.self)?.uint64Value)
        case "set_interaction_states": .setInteractionStates(
            nodeID: try number("node_id"),
            states: FyreInteractionStates(rawValue: UInt32(try int("states")))
        )
        case "scroll_to": .scrollTo(
            nodeID: try number("node_id"),
            x: try double("x"),
            y: try double("y"),
            animated: try bool("animated")
        )
        case "scroll_into_view": .scrollIntoView(
            nodeID: try number("node_id"),
            anchor: try choice("anchor", of: [.top, .center, .bottom, .leading, .trailing, .nearest]),
            animated: try bool("animated")
        )
        case "set_resolved_styles":
            .setResolvedStyles(nodeID: try number("node_id"), statements: try optional("statements"))
        case "set_interned_styles": .setInternedStyles(nodeID: try number("node_id"), indices: try get("indices"))
        case "set_prepared_modifiers": .setPreparedModifiers(
            nodeID: try number("node_id"),
            modifiers: FyrePreparedModifiers(rawValue: UInt8(try int("prepared_modifiers")))
        )
        case let op: throw Problem.field("op", in: op)
        }
    }

    /// Fixtures for the store leave out the tab, the time and the animation.
    func commit(tabID: FyreTabID? = nil) throws -> RenderCommit {
        RenderCommit(
            tabID: try tabID ?? number("tab_id"),
            sequence: try optional("sequence_str", as: String.self).flatMap(UInt64.init) ?? number("sequence"),
            timestampNanoseconds: try optional("timestamp_ns", as: NSNumber.self)?.uint64Value ?? 0,
            animation: try optional("animation"),
            ops: try objects("ops").map { try $0.renderOp() },
            styleTable: try optional("style_table") ?? []
        )
    }

    func inputEvent() throws -> FyreInputEvent {
        switch try string("kind") {
        case "activate": .activate(nodeID: try number("node_id"))
        case "set_validity": .setValidity(nodeID: try number("node_id"), message: try optional("message"))
        case "edit_control": .editControl(
            nodeID: try number("node_id"),
            state: try object("state").controlState(),
            editRevision: try number("edit_revision"),
            isFinal: try bool("is_final"),
            isFromUser: try bool("is_from_user")
        )
        case "key": .key(
            nodeID: try optional("node_id", as: NSNumber.self)?.uint64Value,
            key: try string("key"),
            code: try string("code"),
            isDown: try bool("is_down"),
            modifiers: FyreKeyModifiers(rawValue: UInt32(try int("modifiers")))
        )
        case "ime": .ime(
            nodeID: try number("node_id"),
            phase: try choice("phase", of: [.start, .update, .end, .cancel]),
            text: try string("text")
        )
        case "focus": .focus(nodeID: try optional("node_id", as: NSNumber.self)?.uint64Value)
        case "hover": .hover(nodeID: try number("node_id"), isHovering: try bool("is_hovering"))
        case "custom_event": .customEvent(
            nodeID: try number("node_id"),
            name: try string("name"),
            detailJSON: try optional("detail_json"),
            isFromUser: try bool("is_from_user")
        )
        case let kind: throw Problem.field("kind", in: kind)
        }
    }

    func presentationHint() throws -> FyrePresentationHint? {
        try choice("presentation_hint", of: [nil, .push, .replace, .sheet, .fullScreenCover, .popToRoot])
    }

    /// The scenarios leave out the tab.
    func navigationEvent(tabID: FyreTabID? = nil) throws -> FyreNavigationEvent {
        FyreNavigationEvent(
            tabID: try tabID ?? number("tab_id"),
            kind: try choice("kind", of: [
                .committed, .sameDocumentPush, .sameDocumentReplace, .sameDocumentTraverse,
            ]),
            url: try url("url"),
            title: try optional("title"),
            entryIndex: try int("entry_index"),
            entryKey: try string("entry_key"),
            presentationHint: try presentationHint(),
            isRestored: try bool("is_restored"),
            sourceNodeID: try optional("source_node_id", as: NSNumber.self)?.uint64Value
        )
    }

    func navigationStart() throws -> FyreNavigationStart {
        FyreNavigationStart(
            tabID: try number("tab_id"),
            url: try url("url"),
            entryKey: try optional("entry_key"),
            presentationHint: try presentationHint(),
            sourceNodeID: try optional("source_node_id", as: NSNumber.self)?.uint64Value
        )
    }

    func abortReason() throws -> FyreNavigationAbortReason {
        try choice("reason", of: [.superseded, .stopped, .noPage, .file, .failure, .otherWebsite])
    }

    func dialogRequest() throws -> FyreDialogRequest {
        let message = try string("message")
        let kind: FyreDialogKind = switch try int("kind") {
        case 0: .alert(message: message)
        case 1: .confirm(message: message)
        case 2: .prompt(message: message, defaultText: try string("default_text"))
        case 3: .leavePage
        case 4: .sendAgain
        case let kind: throw Problem.field("kind", in: "\(kind)")
        }
        return FyreDialogRequest(id: try number("id"), tabID: try number("tab_id"), origin: try string("origin"), kind: kind)
    }

    /// The scenarios leave out the tab and the ID.
    func fileOffer(id: UInt64? = nil, tabID: FyreTabID? = nil) throws -> FyreFileOffer {
        FyreFileOffer(
            id: try id ?? number("id"),
            tabID: try tabID ?? number("tab_id"),
            url: try url("url"),
            name: try string("name"),
            mimeType: try string("type"),
            size: try optional("size", as: NSNumber.self)?.uint64Value,
            isAttachment: try bool("is_attachment"),
            hasUserActivation: try bool("has_user_activation")
        )
    }

    /// The scenarios leave out the tab and the ID.
    func fileProgress(id: UInt64? = nil, tabID: FyreTabID? = nil) throws -> FyreFileProgress {
        FyreFileProgress(
            id: try id ?? number("id"),
            tabID: try tabID ?? number("tab_id"),
            received: try number("received"),
            state: try choice("state", of: [.loading, .complete, .brokenOff, .notWritten])
        )
    }

    func resourceRequest() throws -> FyreResourceRequest {
        FyreResourceRequest(
            id: try number("id"),
            nodeID: try number("node_id"),
            kind: try choice("kind", of: FyreResourceRequest.Kind.allCases),
            url: try url("url"),
            accept: try string("accept"),
            maxBytes: try optional("max_bytes", as: NSNumber.self)?.uint64Value,
            knownVersion: try optional("known_version"),
            range: try has("range") ? object("range").resourceRange() : nil
        )
    }

    private func resourceRange() throws -> FyreResourceRequest.Range {
        FyreResourceRequest.Range(
            offset: try number("offset"), length: try optional("length", as: NSNumber.self)?.uint64Value
        )
    }

    func resourceEvent() throws -> FyreResourceEvent {
        let part: FyreResourceEvent.Part = switch try string("part_name") {
        case "answer":
            .answer(FyreResourceAnswer(
                url: try url("url"),
                status: try int("status"),
                mimeType: try string("type"),
                size: try optional("size", as: NSNumber.self)?.uint64Value,
                offset: try number("offset"),
                version: try optional("version"),
                mayBeKept: try bool("can_be_kept")
            ))
        case "bytes": .bytes(try bytes("bytes_hex"))
        case "end": .end
        case "failure": .failure(try choice("reason", of: [.noAnswer, .notAllowed, .tooLarge, .damaged]))
        case let name: throw Problem.field("part_name", in: name)
        }
        return FyreResourceEvent(id: try number("id"), tabID: try number("tab_id"), part: part)
    }

    func invalidControls() throws -> FyreInvalidControls {
        FyreInvalidControls(
            tabID: try number("tab_id"),
            controls: try objects("controls").map {
                FyreInvalidControls.Control(nodeID: try $0.number("node_id"), message: try $0.string("message"))
            }
        )
    }

    func dismissal() throws -> FyreDismissal {
        FyreDismissal(
            tabID: try number("tab_id"), nodeID: try number("node_id"), returnValue: try optional("return_value")
        )
    }

    func navigationFailure() throws -> FyreNavigationFailure {
        FyreNavigationFailure(
            url: try url("url"),
            message: try string("message"),
            statusCode: try optional("status_code"),
            isOffline: try bool("is_offline")
        )
    }

    func connectionState() throws -> FyreConnectionState {
        switch try string("kind") {
        case "launch": .launch
        case "connecting": .connecting
        case "connected": .connected
        case "disconnected": .disconnected(reason: try optional("reason"))
        case "error": .error(try object("failure").navigationFailure())
        case let kind: throw Problem.field("kind", in: kind)
        }
    }

    /// The scenarios leave out the tab.
    func fontFace(tabID: FyreTabID? = nil) throws -> FyreFontFacePayload {
        FyreFontFacePayload(
            tabID: try tabID ?? number("tab_id"),
            nodeID: try number("node_id"),
            descriptor: FyreFontFaceDescriptor(
                family: try string("family"),
                sourceURL: try has("src_url") ? url("src_url") : nil,
                weight: FyreFontWeight(rawValue: try int("weight")) ?? .regular,
                style: try choice("style", of: [.normal, .italic, .oblique]),
                display: try choice("display", of: [.auto, .block, .swap, .fallback, .optional])
            ),
            data: try has("font_bytes_hex") ? bytes("font_bytes_hex") : nil
        )
    }

    func openURLRequest(tabID: FyreTabID? = nil) throws -> FyreOpenURLRequest {
        FyreOpenURLRequest(
            tabID: try tabID ?? number("tab_id"),
            url: try url("url"),
            target: try choice("target", of: [.browser, .newWindow]),
            hasUserActivation: try bool("has_user_activation"),
            windowName: try optional("window_name"),
            windowFeatures: try string("window_features")
        )
    }

    /// The cases that are not on the wire leave out the ID and the tab.
    func call(id: UInt64? = nil, tabID: FyreTabID? = nil) throws -> FyreCall {
        FyreCall(
            id: try id ?? number("id"),
            tabID: try tabID ?? number("tab_id"),
            nodeID: try number("node_id"),
            origin: try string("origin"),
            url: try url("url"),
            hasUserActivation: try bool("has_user_activation"),
            target: try string("target"),
            method: try string("method"),
            argumentJSON: try string("argument_json")
        )
    }

    func cancelledRequest() throws -> FyreCancelledRequest {
        FyreCancelledRequest(
            tabID: try number("tab_id"),
            kind: try choice("kind", of: [.dialog, .call]),
            id: try number("id")
        )
    }

    func callResponse() throws -> FyreCallResponse {
        switch try string("kind") {
        case "value": .value(json: try string("json"))
        case "error": .error(FyreCallError(try errorName(), try string("message")))
        case "bytes": .bytes(try bytes("data_hex"))
        case let kind: throw Problem.field("kind", in: kind)
        }
    }

    func errorName() throws -> FyreCallError.Name {
        guard let name = FyreCallError.Name(rawValue: try string("name")) else {
            throw Problem.field("name", in: try string("name"))
        }
        return name
    }

    func devToolsOptions() throws -> FyreDevToolsOptions {
        FyreDevToolsOptions(
            enabled: try bool("enabled"),
            host: try string("host"),
            port: try get("port"),
            enableMCP: try bool("enable_mcp"),
            mcpPort: try get("mcp_port")
        )
    }

    func devToolsInfo() throws -> FyreDevToolsInfo {
        FyreDevToolsInfo(
            inspectorURL: URL(string: try string("inspector_url")),
            frontendURL: URL(string: try string("frontend_url")),
            mcpURL: URL(string: try string("mcp_url")),
            bearerToken: try string("bearer_token"),
            port: try get("port")
        )
    }

    func dialectManifest() throws -> FyreDialectManifest {
        FyreDialectManifest(
            dialect: try string("dialect"),
            contentType: try string("content_type"),
            vssMediaType: try string("vss_media_type"),
            elements: try objects("elements").map { try $0.elementDefinition() },
            modifiers: try strings("modifiers"),
            attributeReferences: try strings("attribute_references"),
            preparedModifiers: try strings("prepared_modifiers"),
            fileModifiers: try strings("file_modifiers"),
            nativeFunctions: try strings("native_functions"),
            capabilityIDs: try strings("capability_ids"),
            validationMessages: try objects("validation_messages").map {
                FyreValidationMessage(key: try $0.string("key"), text: try $0.string("value"))
            }
        )
    }

    /// The cases for styles leave out what they do not need.
    func elementDefinition() throws -> FyreElementDefinitionSpec {
        FyreElementDefinitionSpec(
            tagName: try string("tag_name"),
            observedAttributes: try optional("observed_attributes") ?? [],
            formRole: has("form_role") ? try choice("form_role", of: FyreFormRole.allCases) : .none,
            formRoleAttributes: try optional("form_role_attributes") ?? [],
            controlStateSchema: has("control_state_schema")
                ? try choice("control_state_schema", of: FyreControlStateSchema.allCases) : .none,
            valueAlias: try optional("value_alias") ?? "",
            valueAttributes: try optional("value_attributes") ?? [],
            presenceAttributes: try optional("presence_attributes") ?? [],
            defaultValue: try optional("default_value"),
            valueIsSecret: try optional("value_is_secret") ?? false,
            sendsEachMember: try optional("sends_each_member") ?? false,
            minAttributes: try optional("min_attributes") ?? [],
            maxAttributes: try optional("max_attributes") ?? [],
            stepAttributes: try optional("step_attributes") ?? [],
            defaultMin: try optional("default_min"),
            defaultMax: try optional("default_max"),
            stateAttributes: try optional("state_attributes", as: [[String: Any]].self)?.map(Fixture.init).map { attribute in
                FyreStateAttribute(
                    try attribute.choice("state", of: FyreStateAttribute.State.allCases),
                    try attribute.string("name"),
                    value: try attribute.optional("value")
                )
            } ?? [],
            linkAttributes: try optional("link_attributes") ?? [],
            linkOpens: has("link_opens") ? try choice("link_opens", of: [.inPlace, .push, .inBrowser]) : .inPlace,
            selectionStartAttribute: try optional("selection_start_attribute") ?? "",
            selectionEndAttribute: try optional("selection_end_attribute") ?? "",
            defaultAriaRole: try optional("default_aria_role") ?? "",
            templateSlots: try optional("template_slots") ?? [],
            contextSpecificModifiers: try optional("context_specific_modifiers") ?? false,
            jsProperties: try optional("js_properties") ?? [],
            jsMethods: try optional("js_methods") ?? [],
            dispatchedEvents: try optional("dispatched_events") ?? []
        )
    }
}
