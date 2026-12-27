import SwiftUI

/// The name under which what the user has done to a table column, a tab or a section of tabs is kept, and without which
/// the user cannot move or hide it: `<Tab style="customizationID('mail')">`.
enum CustomizationIDModifier: Sendable {
    case customizationID(String)
}

extension CustomizationIDModifier: RuntimeViewModifier, FyreElementModifier {
    static var baseName: String { "customizationID" }
    static var tagNames: [String] {
        #if os(tvOS) || os(watchOS)
        ["Tab", "TabSection"]
        #else
        ["TableColumn", "Tab", "TabSection"]
        #endif
    }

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
