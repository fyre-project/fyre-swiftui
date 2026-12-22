import SwiftUI

/// Modifier for matched transition source effects.
///
/// Identifies a view as the source of a navigation transition (like zoom).
/// Used with `navigationTransition(.zoom(sourceID:in:))` on the destination.
///
/// Usage:
/// ```html
/// <!-- First, create a namespace context -->
/// <namespacecontext id="zoomTransition">
///     <!-- Then use matchedTransitionSource on the source view -->
///     <image systemname="star.fill" modifiers="matchedTransitionSource(id: 'starIcon', in: zoomTransition)" />
/// </namespacecontext>
/// ```
///
/// Parameters:
/// - `id`: A unique identifier for the transition (string, int, or identifier)
/// - `in`: The namespace identifier. All pages of a tab share it, so the destination can be on the next page.
@available(iOS 18.0, macOS 15.0, tvOS 18.0, visionOS 2.0, watchOS 11.0, *)
public enum MatchedTransitionSourceModifier: @unchecked Sendable {
    case matchedTransitionSource(id: AnyHashable, in: String)
}

@available(iOS 18.0, macOS 15.0, tvOS 18.0, visionOS 2.0, watchOS 11.0, *)
extension MatchedTransitionSourceModifier: RuntimeViewModifier {
    public static var baseName: String { "matchedTransitionSource" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["id", "in"], maxUnlabeled: 0, modifier: "MatchedTransitionSourceModifier")
        guard let id = syntax.argument(named: "id").flatMap({ AnyHashable(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "MatchedTransitionSourceModifier", argument: "id")
        }

        // Parse namespace as identifier (e.g., zoomTransition) or string literal (e.g., "zoomTransition")
        let namespaceId: String
        if let identifierName = syntax.argument(named: "in")?.expression.identifierName {
            namespaceId = identifierName
        } else if let stringLiteral = syntax.argument(named: "in").flatMap({ String(syntax: $0.expression) }) {
            namespaceId = stringLiteral
        } else {
            throw ModifierParseError.missingRequiredArgument(modifier: "MatchedTransitionSourceModifier", argument: "in")
        }

        self = .matchedTransitionSource(id: id, in: namespaceId)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        MatchedTransitionSourceBody(modifier: self, content: _content)
    }
}

@available(iOS 18.0, macOS 15.0, tvOS 18.0, visionOS 2.0, watchOS 11.0, *)
private struct MatchedTransitionSourceBody<Content: View>: View {
    let modifier: MatchedTransitionSourceModifier
    let content: Content

    @Environment(\.navigationTransitionNamespace) private var tabNamespace

    var body: some View {
        switch modifier {
        case .matchedTransitionSource(let id, let namespace):
            if let tabNamespace {
                content.matchedTransitionSource(
                    id: NavigationTransitionID(namespace: namespace, id: id),
                    in: tabNamespace
                )
            } else {
                content
            }
        }
    }
}

#if os(iOS)
/// A toolbar item with its glass background is the source, not only what it shows.
@available(iOS 26.0, *)
extension MatchedTransitionSourceModifier: FyreElementModifier {
    static var tagNames: [String] { ["ToolbarItem", "ToolbarItemGroup"] }
}
#endif
