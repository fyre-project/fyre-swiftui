import SwiftUI

#if os(macOS)

/// Puts the views of a slot into the Touch Bar, while the element has the focus: `touchBar(:buttons)`.
public enum TouchBarModifier: @unchecked Sendable {
    case touchBar(ViewReference)
}

extension TouchBarModifier: RuntimeViewModifier {
    public static var baseName: String { "touchBar" }

    public init(syntax: ModifierCall) throws {
        let modifier = "TouchBarModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let slot = syntax.unlabeledArgument(at: 0).flatMap({ ViewReference(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "content")
        }
        self = .touchBar(slot)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .touchBar(let slot):
            content.modifier(FyreSlotModifier(slot: slot) { content, bar in
                AnyView(content.touchBar { bar })
            })
        }
    }
}
#endif
