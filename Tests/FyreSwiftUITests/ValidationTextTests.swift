import Foundation
import Testing
import FyreBridge
import FyreTestSupport
@testable import FyreSwiftUI

/// What the client says about a wrong value of a form (client-spec 4.5).
@Suite("The texts about wrong values", .oneAtATime)
struct ValidationTextTests {
    @Test("Every language of the client has every text, with all names in braces")
    func everyLanguage() throws {
        let catalog = try Self.catalog()
        let languages = try #require(catalog["Expanded"]).keys.filter { $0 != "en" }.sorted()
        #expect(languages.count == 47)
        for text in FyreValidationMessage.texts.map(\.text) + ["Invalid data"] {
            for language in languages {
                let translation = catalog[text]?[language]
                #expect(translation.map(Self.names) == Self.names(text), "\(language): \(translation ?? "no translation of \(text)")")
            }
        }
    }

    /// An English text has no plural forms, so it has to fit every number.
    @Test("No text counts a word that would need a plural")
    func noPlurals() {
        for message in FyreValidationMessage.texts {
            #expect(message.text.firstMatch(of: /\{[a-z]+\} [a-z]+s\b/) == nil, "\(message.text)")
        }
    }

    @Test("The texts come in the language of the user")
    func language() {
        let german = FyreValidationMessage.texts(in: Locale(identifier: "de"))
        #expect(german.map(\.key) == FyreValidationMessage.texts.map(\.key))
        #expect(german.first { $0.key == "valueMissing" }?.text == "Bitte dieses Feld ausfüllen.")
        #expect(german.first { $0.key == "tooLong" }?.text == "Der Text ist zu lang. Höchstlänge: {maxlength}. Aktuelle Länge: {length}.")
        #expect(FyreValidationMessage.texts(in: Locale(identifier: "en_GB")).first?.text == "Enter a number.")
    }

    /// The names in braces, such as `{min}`.
    private static func names(_ text: String) -> [String] {
        text.matches(of: /\{[a-z]+\}/).map { String($0.output) }.sorted()
    }

    /// The translations of each text, by language.
    private static func catalog() throws -> [String: [String: String]] {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/FyreSwiftUI/Localizable.xcstrings")
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url.standardizedFileURL))
        return catalog.strings.mapValues { string in string.localizations?.mapValues(\.stringUnit.value) ?? [:] }
    }

    private struct Catalog: Decodable {
        struct Entry: Decodable {
            struct Localization: Decodable {
                struct Unit: Decodable { let value: String }
                let stringUnit: Unit
            }
            let localizations: [String: Localization]?
        }
        let strings: [String: Entry]
    }
}
