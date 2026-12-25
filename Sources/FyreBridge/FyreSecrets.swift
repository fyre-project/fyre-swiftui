/// What only a page and its own fields may know: passwords, and whatever else the page does not show (client-spec 5.5).
package struct FyreSecrets: Sendable {
    /// What the manifest says about each element with a value.
    private let controls: [String: FyreElementDefinitionSpec]

    /// `elements` are those of the ``FyreDialectManifest``. Without them, no element has a value.
    package init(elements: [FyreElementDefinitionSpec] = []) {
        controls = Dictionary(
            elements.filter { !$0.valueAttributes.isEmpty }.map { ($0.tagName, $0) },
            uniquingKeysWith: { _, last in last }
        )
    }

    /// Whether an attribute is a secret: the value of a password field or of a hidden element, a `nonce`, or what a
    /// `<meta>` says.
    package func contains(_ name: String, of tagName: String, attributes: [String: String]) -> Bool {
        switch name {
        case "nonce": true
        case "content" where tagName == "meta": true
        default: secretValue(of: tagName, attributes: attributes)?.valueAttributes.contains(name) == true
        }
    }

    /// The attributes with `•••` in place of each secret, whatever its length.
    package func hide(in attributes: [String: String], of tagName: String) -> [String: String] {
        guard !attributes.isEmpty else { return attributes }
        var hidden = attributes
        let names = (secretValue(of: tagName, attributes: attributes)?.valueAttributes ?? [])
            + (tagName == "meta" ? ["nonce", "content"] : ["nonce"])
        for name in names where attributes[name] != nil { hidden[name] = "•••" }
        return hidden
    }

    /// The state of a control without its value, if that is a secret. A field shows as many dots as before.
    package func hide(
        in state: FyreControlState, of tagName: String, attributes: [String: String]
    ) -> FyreControlState {
        guard secretValue(of: tagName, attributes: attributes) != nil else { return state }
        guard case .text(let text, _, _) = state else { return .none }
        return .text(value: String(repeating: "•", count: text.count))
    }

    private func secretValue(of tagName: String, attributes: [String: String]) -> FyreElementDefinitionSpec? {
        guard let control = controls[tagName] else { return nil }
        return control.valueIsSecret || ["", "true", "1", "hidden"].contains(attributes["hidden"]) ? control : nil
    }
}
