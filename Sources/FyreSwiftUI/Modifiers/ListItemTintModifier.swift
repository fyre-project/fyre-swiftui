import SwiftUI

/// Colors the symbols in the rows of a list, or on an Apple Watch what is behind a row.
///
/// ```vml
/// <List>
///     <Label systemImage="drop.fill" style="listItemTint(.blue)">Water the plants</Label>
///     <Label systemImage="leaf.fill" style="listItemTint(.preferred(.green))">Cut the basil</Label>
/// </List>
/// ```
///
/// `.fixed(.blue)` is always blue, and with `.preferred(.green)` the system can choose another color. `.monochrome` has no color, and `nil` changes
/// nothing.
enum ListItemTintModifier: @unchecked Sendable {
    case listItemTintColor(Color?)
    case listItemTintStyle(ListItemTint?)
}

extension ListItemTintModifier: RuntimeViewModifier {
    static var baseName: String { "listItemTint" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "ListItemTintModifier")
        guard let arg0 = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ListItemTintModifier", argument: "tint")
        }

        if arg0.expression.isNil {
            self = .listItemTintColor(nil)
            return
        }

        // Try ListItemTint first (.monochrome, .fixed(), .preferred())
        if let tint = ListItemTint(syntax: arg0.expression) {
            self = .listItemTintStyle(tint)
            return
        }

        // Try Color
        if let color = Color(syntax: arg0.expression) {
            self = .listItemTintColor(color)
            return
        }

        throw ModifierParseError.invalidArgumentValue(
            modifier: "ListItemTintModifier",
            argument: "tint",
            reason: "expected ListItemTint, Color, or nil"
        )
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .listItemTintColor(let color):
            _content.listItemTint(color)
        case .listItemTintStyle(let tint):
            _content.listItemTint(tint)
        }
    }
}
