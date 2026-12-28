import Foundation
import SwiftUI

extension Binding: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        // SwiftUI Bindings cannot be created at parse time since they need runtime FyreNode access.
        // Use NodeAttributeReference instead, which reads one-way from attr(name) and dispatches
        // standard upward DOM events without mutating DOM attributes locally.
        return nil
    }
}

/// Shared JSON detail encoding helpers for ``NodeAttributeReference`` upward DOM events.
private enum UnidirectionalEventJSON {
    static func escapeJSONString(_ value: String) -> String {
        var result = "\""
        result.reserveCapacity(value.utf8.count + 2)
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x22: // '"'
                result.append("\\\"")
            case 0x5C: // '\'
                result.append("\\\\")
            case 0x08: // '\b'
                result.append("\\b")
            case 0x0C: // '\f'
                result.append("\\f")
            case 0x0A: // '\n'
                result.append("\\n")
            case 0x0D: // '\r'
                result.append("\\r")
            case 0x09: // '\t'
                result.append("\\t")
            case 0x00...0x1F:
                let hex = String(scalar.value, radix: 16, uppercase: false)
                result.append(hex.count == 1 ? "\\u000\(hex)" : "\\u00\(hex)")
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        result.append("\"")
        return result
    }

    static func encode(attribute: String, int value: Int) -> String {
        #"{"attribute":\#(escapeJSONString(attribute)),"value":\#(value)}"#
    }

    static func encode(attribute: String, double value: Double) -> String {
        guard value.isFinite else {
            return #"{"attribute":\#(escapeJSONString(attribute))}"#
        }
        let normalized = value == 0 ? 0.0 : value
        return #"{"attribute":\#(escapeJSONString(attribute)),"value":\#(normalized)}"#
    }

    static func encode(attribute: String, string value: String) -> String {
        #"{"attribute":\#(escapeJSONString(attribute)),"value":\#(escapeJSONString(value))}"#
    }

    static func encode(attribute: String, rawJSON valueJSON: String) -> String {
        #"{"attribute":\#(escapeJSONString(attribute)),"value":\#(valueJSON)}"#
    }
}

/// Strictly unidirectional attribute reference parsed exclusively from one-way `attr(name)` syntax.
///
/// Two-way `$`-prefixed binding syntax is forbidden in Fyre (`client-spec` §7.4).
/// SwiftUI modifiers whose native API takes a `Binding<Value>` (such as `.sheet(isPresented:)`,
/// `.fullScreenCover(isPresented:)`, `.alert(isPresented:)`, and `.searchable(text:)`) wrap a
/// ``NodeAttributeReference`` into a one-way `Binding` whose getter reads authoritative state from
/// `node.attributes` and whose setter **NEVER** mutates `node.attributes` locally — instead, it
/// dispatches a standard upward DOM `CustomEvent` (`"dismiss"`, `"input"`, or `"change"`).
///
/// ## Usage in Markup
/// ```vml
/// <VStack showAlert="false" style="alert('Delete?', isPresented: attr(showAlert), actions: :deleteActions)">
///     <Text>One photo</Text>
///     <Button template="deleteActions" role="destructive">Delete</Button>
/// </VStack>
/// ```
struct NodeAttributeReference<Value>: @unchecked Sendable, SyntaxConvertible {
    /// Exact camelCase attribute name (e.g. `"showAlert"`).
    let attributeName: String
    private let type: ModifierAttrType?
    private let fallback: ModifierExpr?

    init(attributeName: String) {
        self.attributeName = attributeName
        self.type = nil
        self.fallback = nil
    }

    init?(syntax: ModifierExpr) {
        switch syntax {
        case .attr(let attrName, let type, let fallback):
            guard !attrName.isEmpty else { return nil }
            self.attributeName = attrName
            self.type = type
            self.fallback = fallback
        default:
            // Strictly unidirectional: `$identifier` two-way bindings are forbidden.
            return nil
        }
    }

    // MARK: - Reading

