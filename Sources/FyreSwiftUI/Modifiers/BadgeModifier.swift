import SwiftUI

/// Shows a number or a short text at the end of a row in a list. The number 0 and `nil` show nothing. A `<Tab>` has the attribute `badge` for that.
///
/// ```vml
/// <List>
///     <Label systemImage="tray" style="badge(5)">Inbox</Label>
///     <Label systemImage="flag" style="badge('New')">Marked</Label>
/// </List>
/// ```
enum BadgeModifier: @unchecked Sendable {
    case badgeCount(Int)
    case badgeString(String?)
}

extension BadgeModifier: RuntimeViewModifier {
    static var baseName: String { "badge" }

    init(syntax: ModifierCall) throws {
        #if os(iOS) || os(macOS) || os(visionOS)
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "BadgeModifier")
        guard let arg0 = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "BadgeModifier", argument: "label or count")
        }
        if arg0.expression.isNil {
            self = .badgeString(nil)
            return
        }
        // Try parsing as Int first
        if let count = Int(syntax: arg0.expression) {
            self = .badgeCount(count)
            return
        }
        // Fall back to String
        if let text = String(syntax: arg0.expression) {
            self = .badgeString(text)
            return
        }
        throw ModifierParseError.invalidArgumentValue(
            modifier: "BadgeModifier",
            argument: "badge",
            reason: "expected Int, String, or nil"
        )
        #else
        throw ModifierParseError.noMatchingVariant(modifier: "BadgeModifier", errors: [])
        #endif
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        #if os(iOS) || os(macOS) || os(visionOS)
        switch self {
        case .badgeCount(let count):
            _content.badge(count)
        case .badgeString(let text):
            _content.badge(text)
        }
        #else
        _content
        #endif
    }
}
