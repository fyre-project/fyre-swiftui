import SwiftUI

/// Says which text the Copy command takes from an element that has the focus, or several with `copyable(['Milk', 'Bread'])`. On an iPhone and iPad,
/// it needs version 27.
///
/// ```vml
/// <Text style="focusable().copyable('WELCOME26')">Your code is WELCOME26</Text>
/// ```
///
/// A page has no other types than text for it.
#if os(iOS) || os(macOS)
@available(iOS 27.0, *)
enum CopyableModifier: @unchecked Sendable {
    case copyable(payload: [String])
}

@available(iOS 27.0, *)
extension CopyableModifier: RuntimeViewModifier {
    static var baseName: String { "copyable" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "CopyableModifier")
        guard let arg0 = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "CopyableModifier", argument: "payload")
        }

        // Try to parse as array of strings: copyable(["a", "b"])
        if case .array(let elements) = arg0.expression {
            var strings: [String] = []
            strings.reserveCapacity(elements.count)
            for element in elements {
                guard let value = String(syntax: element) else {
                    throw ModifierParseError.invalidArgumentValue(
                        modifier: "CopyableModifier",
                        argument: "payload",
                        reason: "every array element must be a String literal"
                    )
                }
                strings.append(value)
            }
            guard !strings.isEmpty else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "CopyableModifier",
                    argument: "payload",
                    reason: "payload array cannot be empty"
                )
            }
            self = .copyable(payload: strings)
            return
        }

        // Try to parse as single string: copyable("text")
        if let singleString = String(syntax: arg0.expression) {
            self = .copyable(payload: [singleString])
            return
        }

        throw ModifierParseError.invalidArgumentValue(
            modifier: "CopyableModifier",
            argument: "payload",
            reason: "expected String or [String]"
        )
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .copyable(let payload):
            _content.copyable(payload)
        }
    }
}
#endif
