import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)

/// Lets people drag several items at once. The items inside say their id with `draggable(containerItemID: "a")`,
/// and what drops them gets those ids.
///
/// A page writes `dragContainer()`, or `dragContainer(in: cards)` with the namespace that its items name.
@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
public enum DragContainerModifier: Sendable {
    case dragContainer(namespace: String?)
}

@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
extension DragContainerModifier: RuntimeViewModifier {
    public static var baseName: String { "dragContainer" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["in"], modifier: "DragContainerModifier")
        self = .dragContainer(namespace: try syntax.namespaceName("in", modifier: "DragContainerModifier"))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .dragContainer(let namespace):
            DragContainerBody(namespaceName: namespace, content: content)
        }
    }
}

@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
private struct DragContainerBody<Content: View>: View {
    let namespaceName: String?
    let content: Content

    @Environment(\.namespaces) private var namespaces

    var body: some View {
        let namespace = namespaceName.flatMap { namespaces[$0] }
        content.dragContainer(for: String.self, itemID: \.self, in: namespace) { (ids: [String]) in ids }
    }
}
#endif
