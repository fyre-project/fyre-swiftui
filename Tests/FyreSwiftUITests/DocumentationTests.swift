#if os(macOS)
import SwiftUI
import Testing
import FyreCraneMock
import FyreTestSupport
@testable import FyreSwiftUI

/// Whoever copies something out of the README or an article gets code that works.
@MainActor
@Suite("README and articles", .oneAtATime)
struct DocumentationTests {
    private nonisolated static let package = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private nonisolated static let catalog = "Sources/FyreSwiftUI/FyreSwiftUI.docc"
    private nonisolated static let documents = ["README.md", "Example/FyreStarter/README.md"]
        + ((try? FileManager.default.contentsOfDirectory(atPath: package.appending(path: catalog).path)) ?? [])
        .filter { $0.hasSuffix(".md") }.sorted().map { "\(catalog)/\($0)" }
    /// The compiler sees all of them. Only the one for an engine sees more than what is public.
    private nonisolated static let samples = [
        "Example/FyreStarter/Sources/QuickStart/QuickStartApp.swift",
        "Example/FyreStarter/Sources/FyreStarter/FyreStarterApp.swift",
        "Example/FyreShowcase/Tests/SampleTests.swift",
        "Tests/FyreLibraryTests/Roadmap.swift",
        "Tests/FyreLibraryTests/PriceRangeControl.swift",
        "Tests/FyreLibraryTests/LibraryTests.swift",
        "Tests/FyreOwnEngineTests/CounterEngine.swift",
    ]

    @Test("Each Swift example is word for word in a file that the compiler sees", arguments: documents)
    func swiftExamples(document: String) throws {
        let samples = try Self.samples.map { try Self.lines(of: $0) }
        for example in try Self.examples(in: document, language: "swift") {
            #expect(samples.contains { Self.isPart(example, of: $0) }, "\(example.joined(separator: "\n"))")
        }
    }

    @Test("The quick start is a whole app")
    func quickStart() throws {
        #expect(try Self.examples(in: "README.md", language: "swift").first == Self.lines(of: Self.samples[0]))
    }

    @Test("No page in an example has a mistake", arguments: documents + samples.prefix(2))
    func pages(document: String) async throws {
        let registry = FyreElementRegistry.standard()
        for name in ["SalesChart", "Roadmap"] { registry.registerView(name) { _ in SwiftUI.EmptyView() } }
        for name in ["StarRating", "PriceRange"] {
            registry.registerFormControl(name, .text, valueAlias: nil) { _ in SwiftUI.EmptyView() }
        }
        registry.registerViewModifier("roadmapSymbols") { arguments in
            _ = arguments.listIfPresent(at: 0).map { ($0.callIfPresent(at: 0, named: "flag.fill"), $0.callIfPresent(at: 1, named: "star")) }
            return EmptyModifier()
        }
        registry.registerViewModifier("roadmapSelection", attributeLabels: ["day"]) { arguments in
            let _: FyreAttribute = try arguments.value("day")
            return EmptyModifier()
        }
        for page in try Self.pages(in: document) {
            #expect(try await messages(of: page, registry: registry) == [], "\(page)")
        }
    }

    @Test("No page in a doc comment has a mistake", arguments: DocCommentTests.pages)
    func docComments(page: DocCommentTests.Page) async throws {
        let messages = try await messages(of: page.text, registry: .standard())
        // The server of this test cannot send parts of a file, so a video says that it needs them.
        #expect(try messages.filter { try !DocCommentTests.isForAnotherSystem($0) && !$0.contains("(byte ranges)") } == [], "\(page.text)")
    }

    @Test("The doc comments have pages")
    func docCommentCount() { #expect(DocCommentTests.pages.count > 90) }

    /// What the author of a page reads when it has loaded.
    private func messages(of page: String, registry: FyreElementRegistry) async throws -> [String] {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: page)
        host.registerStylesheet("/styles/app.vss", vss: ".title { bold(); }")
        host.registerDynamicRoute("*") { _ in .file(imageFile(width: 10)) }
        let engine = FyreEngine(host: host, registry: registry)
        var events: [FyreDiagnosticEvent] = []
        FyreDiagnostics.onEvent = { events.append($0) }
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 400))
        #expect(await waitUntil { session.store.root != nil && window.hasAppeared })
        _ = await waitUntilStill { events.count }
        window.close()
        await engine.shutdown()
        return events.map(\.message)
    }

    @Test("Each page in a document or a doc comment is marked as VML, so that the test above reads it")
    func pageLanguage() throws {
        let code = try FileManager.default.subpathsOfDirectory(atPath: Self.package.appending(path: "Sources").path)
            .filter { $0.hasSuffix(".swift") }.map { "Sources/\($0)" }
        for file in Self.documents + code.sorted() {
            var language: Substring?, isAtStart = false
            for line in try Self.lines(of: file) {
                // A line of a doc comment starts with "///".
                let text = line.drop { $0 == " " || $0 == "/" }
                if text.hasPrefix("```") {
                    language = language == nil ? text.dropFirst(3) : nil
                    isAtStart = language != nil
                } else if isAtStart, !text.isEmpty {
                    isAtStart = false
                    if text.hasPrefix("<") { #expect(language == "vml", "\(file): \(line)") }
                }
            }
        }
    }

    @Test("No link leads to a file that is not there", arguments: documents)
    func links(document: String) throws {
        let folder = Self.package.appending(path: document).deletingLastPathComponent()
        let text = try String(contentsOf: Self.package.appending(path: document), encoding: .utf8)
        for link in text.matches(of: /\]\((?!https?:|#)([^)#]+)[^)]*\)/).map({ String($0.1) }) {
            let file = link.hasPrefix("doc:") ? "\(link.dropFirst(4)).md" : link
            #expect(FileManager.default.fileExists(atPath: folder.appending(path: file).path), "\(link)")
        }
    }

    // MARK: - Reading

    private static func lines(of file: String) throws -> [String] {
        try String(contentsOf: package.appending(path: file), encoding: .utf8)
            .trimmingCharacters(in: .newlines).components(separatedBy: "\n")
    }

    /// The code between each "```swift" and the next "```".
    private static func examples(in document: String, language: String) throws -> [[String]] {
        var examples: [[String]] = [], current: [String]?
        for line in try lines(of: document) {
            if let example = current, line == "```" {
                examples.append(example)
                current = nil
            } else if current != nil {
                current?.append(line)
            } else if line == "```\(language)" {
                current = []
            }
        }
        return examples
    }

    /// The pages in the examples of a document, or in a Swift file. What Swift puts into a page is not in it.
    private static func pages(in document: String) throws -> [String] {
        guard document.hasSuffix(".swift") else { return try examples(in: document, language: "vml").map { $0.joined(separator: "\n") } }
        return try lines(of: document).filter { !$0.contains("\\(") }.joined(separator: "\n")
            .matches(of: /"""\n(.*?)\n *"""/.dotMatchesNewlines()).map { String($0.1) }
    }

    /// An example can stand further to the right in the file.
    private static func isPart(_ example: [String], of file: [String]) -> Bool {
        guard let first = example.first else { return false }
        return file.indices.contains { start in
            guard file[start].hasSuffix(first), start + example.count <= file.count else { return false }
            let margin = file[start].dropLast(first.count)
            return margin.allSatisfy { $0 == " " }
                && zip(example, file[start...]).allSatisfy { $0.isEmpty ? $1.isEmpty : $1 == margin + $0 }
        }
    }
}
#endif
