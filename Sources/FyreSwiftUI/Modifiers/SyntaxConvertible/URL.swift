import Foundation

/// A whole address, for a modifier of the app. One that is relative to the page is refused here, because only the `body` knows the page
/// (``FyreRenderContext/url(_:as:)``).
extension URL: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let text = FyreStyleAddress.text(in: syntax), let url = FyreNode.sanitizedURL(from: text, context: .link) else { return nil }
        self = url
    }
}
