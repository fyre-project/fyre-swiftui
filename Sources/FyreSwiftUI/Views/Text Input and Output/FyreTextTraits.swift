//
//  FyreTextTraits.swift
//  FyreSwiftUI
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Gives a field the keyboard of its `type`, and lets the system suggest what its `autocomplete` names, such as a saved
/// password (client-spec 4.5). A modifier of the page for the same thing wins.
struct FyreTextTraits: ViewModifier {
    let node: FyreNode

    @Environment(\.fyreStyledTraits) private var styled

    func body(content: Content) -> some View {
        let type = node.tagName == "TextField" ? node.attributeValue(for: "type")?.lowercased() : nil
        // As in Safari, the user writes an address without capital letters and without corrections.
        let isAddress = type == "email" || type == "url"
        let contentType = styled.contains(.contentType) ? nil : FyreAutofill.contentType(of: node)
        #if os(iOS) || os(tvOS) || os(visionOS)
        let keyboard = styled.contains(.keyboard) ? nil : Self.keyboard(for: type)
        #endif
        content
            .modifier(FyreSwitched(isOn: contentType != nil, change: TextContentTypeModifier.textContentType(contentType)))
            .modifier(FyreSwitched(
                isOn: isAddress && !styled.contains(.autocorrection),
                change: AutocorrectionDisabledModifier.autocorrectionDisabled(true)
            ))
        #if !os(macOS)
            .modifier(FyreSwitched(
                isOn: isAddress && !styled.contains(.capitalization),
                change: TextInputAutocapitalizationModifier.textInputAutocapitalization(.never)
            ))
        #endif
        #if os(iOS) || os(tvOS) || os(visionOS)
            .modifier(FyreSwitched(isOn: keyboard != nil, change: KeyboardTypeModifier.keyboardType(keyboard ?? .default)))
        #endif
    }

    #if os(iOS) || os(tvOS) || os(visionOS)
    private static func keyboard(for type: String?) -> UIKeyboardType? {
        switch type {
        case "email": .emailAddress
        case "number": .numbersAndPunctuation
        case "search": .webSearch
        case "tel": .phonePad
        case "url": .URL
        default: nil
        }
    }
    #endif
}

/// Applies `change` while `isOn`. Without it, the content has the environment from around, and it is the same view either
/// way, so a field keeps its focus and its cursor.
private struct FyreSwitched<Change: ViewModifier>: ViewModifier {
    let isOn: Bool
    let change: Change

    @State private var outer = OuterEnvironment()

    func body(content: Content) -> some View {
        content
            .transformEnvironment(\.self) { if !isOn { $0 = outer.values } }
            .modifier(change)
            .transformEnvironment(\.self) { outer.values = $0 }
    }
}

/// What modifiers have set for a field, such as those of a `style` of the page. `type` and `autocomplete` leave that as it is.
struct FyreStyledTraits: OptionSet, Sendable {
    let rawValue: Int
    static let contentType = FyreStyledTraits(rawValue: 1 << 0)
    static let keyboard = FyreStyledTraits(rawValue: 1 << 1)
    static let capitalization = FyreStyledTraits(rawValue: 1 << 2)
    static let autocorrection = FyreStyledTraits(rawValue: 1 << 3)
}

extension EnvironmentValues {
    @Entry var fyreStyledTraits: FyreStyledTraits = []
}

extension View {
    /// Says for what is inside that a modifier has set `trait`.
    func fyreStyled(_ trait: FyreStyledTraits) -> some View {
        transformEnvironment(\.fyreStyledTraits) { $0.insert(trait) }
    }
}

/// The values of `autocomplete` in the HTML standard, and the content types of Apple that mean the same.
enum FyreAutofill {
    /// The text content type for the `autocomplete` of a control, or else of its form.
    @MainActor
    static func contentType(of node: FyreNode) -> FyreTextContentType? {
        var name = node.attributeValue(for: "autocomplete").flatMap(fieldName(in:))
        if name == nil, formOwner(of: node)?.attributeValue(for: "autocomplete")?.lowercased() == "off" { name = "off" }
        // With `off`, the system offers nothing. Without a type, it would guess one, and offer passwords for example.
        if name == "off" { return FyreTextContentType(rawValue: "") }
        return name.flatMap { appleNames[$0] }.flatMap(FyreTextContentType.named)
    }

    /// The field name in a value such as `section-a shipping home email webauthn`, or `off` or `on`. It is `nil` if the
    /// standard does not allow the value, and then the one of the form counts.
    static func fieldName(in value: String) -> String? {
        var words = value.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard var name = words.popLast() else { return nil }
        if name == "off" || name == "on" { return words.isEmpty ? name : nil }
        // `webauthn` can follow another name.
        if name == "webauthn", let previous = words.popLast() { name = previous }
        guard appleNames[name] != nil || otherNames.contains(name) else { return nil }
        let isContact = name == "email" || name == "impp" || name == "tel" || name.hasPrefix("tel-")
        if isContact, let last = words.last, ["home", "work", "mobile", "fax", "pager"].contains(last) { words.removeLast() }
        if words.last == "shipping" || words.last == "billing" { words.removeLast() }
        if words.last?.hasPrefix("section-") == true { words.removeLast() }
        return words.isEmpty ? name : nil
    }

    /// The `<WebForm>` of a control: the one that its `form` attribute names, or else the one around it.
    @MainActor
    private static func formOwner(of node: FyreNode) -> FyreNode? {
        if let id = node.attributeValue(for: "form") {
            return node.root.descendant(withID: id).flatMap { $0.tagName == "WebForm" ? $0 : nil }
        }
        return sequence(first: node, next: \.parent).first { $0.tagName == "WebForm" }
    }

    /// The field names of the standard for which Apple has a content type, with the name of that one. For `webauthn`,
    /// WebKit takes the user name.
    private static let appleNames = [
        "name": "name", "honorific-prefix": "namePrefix", "given-name": "givenName", "additional-name": "middleName",
        "family-name": "familyName", "honorific-suffix": "nameSuffix", "nickname": "nickname",
        "username": "username", "webauthn": "username", "current-password": "password", "new-password": "newPassword",
        "one-time-code": "oneTimeCode", "organization-title": "jobTitle", "organization": "organizationName",
        "street-address": "fullStreetAddress", "address-line1": "streetAddressLine1", "address-line2": "streetAddressLine2",
        "address-level1": "addressState", "address-level2": "addressCity", "address-level3": "sublocality",
        "country-name": "countryName", "postal-code": "postalCode",
        "cc-name": "creditCardName", "cc-given-name": "creditCardGivenName", "cc-additional-name": "creditCardMiddleName",
        "cc-family-name": "creditCardFamilyName", "cc-number": "creditCardNumber", "cc-exp": "creditCardExpiration",
        "cc-exp-month": "creditCardExpirationMonth", "cc-exp-year": "creditCardExpirationYear",
        "cc-csc": "creditCardSecurityCode", "cc-type": "creditCardType",
        "bday": "birthdate", "bday-day": "birthdateDay", "bday-month": "birthdateMonth", "bday-year": "birthdateYear",
        "tel": "telephoneNumber", "email": "emailAddress", "url": "URL",
    ]

    /// The other field names of the standard.
    private static let otherNames: Set = [
        "address-line3", "address-level4", "country", "transaction-currency", "transaction-amount", "language", "sex",
        "photo", "impp", "tel-country-code", "tel-national", "tel-area-code", "tel-local", "tel-local-prefix",
        "tel-local-suffix", "tel-extension",
    ]
}
