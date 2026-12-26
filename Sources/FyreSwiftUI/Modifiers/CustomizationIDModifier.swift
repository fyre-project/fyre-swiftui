import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)
/// The name under which what the user has done to a table column is kept, and without which the user cannot move or hide
/// it: `<TableColumn style="customizationID('amount')">`.
enum CustomizationIDModifier: Sendable {
    case customizationID(String)
}

extension CustomizationIDModifier: RuntimeViewModifier, FyreElementModifier {
    static var baseName: String { "customizationID" }
    static var tagNames: [String] { ["TableColumn"] }

    init(syntax: ModifierCall) throws {
        let modifier = "CustomizationIDModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let id = syntax.unlabeledArgument(at: 0).flatMap({ String(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "id")
        }
        self = .customizationID(id)
    }

    func body(content: Content) -> some View {
        content.modifier(FyreMisplacedModifier(name: Self.baseName, tagNames: Self.tagNames))
    }
}
#endif
