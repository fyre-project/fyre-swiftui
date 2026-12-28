import SwiftUI

/// Shows or hides the arrow of a `<Menu>`: `.hidden`, `.visible` or `.automatic`.
///
/// ```vml
/// <Menu title="Sort" style="menuIndicator(.hidden)">
///     <Button>By name</Button>
///     <Button>By date</Button>
/// </Menu>
/// ```
enum MenuIndicatorModifier: @unchecked Sendable {
    case menuIndicator(Visibility)
}

extension MenuIndicatorModifier: RuntimeViewModifier {
    static var baseName: String { "menuIndicator" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "MenuIndicatorModifier")
        guard let visibility = syntax.unlabeledArgument(at: 0).flatMap({ Visibility(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "MenuIndicatorModifier", argument: "visibility")
        }
        self = .menuIndicator(visibility)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .menuIndicator(let visibility):
            #if !os(watchOS)
            _content.menuIndicator(visibility)
            #else
            let _ = visibility
            _content
            #endif
        }
    }
}
