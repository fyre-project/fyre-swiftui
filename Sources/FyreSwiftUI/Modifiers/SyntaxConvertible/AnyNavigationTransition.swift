import SwiftUI

/// The transitions that a page can name in `navigationTransition`.
public enum AnyNavigationTransition: SyntaxConvertible, Sendable {
    case automatic
    case zoom(sourceID: AnyHashableSendable, in: String)
    case crossFade

    public init?(syntax: ModifierExpr) {
        switch syntax {
        case .member(base: nil, name: "automatic"):
            self = .automatic
        case .member(base: nil, name: "crossFade"):
            self = .crossFade
        case .call(let call):
            guard case .member(base: nil, name: "zoom") = call.callee,
                  call.arguments.count == 2,
                  let sourceID: AnyHashableSendable = call.argument(named: "sourceID"),
                  let namespace = call.argument(named: "in")?.expression,
                  let namespaceID = namespace.identifierName ?? String(syntax: namespace)
            else { return nil }
            self = .zoom(sourceID: sourceID, in: namespaceID)
        default:
            return nil
        }
    }

    /// Why this system cannot show the transition, or `nil` if it can.
    var unavailableReason: String? {
        switch self {
        case .automatic:
            return nil
        case .zoom:
            #if os(macOS)
            return "macOS has no zoom transition"
            #else
            return nil
            #endif
        case .crossFade:
            #if os(macOS)
            return "macOS has no crossFade transition"
            #else
            if #available(iOS 27.0, tvOS 27.0, visionOS 27.0, watchOS 27.0, *) {
                return nil
            }
            return "crossFade needs iOS, tvOS, visionOS or watchOS 27"
            #endif
        }
    }
}

/// What the two views of a zoom have in common.
///
/// They can be on two pages, and each page has its own `<NamespaceContext>`. So all of them use the one namespace of
/// their tab, and the name of the `<NamespaceContext>` is part of the ID.
struct NavigationTransitionID: Hashable {
    let namespace: String
    let id: AnyHashable
}

extension EnvironmentValues {
    @Entry var navigationTransitionNamespace: Namespace.ID?
}
