import Foundation
import Testing
import FyreTestSupport

/// The string catalog of the client, and the code that asks for its texts.
@Suite("The catalog of the client", .oneAtATime)
struct ClientCatalogTests {
    @Test("Every language has every text, with the same places for values")
    func everyLanguage() throws {
        let catalog = try Catalog.read()
        let languages = try #require(catalog["Expanded"]).keys.filter { $0 != "en" }.sorted()
        #expect(languages.count == 47)
        for (key, translations) in catalog {
            for language in languages {
                let values = translations[language] ?? []
                #expect(!values.isEmpty, "\(language): no translation of \(key)")
                for value in values {
                    #expect(Self.places(in: value) == Self.places(in: key), "\(language): \(value)")
                }
            }
        }
    }

    @Test("Every text that the code asks for is in the catalog")
    func everyText() throws {
        let catalog = try Catalog.read()
        let keys = Set(try Self.sources().flatMap { Self.keys(in: $0.code) })
        #expect(keys.contains("Send the form again?"))
        for key in keys.sorted() {
            #expect(catalog[key] != nil, "\(key) has no translations")
        }
    }

    @Test("Every text of the client is in the language of the app")
    func inTheLanguageOfTheApp() throws {
        // `SwiftUI.Text` takes the language of the page, and `String(localized:)` that of the process. These views are
        // outside of every page, so there the language of the environment is that of the app.
        let outsidePages: Set = [
            "FyreStartupLifecycleContentView", "FyreRootDocumentView", "FyreNavigationErrorOverlay",
            "FyreOfflineBannerView", "FyreStartupOfflineBannerView",
        ]
        for file in try Self.sources() {
            var type = ""
            for line in file.code.split(separator: "\n") {
                if let declaration = line.firstMatch(of: /^(?:[@\w]+ )*(?:struct|class|enum|actor|extension) (\w+)/) {
                    type = String(declaration.output.1)
                }
                guard line.contains(".ofClient(") || line.contains("String(localized:") else { continue }
                // `word` is a helper for `String(_:in:)`.
                let hasAppLocale = line.contains(/[^a-zA-Z]word\(| in: [\w.?]*appLocale/)
                #expect(hasAppLocale || outsidePages.contains(type), "\(file.name): \(line)")
            }
        }
    }

    /// The Swift files of the package.
    private static func sources() throws -> [(name: String, code: String)] {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources").standardizedFileURL
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var found: [(name: String, code: String)] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            found.append((file.lastPathComponent, try String(contentsOf: file, encoding: .utf8)))
        }
        return found
    }

    /// Where a value goes, such as `%@` or `{min}`. A translation with two values says which is which, as in `%1$@`.
    private static func places(in text: String) -> [String] {
        text.matches(of: /%(?:[0-9]+\$)?@|\{[a-z]+\}/).map { String($0.output).replacing(/[0-9]+\$/, with: "") }.sorted()
    }

    /// The keys that the code asks for with `.ofClient`, each as the catalog writes it.
    private static func keys(in code: String) -> [String] {
        // A text on one line, or one of two to choose from.
        let short = code.matches(of: /\.ofClient\((?:[^()"\n]*\? )?"((?:[^"\\\n]|\\.)*)"(?: : "((?:[^"\\\n]|\\.)*)")?\)/)
            .flatMap { [$0.output.1, $0.output.2].compactMap(\.self).map(String.init) }
        // A long text on several lines, joined with a backslash at the end of each line.
        let long = code.matches(of: /\.ofClient\("""\n[ \t]*((?:.*\n)*?)[ \t]*"""\)/)
            .map { String($0.output.1.dropLast()).replacing(/\\\n[ \t]*/, with: "") }
        return (short + long).map { literal in
            literal.replacing(/\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)/, with: "%@").replacing("\\n", with: "\n")
        }
    }
}

/// `Localizable.xcstrings`, as far as the tests read it.
private struct Catalog: Decodable {
    struct Entry: Decodable {
        let localizations: [String: Localization]?
    }

    /// One text, or one for each kind of device.
    struct Localization: Decodable {
        struct Unit: Decodable { let value: String }
        struct Variations: Decodable { let device: [String: Localization] }
        let stringUnit: Unit?
        let variations: Variations?

        var values: [String] { (stringUnit.map { [$0.value] } ?? []) + (variations?.device.values.flatMap(\.values) ?? []) }
    }

    let strings: [String: Entry]

    /// The translations of each text, by language.
    static func read() throws -> [String: [String: [String]]] {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/FyreSwiftUI/Localizable.xcstrings")
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url.standardizedFileURL))
        return catalog.strings.mapValues { $0.localizations?.mapValues(\.values) ?? [:] }
    }
}
