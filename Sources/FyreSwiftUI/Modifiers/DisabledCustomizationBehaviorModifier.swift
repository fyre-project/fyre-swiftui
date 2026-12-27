import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)
/// What the user cannot do to a table column: `<TableColumn style="disabledCustomizationBehavior(.reorder)">`, or
/// `.resize`, `.visibility`, `.all` or a list of them.
enum DisabledCustomizationBehaviorModifier: Sendable {
    case disabledCustomizationBehavior(TableColumnCustomizationBehavior)
}

extension DisabledCustomizationBehaviorModifier: RuntimeViewModifier, FyreElementModifier {
    static var baseName: String { "disabledCustomizationBehavior" }
    static var tagNames: [String] { ["TableColumn"] }

    init(syntax: ModifierCall) throws {
        let modifier = "DisabledCustomizationBehaviorModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let behavior: TableColumnCustomizationBehavior = try syntax.parseOptionalUnlabeledArgument(
            at: 0, name: "behavior", modifier: modifier
        ) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "behavior")
        }
        self = .disabledCustomizationBehavior(behavior)
    }

    func body(content: Content) -> some View {
        content.modifier(FyreMisplacedModifier(name: Self.baseName, tagNames: Self.tagNames))
    }
}

extension TableColumnCustomizationBehavior: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        self.init(syntax: syntax, base: "TableColumnCustomizationBehavior") { name in
            switch name {
            case "all": .all
            case "reorder": .reorder
            case "resize": .resize
            case "visibility": .visibility
            default: nil
            }
        }
    }
}
#endif
