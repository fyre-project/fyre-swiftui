import SwiftUI

/// The argument of a modifier that takes an address: `URL(string: "/report")`, or `attr(report)` with the address in an attribute of the element.
///
/// A text alone is no address. SwiftUI takes a `URL` there, and the engine only completes `URL(string: "…")` in a stylesheet of another server
/// (VSS 6.2). An attribute is always a part of the page, so the modifier reads it by itself, and names the argument in `attributeReferences`.
enum FyreAddressArgument: SyntaxConvertible, @unchecked Sendable {
    case written(FyreStyleAddress)
    case attribute(NodeAttributeReference<String?>)

    /// What an error says about anything else.
    static let expected = "expected an address, such as URL(string: \"/report\") or attr(report)"

    init?(syntax: ModifierExpr) {
        if let address = FyreStyleAddress(syntax: syntax) {
            self = .written(address)
        } else if let attribute = NodeAttributeReference<String?>(syntax: syntax) {
            self = .attribute(attribute)
        } else {
            return nil
        }
    }

    /// The whole address, for the `body` of the modifier. If a page may not use it, or if there is none, this is `nil`.
    @MainActor
    func url(in page: FyreRenderContext) -> URL? {
        switch self {
        case .written(let address):
            return page.url(address.text, as: .link)
        case .attribute(let attribute):
            guard let node = page.node else { return nil }
            guard node.attributeValue(for: attribute.attributeName) == nil else { return page.url(for: attribute.attributeName, of: node, as: .link) }
            return attribute.text(on: node).flatMap { page.url($0, as: .link) }
        }
    }
}
