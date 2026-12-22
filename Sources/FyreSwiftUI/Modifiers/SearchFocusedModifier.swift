import Foundation
import SwiftUI
import FyreBridge

/// Modifier for synchronizing search focus state with a view using unidirectional `attr(name)`
/// reads and standard upward `FyreTabSession.setFocus` / `"change"` DOM events.
#if os(iOS) || os(macOS) || os(visionOS)
@available(iOS 18.0, macOS 15.0, visionOS 2.0, *)
public enum SearchFocusedModifier: @unchecked Sendable {
    case searchFocusedBool(NodeAttributeReference<Bool>)
    case searchFocusedEquals(NodeAttributeReference<String>, equals: String)
}

@available(iOS 18.0, macOS 15.0, visionOS 2.0, *)
extension SearchFocusedModifier: RuntimeViewModifier {
    public static var baseName: String { "searchFocused" }
    public static var attributeReferences: [String] { ["0"] }

    public init(syntax: ModifierCall) throws {
        if let equalsArg = syntax.argument(named: "equals") {
            try syntax.validateArguments(
                allowedLabels: ["equals"],
                maxUnlabeled: 1,
                modifier: "SearchFocusedModifier"
            )
            guard let bindingArg = syntax.unlabeledArgument(at: 0),
                  let binding = NodeAttributeReference<String>(syntax: bindingArg.expression) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "SearchFocusedModifier", argument: "binding")
            }
            guard let equalsValue = equalsArg.expression.memberName
                ?? String(syntax: equalsArg.expression)
                ?? equalsArg.expression.identifierName,
                  !equalsValue.isEmpty else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "SearchFocusedModifier",
                    argument: "equals",
                    reason: "expected a member, string literal, or identifier"
                )
            }
            self = .searchFocusedEquals(binding, equals: equalsValue)
            return
        }

        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "SearchFocusedModifier"
        )
        guard let bindingArg = syntax.unlabeledArgument(at: 0),
              let binding = NodeAttributeReference<Bool>(syntax: bindingArg.expression) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SearchFocusedModifier", argument: "binding")
        }
        self = .searchFocusedBool(binding)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .searchFocusedBool(let binding):
            SearchFocusedBoolBody(binding: binding, content: _content)
        case .searchFocusedEquals(let binding, let equals):
            SearchFocusedEqualsBody(binding: binding, equals: equals, content: _content)
        }
    }
}

// MARK: - Boolean Search Focus

@available(iOS 18.0, macOS 15.0, visionOS 2.0, *)
private struct SearchFocusedBoolBody<Content: View>: View {
    let binding: NodeAttributeReference<Bool>
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @FocusState private var isSearchFocused: Bool
    @State private var isSyncingFromAuthoritative = false

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        if let activeNode, let activeSession {
            let authoritativeValue = activeNode.boolAttribute(binding.attributeName)
            content
                .searchFocused($isSearchFocused)
                .onChange(of: isSearchFocused) { _, newValue in
                    if isSyncingFromAuthoritative {
                        isSyncingFromAuthoritative = false
                        return
                    }
                    guard !frozen else { return }

                    if newValue {
                        activeSession.setFocus(activeNode.id)
                    } else if activeSession.pendingFocusNodeID == activeNode.id {
                        activeSession.setFocus(nil)
                    }

                    // Suppress redundant echo when authoritative attribute already matches.
                    guard activeNode.boolAttribute(binding.attributeName) != newValue else { return }
                    activeSession.dispatchCustomEvent(
                        activeNode.id,
                        name: "change",
                        detail: ["attribute": binding.attributeName, "value": newValue]
                    )
                }
                .onAppear {
                    guard !frozen else { return }
                    if isSearchFocused != authoritativeValue {
                        isSyncingFromAuthoritative = true
                        isSearchFocused = authoritativeValue
                    }
                }
                .onChange(of: authoritativeValue) { _, newAuthoritative in
                    guard !frozen else { return }
                    if isSearchFocused != newAuthoritative {
                        isSyncingFromAuthoritative = true
                        isSearchFocused = newAuthoritative
                    }
                }
        } else {
            content
        }
    }
}

// MARK: - Enum-style Search Focus

@MainActor
private enum SearchFocusedEqualsCodec {
    static let jsonEncoder = JSONEncoder()
}

@available(iOS 18.0, macOS 15.0, visionOS 2.0, *)
private struct SearchFocusedEqualsBody<Content: View>: View {
    @MainActor
    private static var jsonEncoder: JSONEncoder { SearchFocusedEqualsCodec.jsonEncoder }

    let binding: NodeAttributeReference<String>
    let equals: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @FocusState private var focusedField: String?
    @State private var isSyncingFromAuthoritative = false

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        if let activeNode, let activeSession {
            let authoritativeValue = activeNode.attributeValue(for: binding.attributeName)
            content
                .searchFocused($focusedField, equals: equals)
                .onChange(of: focusedField) { _, newValue in
                    if isSyncingFromAuthoritative {
                        isSyncingFromAuthoritative = false
                        return
                    }
                    guard !frozen else { return }

                    if newValue == equals {
                        activeSession.setFocus(activeNode.id)
                    } else if activeSession.pendingFocusNodeID == activeNode.id {
                        activeSession.setFocus(nil)
                    }

                    // Suppress redundant echo when authoritative attribute already matches.
                    let currentAuthoritative = activeNode.attributeValue(for: binding.attributeName)
                    if newValue == equals, currentAuthoritative == equals {
                        return
                    }
                    if newValue == nil, currentAuthoritative != equals {
                        return
                    }

                    if let value = newValue {
                        activeSession.dispatchCustomEvent(
                            activeNode.id,
                            name: "change",
                            detail: ["attribute": binding.attributeName, "value": value]
                        )
                    } else {
                        activeSession.dispatchCustomEvent(
                            activeNode.id,
                            name: "change",
                            detail: ["attribute": binding.attributeName, "value": NSNull()]
                        )
                    }
                }
                .onAppear {
                    guard !frozen else { return }
                    let desired: String? = (authoritativeValue == equals) ? equals : nil
                    if focusedField != desired {
                        isSyncingFromAuthoritative = true
                        focusedField = desired
                    }
                }
                .onChange(of: authoritativeValue) { _, newAuthoritative in
                    guard !frozen else { return }
                    let desired: String? = (newAuthoritative == equals) ? equals : nil
                    if focusedField != desired {
                        isSyncingFromAuthoritative = true
                        focusedField = desired
                    }
                }
        } else {
            content
        }
    }
}
#endif
