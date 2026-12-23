/// What only a page and its own fields may know: passwords, and whatever else the page does not show (client-spec 5.5).
public enum FyreSecrets {
    /// Whether an attribute is a secret: the text of a password field or a hidden field, a `nonce`, or what a `<meta>`
    /// says.
    public static func contains(_ name: String, of tagName: String, attributes: [String: String]) -> Bool {
        switch name {
        case "nonce": true
        case "content": tagName == "meta"
        case "value", "text": hasSecretText(tagName, attributes: attributes)
        default: false
        }
    }

    /// The attributes with `•••` in place of each secret, whatever its length.
    public static func hide(in attributes: [String: String], of tagName: String) -> [String: String] {
        var hidden = attributes
        for name in ["nonce", "content", "value", "text"]
        where attributes[name] != nil && contains(name, of: tagName, attributes: attributes) {
            hidden[name] = "•••"
        }
        return hidden
    }

    /// The state of a control without its text, if that is a secret. A field shows as many dots as before.
    public static func hide(
        in state: FyreControlState, of tagName: String, attributes: [String: String]
    ) -> FyreControlState {
        guard case .text(let text, _, _) = state, hasSecretText(tagName, attributes: attributes) else { return state }
        return .text(value: String(repeating: "•", count: text.count))
    }

    private static func hasSecretText(_ tagName: String, attributes: [String: String]) -> Bool {
        tagName == "SecureField" || attributes["hidden"].map { $0 != "false" && $0 != "0" } == true
    }
}
