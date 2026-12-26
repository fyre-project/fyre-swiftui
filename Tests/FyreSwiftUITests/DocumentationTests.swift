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
    /// The compiler sees all of them, and the first three only see what is public.
    private nonisolated static let samples = [
        "Example/FyreStarter/Sources/QuickStart/QuickStartApp.swift",
        "Example/FyreStarter/Sources/FyreStarter/FyreStarterApp.swift",
        "Example/FyreShowcase/Tests/SampleTests.swift",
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
        registry.registerView("StarRating") { _ in SwiftUI.EmptyView() }
        for page in try Self.pages(in: document) {
            let host = LocalVMLMockHost()
            host.registerRoute("/", vml: page)
            host.registerStylesheet("/styles/app.vss", vss: ".title { bold(); }")
            let engine = FyreEngine(host: host, registry: registry)
            var events: [FyreDiagnosticEvent] = []
            FyreDiagnostics.onEvent = { events.append($0) }
            let session = try await engine.openTab(url: URL(string: "https://app.example/"))
            let window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 400))
            #expect(await waitUntil { session.store.root != nil && window.hasAppeared })
            _ = await waitUntilStill { events.count }
            #expect(events.map(\.message) == [], "\(page)")
            window.close()
            await engine.shutdown()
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

    /// It moves up once a year. Whoever changes it in one place finds the others here.
    @Test("Every system has the same oldest version, and the README, the starter and the Xcode project name it, too")
    func oldestVersion() throws {
        func versions(in file: String, _ pattern: Regex<(Substring, Substring)>) throws -> Set<String> {
            Set(try Self.lines(of: file).joined(separator: "\n").matches(of: pattern).map { String($0.1) })
        }
        let oldest = try versions(in: "Package.swift", /\.v(\d+)\)/)
        #expect(oldest.count == 1)
        #expect(try versions(in: "Example/FyreStarter/Package.swift", /\.v(\d+)\)/) == oldest)
        #expect(try versions(in: "Example/FyreShowcase/project.yml", /(?:OS|deploymentTarget): "(\d+)\.0"/) == oldest)
        #expect(try versions(in: "README.md", /Today, these are \d+ and (\d+)\./) == oldest)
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
        guard document.hasSuffix(".swift") else { return try examples(in: document, language: "xml").map { $0.joined(separator: "\n") } }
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
