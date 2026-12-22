import Foundation
import SwiftUI
import FyreBridge

/// Modifier for synchronizing focus state with a view using unidirectional `attr(name)` reads
/// and standard upward `FyreTabSession.setFocus` / `"change"` DOM events.
public enum FocusedModifier: @unchecked Sendable {
    case focusedBool(NodeAttributeReference<Bool>)
    case focusedEquals(NodeAttributeReference<String>, equals: String)
}

extension FocusedModifier: RuntimeViewModifier {
    public static var baseName: String { "focused" }
    public static var attributeReferences: [String] { ["0"] }

    public init(syntax: ModifierCall) throws {
        var errors: [Error] = []

        // Try focused(attr(name), equals: .value) or focused(attr(name), equals: "value")
        if let equalsArg = syntax.argument(named: "equals") {
            do {
                try syntax.validateArguments(allowedLabels: ["equals"], maxUnlabeled: 1, modifier: "FocusedModifier")
                guard let binding = syntax.unlabeledArgument(at: 0).flatMap({ NodeAttributeReference<String>(syntax: $0.expression) }) else {
                    throw ModifierParseError.missingRequiredArgument(modifier: "FocusedModifier", argument: "binding")
                }
                guard let equalsValue = equalsArg.expression.memberName
                    ?? String(syntax: equalsArg.expression) else {
                    throw ModifierParseError.invalidArgumentValue(modifier: "FocusedModifier", argument: "equals", reason: "expected member access or string literal")
                }
                self = .focusedEquals(binding, equals: equalsValue)
                return
            } catch {
                errors.append(error)
                throw ModifierParseError.noMatchingVariant(modifier: "FocusedModifier", errors: errors)
            }
        }

        // Try focused(attr(name)) for Bool
        do {
            try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "FocusedModifier")
            guard syntax.arguments.count == 1,
                  let binding = syntax.unlabeledArgument(at: 0).flatMap({ NodeAttributeReference<Bool>(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "FocusedModifier", argument: "binding")
            }
            self = .focusedBool(binding)
            return
        } catch {
            errors.append(error)
        }

        throw ModifierParseError.noMatchingVariant(modifier: "FocusedModifier", errors: errors)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .focusedBool(let binding):
            FocusedBoolBody(binding: binding, content: _content)
        case .focusedEquals(let binding, let equals):
            FocusedEqualsBody(binding: binding, equals: equals, content: _content)
        }
    }
}

// MARK: - Boolean Focus

private struct FocusedBoolBody<Content: View>: View {
    let binding: NodeAttributeReference<Bool>
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @FocusState private var isFocused: Bool
    @State private var suppressedEchoValue: Bool?

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    var body: some View {
        if !effectiveFrozen, let activeNode, let activeSession {
            content
                .focused($isFocused)
                .onChange(of: isFocused) { _, newValue in
                    guard !effectiveFrozen else { return }
                    if suppressedEchoValue == newValue {
                        suppressedEchoValue = nil
                        return
                    }
                    suppressedEchoValue = nil

                    if newValue {
                        if activeSession.pendingFocusNodeID != activeNode.id {
                            activeSession.setFocus(activeNode.id)
                        }
                        if !activeNode.boolAttribute(binding.attributeName) {
                            activeSession.dispatchCustomEvent(
                                activeNode.id,
                                name: "change",
                                detail: ["attribute": binding.attributeName, "value": true]
                            )
                        }
                    } else {
                        // Only clear session focus if this node still owns pending focus.
                        if activeSession.pendingFocusNodeID == activeNode.id {
                            activeSession.setFocus(nil)
                        }
                        if activeNode.boolAttribute(binding.attributeName) {
                            activeSession.dispatchCustomEvent(
                                activeNode.id,
                                name: "change",
                                detail: ["attribute": binding.attributeName, "value": false]
                            )
                        }
                    }
                }
                .onAppear {
                    let serverValue = activeNode.boolAttribute(binding.attributeName)
                    if isFocused != serverValue {
                        suppressedEchoValue = serverValue
                        isFocused = serverValue
                    }
                }
                .onChange(of: activeNode.attributes[binding.attributeName]) { _, _ in
                    let serverValue = activeNode.boolAttribute(binding.attributeName)
                    if isFocused != serverValue {
                        suppressedEchoValue = serverValue
                        isFocused = serverValue
                    }
                }
        } else {
            content
        }
    }
}

// MARK: - Enum-style Focus

@MainActor
private enum FocusedEqualsCodec {
    static let jsonEncoder = JSONEncoder()
}

private struct FocusedEqualsBody<Content: View>: View {
    @MainActor
    private static var jsonEncoder: JSONEncoder { FocusedEqualsCodec.jsonEncoder }

    let binding: NodeAttributeReference<String>
    let equals: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @FocusState private var focusedField: String?
    @State private var hasSuppressedEcho = false
    @State private var suppressedEchoTarget: String?

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    @MainActor
    private static func encodeDetailJSON(_ value: String) -> String {
        if let encoded = try? jsonEncoder.encode(value),
           let json = String(data: encoded, encoding: .utf8) {
            return #"{"value":\#(json)}"#
        }
        return #"{"value":null}"#
    }

    var body: some View {
        if !effectiveFrozen, let activeNode, let activeSession {
            content
                .focused($focusedField, equals: equals)
                .onChange(of: focusedField) { _, newValue in
                    guard !effectiveFrozen else { return }
                    if hasSuppressedEcho, suppressedEchoTarget == newValue {
                        hasSuppressedEcho = false
                        suppressedEchoTarget = nil
                        return
                    }
                    hasSuppressedEcho = false
                    suppressedEchoTarget = nil

                    if newValue == equals {
                        if activeSession.pendingFocusNodeID != activeNode.id {
                            activeSession.setFocus(activeNode.id)
                        }
                        if activeNode.attributeValue(for: binding.attributeName) != equals {
                            activeSession.dispatchCustomEvent(
                                activeNode.id,
                                name: "change",
                                detail: ["attribute": binding.attributeName, "value": equals]
                            )
                        }
                    } else {
                        // Only clear focus if this node still owns pending focus.
                        if activeSession.pendingFocusNodeID == activeNode.id {
                            activeSession.setFocus(nil)
                        }
                        if activeNode.attributeValue(for: binding.attributeName) == equals {
                            activeSession.dispatchCustomEvent(
                                activeNode.id,
                                name: "change",
                                detail: ["attribute": binding.attributeName, "value": NSNull()]
                            )
                        }
                    }
                }
                .onAppear {
                    let target: String? = activeNode.attributeValue(for: binding.attributeName) == equals ? equals : nil
                    if focusedField != target {
                        suppressedEchoTarget = target
                        hasSuppressedEcho = true
                        focusedField = target
                    }
                }
                .onChange(of: activeNode.attributes[binding.attributeName]) { _, newValue in
                    let target: String? = newValue == equals ? equals : nil
                    if focusedField != target {
                        suppressedEchoTarget = target
                        hasSuppressedEcho = true
                        focusedField = target
                    }
                }
        } else {
            content
        }
    }
}
