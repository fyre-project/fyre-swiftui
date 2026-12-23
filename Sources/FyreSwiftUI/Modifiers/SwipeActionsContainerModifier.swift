import SwiftUI

#if !os(tvOS)

/// Lets the rows of a scroll view that is not a `<List>` have swipe actions: `<ScrollView style="swipeActionsContainer()">`.
@available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
public enum SwipeActionsContainerModifier: Sendable {
    case swipeActionsContainer
}

@available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension SwipeActionsContainerModifier: RuntimeViewModifier {
    public static var baseName: String { "swipeActionsContainer" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 0, modifier: "SwipeActionsContainerModifier")
        self = .swipeActionsContainer
    }

    public func body(content: Content) -> some View {
        content.swipeActionsContainer()
    }
}
#endif
