import CoreTransferable
import SwiftUI

/// What a page offers to a drag, the clipboard or a service: a text, a web address or a picture of the app. It is never
/// a file of the user.
public enum FyreTransferPayload: Sendable {
    case text(String)
    case address(URL)
    case image(SwiftUI.Image)

    var itemProvider: NSItemProvider {
        let provider = NSItemProvider()
        switch self {
        case .text(let text): provider.register(text)
        case .address(let address): provider.register(address)
        case .image(let image): provider.register(image)
        }
        return provider
    }
}

extension FyreTransferPayload: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        if let text = String(syntax: syntax) {
            self = .text(text)
        } else if let address = URL(syntax: syntax) {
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
            reason: "expected a text, URL(string: \"https://…\") or Image(…)"
        )
    }
}
