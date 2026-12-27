import CoreTransferable
import SwiftUI

/// What a page offers to a drag, the clipboard or a service: a text, a web address or a picture of the app. It is never
/// a file of the user.
enum FyreTransferPayload: Sendable {
    case text(String)
    case address(FyreStyleAddress)
    case image(SwiftUI.Image)

    /// `page` is the one around the element, for its address. Without an address that leads anywhere there, this is `nil`.
    @MainActor
    func itemProvider(in page: FyreRenderContext) -> NSItemProvider? {
        let provider = NSItemProvider()
        switch self {
        case .text(let text): provider.register(text)
        case .address(let address):
            guard let url = page.url(address.text, as: .link) else { return nil }
            provider.register(url)
        case .image(let image): provider.register(image)
        }
        return provider
    }
}

extension FyreTransferPayload: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        if let text = String(syntax: syntax) {
            self = .text(text)
        } else if let address = FyreStyleAddress(syntax: syntax) {
            self = .address(address)
        } else if let image = SwiftUI.Image(syntax: syntax) {
            self = .image(image)
        } else {
            return nil
        }
    }
}

extension ModifierCall {
    /// The one thing that a page offers, as the first argument.
    func payload(modifier: String) throws -> FyreTransferPayload {
        let payloads = try payloads(modifier: modifier)
        guard payloads.count == 1 else { throw Self.badPayload("payload", modifier: modifier) }
        return payloads[0]
    }

    /// Everything that a page offers: one thing, a list, or `nil`. It is the first argument, or the one with this label.
    func payloads(named label: String? = nil, modifier: String) throws -> [FyreTransferPayload] {
        guard let expression = (label.map(argument) ?? unlabeledArgument(at: 0))?.expression else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: label ?? "payload")
        }
        if expression.isNil { return [] }
        if let payload = FyreTransferPayload(syntax: expression) { return [payload] }
        guard let payloads = [FyreTransferPayload](syntax: expression) else {
            throw Self.badPayload(label ?? "payload", modifier: modifier)
        }
        return payloads
    }

    private static func badPayload(_ argument: String, modifier: String) -> ModifierParseError {
        .invalidArgumentValue(
            modifier: modifier,
            argument: argument,
            reason: "expected a text, URL(string: \"/…\") or Image(…)"
        )
    }
}
