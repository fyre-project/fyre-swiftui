import SwiftUI

/// Modifier for making views provide cuttable string content.
/// The payload is a string array that can be cut via the system Cut command.
///
/// Usage:
/// ```html
/// <!-- Simple cuttable with single string -->
/// <text modifiers='cuttable("text to cut")'>Cut me</text>
///
/// <!-- Cuttable with array of strings -->
/// <text modifiers='cuttable(["item1", "item2"])'>Cut items</text>
///
/// <!-- The page hears the event `removed` when the user has cut them, and takes them away. -->
/// <text modifiers='cuttable("item1", action: removed)'>Cut me</text>
/// ```
///
/// Note: This simplified implementation uses String as the Transferable type.
/// The original SwiftUI modifier supports any Transferable type, but at runtime
/// we can only support String payloads.
#if os(iOS) || os(macOS)
@available(iOS 27.0, macOS 13.0, *)
enum CuttableModifier: @unchecked Sendable {
    case cuttable(payload: [String], action: String?)
}

@available(iOS 27.0, macOS 13.0, *)
extension CuttableModifier: RuntimeViewModifier {
    static var baseName: String { "cuttable" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["action"], maxUnlabeled: 1, modifier: "CuttableModifier")
        let action = try syntax.argument(named: "action").map {
            try FyreEventName($0, modifier: "CuttableModifier").rawValue
        }
        guard let arg0 = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "CuttableModifier", argument: "payload")
        }

        // Try to parse as array of strings: cuttable(["a", "b"])
        if case .array(let elements) = arg0.expression {
            var strings: [String] = []
            strings.reserveCapacity(elements.count)
            for element in elements {
                guard let value = String(syntax: element) else {
                    throw ModifierParseError.invalidArgumentValue(
                        modifier: "CuttableModifier",
                        argument: "payload",
                        reason: "every array element must be a String literal"
                    )
                }
                strings.append(value)
            }
            guard !strings.isEmpty else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "CuttableModifier",
                    argument: "payload",
                    reason: "payload array cannot be empty"
                )
            }
            self = .cuttable(payload: strings, action: action)
            return
        }

        // Try to parse as single string: cuttable("text")
        if let singleString = String(syntax: arg0.expression) {
            self = .cuttable(payload: [singleString], action: action)
            return
        }

        throw ModifierParseError.invalidArgumentValue(
            modifier: "CuttableModifier",
            argument: "payload",
            reason: "expected String or [String]"
        )
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .cuttable(let payload, let action):
            CuttableModifierBody(payload: payload, action: action, content: _content)
        }
    }
}

@available(iOS 27.0, macOS 13.0, *)
private struct CuttableModifierBody<Content: View>: View {
    let payload: [String]
    let action: String?
    let content: Content

    /// The command can come from the keyboard, so this is no press on the page.
    private let events = FyreEventSender(isFromUser: true, isPress: false)

    var body: some View {
        let send = events.send
        content.cuttable(for: String.self) {
            if let action { send(action, [:]) }
            return payload
        }
    }
}
#endif
