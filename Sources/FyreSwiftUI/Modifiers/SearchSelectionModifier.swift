import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)

/// Says which part of the text of a search field is selected: `searchSelection(attr(picked))`, after `searchable`.
///
/// The attribute holds `[start, end]`, counted in UTF-16 from the start of the search text, as in a text field. When
/// the user selects something else, the element gets a `change` event with the new positions.
@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
public enum SearchSelectionModifier: Sendable {
    case searchSelection(NodeAttributeReference<[Int]>)
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
extension SearchSelectionModifier: RuntimeViewModifier {
    public static var baseName: String { "searchSelection" }
    public static var attributeReferences: [String] { ["0"] }

    public init(syntax: ModifierCall) throws {
        let modifier = "SearchSelectionModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let selection = syntax.unlabeledArgument(at: 0).flatMap({
            NodeAttributeReference<[Int]>(syntax: $0.expression)
        }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "selection")
        }
        self = .searchSelection(selection)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .searchSelection(let selection):
            SearchSelectionBody(attribute: selection, content: content)
        }
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct SearchSelectionBody<Content: View>: View {
    let attribute: NodeAttributeReference<[Int]>
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(\.fyreContext) private var fyreContext

    var body: some View {
        content.environment(
            \.searchSelection,
            (node ?? fyreContext.node).map { SearchSelectionSource(node: $0, attribute: attribute) }
        )
    }
}
#endif
