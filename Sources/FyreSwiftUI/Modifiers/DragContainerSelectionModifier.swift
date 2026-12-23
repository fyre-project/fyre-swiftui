import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)

/// The selected items of a `dragContainer`. Dragging one of them drags them all.
///
/// A page writes `dragContainerSelection(["a", "b"])`, and `containerNamespace: cards` if the container has one.
@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
public enum DragContainerSelectionModifier: Sendable {
    case dragContainerSelection([String], containerNamespace: String?)
}

@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
extension DragContainerSelectionModifier: RuntimeViewModifier {
    public static var baseName: String { "dragContainerSelection" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["containerNamespace"], maxUnlabeled: 1, modifier: "DragContainerSelectionModifier"
        )
        guard let argument = syntax.unlabeledArgument(at: 0),
              case .array(let elements) = argument.expression,
              case let ids = elements.compactMap({ String(syntax: $0) }),
              ids.count == elements.count
        else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "DragContainerSelectionModifier",
                argument: "selection",
                reason: "expected a list of ids, such as [\"a\", \"b\"]"
            )
        }
        let namespace = try syntax.namespaceName("containerNamespace", modifier: "DragContainerSelectionModifier")
        self = .dragContainerSelection(ids, containerNamespace: namespace)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .dragContainerSelection(let ids, let namespace):
            DragContainerSelectionBody(ids: ids, namespaceName: namespace, content: content)
        }
    }
}

@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
private struct DragContainerSelectionBody<Content: View>: View {
    let ids: [String]
    let namespaceName: String?
    let content: Content

    @Environment(\.namespaces) private var namespaces

    var body: some View {
        content.dragContainerSelection(ids, containerNamespace: namespaceName.flatMap { namespaces[$0] })
    }
}
#endif
