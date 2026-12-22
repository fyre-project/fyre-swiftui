import SwiftUI

/// Chooses how a view comes in when it is pushed or presented. It belongs on the outermost view.
///
/// ```xml
/// <ScrollView style='navigationTransition(.zoom(sourceID: "p1", in: photos))'>
/// ```
///
/// - `.zoom` grows out of the view with `matchedTransitionSource(id: "p1", in: photos)`, which can be on the page before.
/// - `.crossFade` needs version 27 of the system. SwiftUI only uses it for sheets and covers.
///
/// macOS has only `.automatic`.
public enum NavigationTransitionModifier: Sendable {
    case navigationTransition(AnyNavigationTransition)
}

extension NavigationTransitionModifier: RuntimeViewModifier {
    public static var baseName: String { "navigationTransition" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "NavigationTransitionModifier")
        let transition = syntax.unlabeledArgument(at: 0).flatMap { AnyNavigationTransition(syntax: $0.expression) }
        guard let transition, transition.unavailableReason == nil else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "NavigationTransitionModifier",
                argument: "style",
                reason: transition?.unavailableReason ?? "expected .automatic, .zoom(sourceID:in:) or .crossFade"
            )
        }
        self = .navigationTransition(transition)
    }

    public func body(content _content: Content) -> some View {
        switch self {
        case .navigationTransition(let transition):
            NavigationTransitionBody(transition: transition, content: _content)
        }
    }
}

private struct NavigationTransitionBody<Content: View>: View {
    let transition: AnyNavigationTransition
    let content: Content

    @Environment(\.navigationTransitionNamespace) private var tabNamespace

    var body: some View {
        switch transition {
        case .automatic:
            content.navigationTransition(.automatic)
        #if os(macOS)
        case .zoom, .crossFade:
            content
        #else
        case .zoom(let sourceID, let namespace):
            if let tabNamespace {
                let id = NavigationTransitionID(namespace: namespace, id: sourceID.value)
                content.navigationTransition(.zoom(sourceID: id, in: tabNamespace))
            } else {
                content
            }
        case .crossFade:
            if #available(iOS 27.0, tvOS 27.0, visionOS 27.0, watchOS 27.0, *) {
                content.navigationTransition(.crossFade)
            } else {
                content
            }
        #endif
        }
    }
}