    /// Whether the attribute is true. Without a known value, the fallback counts.
    @MainActor
    func value(on node: FyreNode) -> Bool where Value == Bool {
        node.bool(for: attributeName, isPresence: type == .boolean) ?? fallback(on: node) ?? false
    }

    /// The text of the attribute, or else the fallback.
    @MainActor
    func text(on node: FyreNode) -> String? {
        node.attributeValue(for: attributeName) ?? fallback(on: node)
    }

    /// What the style writes for an element without the attribute, such as `.medium`.
    @MainActor
    func fallbackSyntax(on node: FyreNode) -> ModifierExpr? {
        fallback.map { ModifierParser.resolve($0, on: node) }
    }

    /// The number in the attribute. If it holds none, the fallback counts.
    @MainActor
    private func number(on node: FyreNode) -> Double {
        node.attributeValue(for: attributeName).flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil }
            ?? fallback(on: node) ?? 0
    }

    @MainActor
    private func fallback<Result: SyntaxConvertible>(on node: FyreNode) -> Result? {
        fallback.flatMap { Result(syntax: ModifierParser.resolve($0, on: node)) }
    }

    // MARK: - Reporting

    /// Notes which value the attribute should have, and says whether the page has to hear of it. If the attribute has that
    /// one already, it only has to when it has last heard of another one: a slow page has not answered that yet.
    @MainActor
    func isNews(json value: String, isInAttribute: Bool, for node: FyreNode) -> Bool {
        guard !isInAttribute || (node.toldValues[attributeName] ?? value) != value else { return false }
        node.toldValues[attributeName] = value
        return true
    }

    /// Tells the page which value the attribute should have, if it has to hear of it.
    @MainActor
    func report(
        json value: String, isInAttribute: Bool, to node: FyreNode, in session: FyreTabSession,
        as event: String = "change", isFromUser: Bool
    ) {
        guard isNews(json: value, isInAttribute: isInAttribute, for: node) else { return }
        let detailJSON = UnidirectionalEventJSON.encode(attribute: attributeName, rawJSON: value)
        session.dispatchCustomEvent(node.id, name: event, detailJSON: detailJSON, isFromUser: isFromUser)
    }

    /// Tells the page that a form in what `node` has opened wants to close it, and which button has sent the form.
    @MainActor
    func reportDismissal(
        returning returnValue: String?, by node: FyreNode, in session: FyreTabSession
    ) where Value == Bool {
        guard isNews(json: "false", isInAttribute: !value(on: node), for: node) else { return }
        var detailJSON = UnidirectionalEventJSON.encode(attribute: attributeName, rawJSON: "false")
        if let returnValue {
            detailJSON = String(detailJSON.dropLast()) + #","returnValue":\#(UnidirectionalEventJSON.escapeJSONString(returnValue))}"#
        }
        session.dispatchCustomEvent(node.id, name: "dismiss", detailJSON: detailJSON, isFromUser: false)
    }

    @MainActor
    func report(
        _ value: Bool, insteadOf known: Bool, to node: FyreNode, in session: FyreTabSession,
        as event: String = "change", isFromUser: Bool
    ) {
        report(
            json: value ? "true" : "false", isInAttribute: value == known, to: node, in: session,
            as: event, isFromUser: isFromUser
        )
    }

    @MainActor
    func report(
        _ value: String?, insteadOf known: String?, to node: FyreNode, in session: FyreTabSession,
        as event: String = "change", isFromUser: Bool
    ) {
        report(
            json: value.map(UnidirectionalEventJSON.escapeJSONString) ?? "null", isInAttribute: value == known,
            to: node, in: session, as: event, isFromUser: isFromUser
        )
    }

    /// Tells the page that an element has got the focus, or has lost it.
    ///
    /// SwiftUI updates the lower of two fields first. But a page with one value for both has to hear last who has the focus.
    @MainActor
    func reportFocus(
        _ focus: FocusState<String?>.Binding, equals value: String, to node: FyreNode, in session: FyreTabSession
    ) {
        let newValue = focus.wrappedValue
        func send() {
            report(newValue, insteadOf: text(on: node) == value ? value : nil, to: node, in: session, isFromUser: false)
        }
        if newValue == nil {
            send()
        } else {
            Task { if focus.wrappedValue == newValue { send() } }
        }
    }

    // MARK: - Bindings

    /// Creates a unidirectional SwiftUI `Binding<Bool>` for modal/sheet/dialog presentation modifiers.
    ///
    /// Reads ``value(on:)`` downward; on upward SwiftUI writeback, NEVER
    /// mutates `node.attributes` and dispatches `"dismiss"` (when `false`) or `"change"` (when `true`).
    @MainActor
    func presentationBinding(
        node: FyreNode,
        session: FyreTabSession
    ) -> Binding<Value> where Value == Bool {
        let _ = node.attributes[self.attributeName]

        return Binding(
            get: {
                value(on: node)
            },
            set: { newValue in
                report(
                    newValue, insteadOf: value(on: node), to: node, in: session,
                    as: newValue ? "change" : "dismiss", isFromUser: true
                )
            }
        )
    }

    @MainActor
    func presentationBinding(
        node: FyreNode?,
        session: FyreTabSession?
    ) -> Binding<Value> where Value == Bool {
        guard let node, let session else {
            return .constant(false)
        }
        return presentationBinding(node: node, session: session)
    }

    /// Creates a unidirectional SwiftUI `Binding<Bool>` that dispatches `"change"` on writes
    /// without mutating `node.attributes` locally.
    @MainActor
    func changeBinding(
        node: FyreNode,
        session: FyreTabSession,
        isFromUser: Bool = true
    ) -> Binding<Value> where Value == Bool {
        let _ = node.attributes[self.attributeName]

        return Binding(
            get: {
                value(on: node)
            },
            set: { newValue in
                report(newValue, insteadOf: value(on: node), to: node, in: session, isFromUser: isFromUser)
            }
        )
    }

    @MainActor
    func changeBinding(
        node: FyreNode?,
        session: FyreTabSession?,
        isFromUser: Bool = true
    ) -> Binding<Value> where Value == Bool {
        guard let node, let session else {
            return .constant(false)
        }
        return changeBinding(node: node, session: session, isFromUser: isFromUser)
    }

    /// Creates a unidirectional SwiftUI `Binding<String>` for search/text-input modifiers that
    /// dispatches `"input"` upward without mutating `node.attributes` locally.
    @MainActor
    func inputBinding(
        node: FyreNode,
        session: FyreTabSession
    ) -> Binding<Value> where Value == String {
        let _ = node.attributes[self.attributeName]

        return Binding(
            get: {
                text(on: node) ?? ""
            },
            set: { newValue in
                report(newValue, insteadOf: text(on: node) ?? "", to: node, in: session, as: "input", isFromUser: true)
            }
        )
    }

    /// Dispatches `"input"` with a text that the user has typed.
    @MainActor
    func sendInput(_ text: String, node: FyreNode, session: FyreTabSession) where Value == String {
        let detailJSON = UnidirectionalEventJSON.encode(attribute: attributeName, string: text)
        session.dispatchCustomEvent(node.id, name: "input", detailJSON: detailJSON, isFromUser: true)
    }

    @MainActor
    func inputBinding(
        node: FyreNode?,
        session: FyreTabSession?
    ) -> Binding<Value> where Value == String {
        guard let node, let session else {
            return .constant("")
        }
        return inputBinding(node: node, session: session)
    }

    /// Creates a unidirectional SwiftUI `Binding<String>` that dispatches `"change"` upward
    /// without mutating `node.attributes` locally.
    @MainActor
    func changeBinding(
        node: FyreNode,
        session: FyreTabSession,
        isFromUser: Bool = true
    ) -> Binding<Value> where Value == String {
        let _ = node.attributes[self.attributeName]

        return Binding(
            get: {
                text(on: node) ?? ""
            },
            set: { newValue in
                report(newValue, insteadOf: text(on: node) ?? "", to: node, in: session, isFromUser: isFromUser)
            }
        )
    }

    @MainActor
    func changeBinding(
        node: FyreNode?,
        session: FyreTabSession?,
        isFromUser: Bool = true
    ) -> Binding<Value> where Value == String {
        guard let node, let session else {
            return .constant("")
        }
        return changeBinding(node: node, session: session, isFromUser: isFromUser)
    }

    /// Creates a unidirectional SwiftUI `Binding<String?>` that dispatches `"change"` upward
    /// without mutating `node.attributes` locally.
    @MainActor
    func changeBinding(
        node: FyreNode,
        session: FyreTabSession,
        isFromUser: Bool = true
    ) -> Binding<Value> where Value == String? {
        let _ = node.attributes[self.attributeName]

        return Binding(
            get: {
                text(on: node)
            },
            set: { newValue in
                report(newValue, insteadOf: text(on: node), to: node, in: session, isFromUser: isFromUser)
            }
        )
    }

    @MainActor
    func changeBinding(
        node: FyreNode?,
        session: FyreTabSession?,
        isFromUser: Bool = true
    ) -> Binding<Value> where Value == String? {
        guard let node, let session else {
            return .constant(nil)
        }
        return changeBinding(node: node, session: session, isFromUser: isFromUser)
    }

    /// Creates a unidirectional SwiftUI `Binding<Double>` that dispatches `"change"` upward
    /// without mutating `node.attributes` locally.
    @MainActor
    func changeBinding(
        node: FyreNode,
        session: FyreTabSession,
        isFromUser: Bool = true
    ) -> Binding<Value> where Value == Double {
        let _ = node.attributes[self.attributeName]
        let attributeName = self.attributeName

        return Binding(
            get: {
                number(on: node)
            },
            set: { newValue in
                guard newValue.isFinite else { return }
                let detailJSON = UnidirectionalEventJSON.encode(attribute: attributeName, double: newValue)
                session.dispatchCustomEvent(node.id, name: "change", detailJSON: detailJSON, isFromUser: isFromUser)
            }
        )
    }

    @MainActor
    func changeBinding(
        node: FyreNode?,
        session: FyreTabSession?,
        isFromUser: Bool = true
    ) -> Binding<Value> where Value == Double {
        guard let node, let session else {
            return .constant(0)
        }
        return changeBinding(node: node, session: session, isFromUser: isFromUser)
    }

    /// Creates a unidirectional SwiftUI `Binding<Int>` that dispatches `"change"` upward
    /// without mutating `node.attributes` locally.
    @MainActor
    func changeBinding(
        node: FyreNode,
        session: FyreTabSession,
        isFromUser: Bool = true
    ) -> Binding<Value> where Value == Int {
        let _ = node.attributes[self.attributeName]
        let attributeName = self.attributeName

        return Binding(
            get: {
                node.attributeValue(for: attributeName).flatMap(Int.init) ?? fallback(on: node) ?? 0
            },
            set: { newValue in
                let detailJSON = UnidirectionalEventJSON.encode(attribute: attributeName, int: newValue)
                session.dispatchCustomEvent(node.id, name: "change", detailJSON: detailJSON, isFromUser: isFromUser)
            }
        )
    }

    @MainActor
    func changeBinding(
        node: FyreNode?,
        session: FyreTabSession?,
        isFromUser: Bool = true
    ) -> Binding<Value> where Value == Int {
        guard let node, let session else {
            return .constant(0)
        }
        return changeBinding(node: node, session: session, isFromUser: isFromUser)
    }

    static func encodeRawJSONEventDetail(attribute: String, rawJSON: String) -> String {
        UnidirectionalEventJSON.encode(attribute: attribute, rawJSON: rawJSON)
    }
}

extension Binding {
    /// Only gives the value if `isReadOnly`, as on a page that nobody can use now.
    func readOnly(_ isReadOnly: Bool) -> Binding {
        isReadOnly ? .constant(wrappedValue) : self
    }
}
