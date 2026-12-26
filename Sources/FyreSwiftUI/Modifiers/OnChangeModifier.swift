import Foundation
import SwiftUI
import FyreBridge

/// Modifier for handling attribute value changes.
enum OnChangeModifier: @unchecked Sendable {
    case onChange(of: String, initial: Bool, perform: String)
}

extension OnChangeModifier: RuntimeViewModifier {
    static var baseName: String { "onChange" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["of", "initial", "perform"],
            maxUnlabeled: 0,
            modifier: "OnChangeModifier"
        )
        guard let ofArg = syntax.argument(named: "of") else {
            throw ModifierParseError.missingRequiredArgument(modifier: "OnChangeModifier", argument: "of")
        }
        guard let rawAttributeName = ofArg.expression.identifierName else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "OnChangeModifier",
                argument: "of",
                reason: "expected an attribute identifier"
            )
        }
        let attributeName = rawAttributeName.hasPrefix("$") ? String(rawAttributeName.dropFirst()) : rawAttributeName
        guard !attributeName.isEmpty else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "OnChangeModifier",
                argument: "of",
                reason: "attribute identifier must not be empty"
            )
        }

        let initial: Bool = try syntax.parseDefaultArgument(
            named: "initial",
            default: false,
            modifier: "OnChangeModifier"
        )

        let perform: String
        if let performArg = syntax.argument(named: "perform") {
            perform = try FyreEventName(performArg, modifier: "OnChangeModifier").rawValue
        } else {
            let name = "\(attributeName)Changed"
            // An attribute such as `keyword` would give a reserved name.
            perform = FyreEventName.isReserved(name)
                ? "on\(name.prefix(1).uppercased())\(name.dropFirst())"
                : name
        }

        self = .onChange(of: attributeName, initial: initial, perform: perform)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .onChange(let attributeName, let initial, let eventName):
            OnChangeModifierBody(attributeName: attributeName, initial: initial, eventName: eventName, content: _content)
        }
    }
}

private struct OnChangeModifierBody<Content: View>: View {
    let attributeName: String
    let initial: Bool
    let eventName: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
        let observedValue = activeNode?.attributeValue(for: attributeName)

        content.onChange(of: observedValue, initial: initial) { oldValue, newValue in
            guard let activeNode, let activeSession, !activeSession.drops(eventName, of: activeNode, if: frozen) else { return }
            activeSession.dispatchCustomEvent(
                activeNode.id,
                name: eventName,
                detail: [
                    "oldValue": oldValue ?? NSNull(),
                    "newValue": newValue ?? NSNull()
                ]
            )
        }
    }
}
