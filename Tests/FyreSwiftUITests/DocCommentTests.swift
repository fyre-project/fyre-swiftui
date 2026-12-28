import Foundation
import Testing
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// The pages in the doc comments of the client. Whoever looks up a modifier gets one that works.
///
/// `DocumentationTests` loads them on a Mac. A modifier that only another system has is checked here, without a window, so that an Apple Watch can do it, too.
@MainActor
@Suite("Doc comments", .oneAtATime)
struct DocCommentTests {
    /// What stands between "```vml" and "```" in a comment.
    struct Page: Sendable, CustomTestStringConvertible {
        let file: String
        let text: String

        var testDescription: String { file }
        var styles: [String] { text.matches(of: /style=(?:"([^"]*)"|'([^']*)')/).map { String($0.1 ?? $0.2 ?? "") } }
    }

    /// A real device does not have the source code, so there are none.
    nonisolated static let pages: [Page] = {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")
        let files = (try? FileManager.default.subpathsOfDirectory(atPath: sources.path(percentEncoded: false))) ?? []
        return files.filter { $0.hasSuffix(".swift") }.sorted().flatMap { file in
            blocks(in: (try? String(contentsOf: sources.appending(path: file), encoding: .utf8)) ?? "").map {
                Page(file: String(file.split(separator: "/").last ?? ""), text: $0)
            }
        }
    }()

    private nonisolated static func blocks(in code: String) -> [String] {
        // To take every file apart would be slow.
        guard code.contains("```vml") else { return [] }
        var pages: [String] = [], page: [Substring]?
        for line in code.split(separator: "\n", omittingEmptySubsequences: false) {
            let comment = line.drop { $0 == " " }
            guard comment.hasPrefix("///") else { continue }
            let text = comment.dropFirst(comment.hasPrefix("/// ") ? 4 : 3)
            if let lines = page, text == "```" {
                pages.append(lines.joined(separator: "\n"))
                page = nil
            } else if page != nil {
                page?.append(text)
            } else if text == "```vml" {
                page = []
            }
        }
        return pages
    }

    /// Modifiers that every system has, but not with the value in their comment.
    private static let systemsWithValue: [String: Set<String>] = [
        "containerBackground": ["ios", "watchos"],
        "contentToolbar": ["ios", "visionos"],
        "navigationTransition": ["ios", "tvos", "watchos", "visionos"],
        "tabViewStyle": ["ios", "macos", "tvos", "visionos"],
    ]

    /// Whether a message is about a modifier or a value that this system does not have, so that another one has to check it.
    static func isForAnotherSystem(_ message: String) throws -> Bool {
        guard let match = message.firstMatch(of: /^(Unsupported or unknown|Invalid arguments for) modifier '\.?(\w+)\(/) else { return false }
        let name = String(match.2)
        if match.1 == "Invalid arguments for" { return systemsWithValue[name]?.contains(CoverageTests.platform) == false }
        return try CoverageTests.list("modifiers").contains { $0.name == name && !$0.isInRunningSystem() }
    }

    @Test("Each style in a doc comment fits what this system has", .enabled(if: !pages.isEmpty), arguments: pages)
    func styles(page: Page) throws {
        for style in page.styles {
            let messages = ModifierParser.parseStatic(style).issues.map(\.message)
            #expect(try messages.filter { try !Self.isForAnotherSystem($0) } == [], "\(style)")
        }
    }

    @Test("Each value that only some systems have is in a doc comment, and only they take it", .enabled(if: !pages.isEmpty))
    func values() {
        for (name, systems) in Self.systemsWithValue {
            let styles = Self.pages.flatMap(\.styles).filter { $0.contains("\(name)(") }
            #expect(!styles.isEmpty, "\(name)")
            let isTaken = !styles.flatMap { ModifierParser.parseStatic($0).issues }.contains { $0.message.contains("modifier '\(name)(") }
            #expect(isTaken == systems.contains(CoverageTests.platform), "\(name)")
        }
    }
}
