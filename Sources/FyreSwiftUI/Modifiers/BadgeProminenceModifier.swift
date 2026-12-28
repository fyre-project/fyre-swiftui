import SwiftUI

/// Makes the badges inside stand out more or less: `.increased`, `.standard` or `.decreased`.
///
/// ```vml
/// <List style="badgeProminence(.increased)">
///     <Label systemImage="tray" style="badge(5)">Inbox</Label>
/// </List>
/// ```
enum BadgeProminenceModifier: @unchecked Sendable {
    #if os(iOS) || os(macOS) || os(visionOS)
    case badgeProminence(BadgeProminence)
    #endif
}

extension BadgeProminenceModifier: RuntimeViewModifier {
    static var baseName: String { "badgeProminence" }

    init(syntax: ModifierCall) throws {
        #if os(iOS) || os(macOS) || os(visionOS)
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "BadgeProminenceModifier")
        guard let prominence = syntax.unlabeledArgument(at: 0).flatMap({ BadgeProminence(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "BadgeProminenceModifier", argument: "prominence")
        }
        self = .badgeProminence(prominence)
        #else
        throw ModifierParseError.noMatchingVariant(modifier: "BadgeProminenceModifier", errors: [])
        #endif
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        #if os(iOS) || os(macOS) || os(visionOS)
        switch self {
        case .badgeProminence(let prominence):
            _content.badgeProminence(prominence)
        }
        #else
        _content
        #endif
    }
}
