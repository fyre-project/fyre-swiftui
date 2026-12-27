import Foundation

/// An address as a style has it: `URL(string: "/report")`, or only the text.
///
/// A parsed modifier also serves other elements and pages. So this only refuses what no page may use, and the `body` of the modifier gets the whole
/// address from ``FyreRenderContext/url(_:as:)``.
struct FyreStyleAddress: SyntaxConvertible, Equatable, Sendable {
    let text: String

    /// It stands in for the page that nobody knows yet.
    private static let anyPage = URL(string: "https://page.example/")

    init?(syntax: ModifierExpr) {
        guard let text = Self.text(in: syntax),
              FyreNode.sanitizedURL(from: text, relativeTo: Self.anyPage, context: .link) != nil else { return nil }
        self.text = text
    }

    /// The text in `URL(string: "…")`, `URL("…")` or `"…"`. A file, as in `URL(fileURLWithPath: "…")`, is nothing for a page.
    static func text(in syntax: ModifierExpr) -> String? {
        switch syntax {
        case .string(let text, _):
            return text
        case .call(let call) where call.isInitializerCall(for: ["URL", "Foundation.URL"]) && call.arguments.count == 1:
            guard case .string(let text, _)? = (call.argument(named: "string") ?? call.unlabeledArgument(at: 0))?.expression else { return nil }
            return text
        default:
            return nil
        }
    }
}
