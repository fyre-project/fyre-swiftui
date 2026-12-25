import SwiftUI

/// Modifier for setting the accent color (deprecated, prefer tint).
///
/// Usage:
/// ```html
/// <button modifiers="accentColor(.red)">
/// <button modifiers="accentColor(.blue)">
/// ```
///
/// Note: This modifier is deprecated. Prefer using `tint()` instead.
enum AccentColorModifier: @unchecked Sendable {
    case accentColor(Color?)
}

extension AccentColorModifier: RuntimeViewModifier {
    static var baseName: String { "accentColor" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "AccentColorModifier")
        let color: Color? = try syntax.parseOptionalUnlabeledArgument(at: 0, name: "accentColor", modifier: "AccentColorModifier")
        self = .accentColor(color)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .accentColor(let color):
            _content.accentColor(color)
        }
    }
}
