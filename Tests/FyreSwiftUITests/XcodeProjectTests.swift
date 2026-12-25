#if os(macOS)
import Foundation
import Testing
import FyreTestSupport

/// The test target of the Xcode project names the files of this folder one by one. A test in a file that it does not
/// name never runs in a simulator or on a device, so `NotOnIOS.txt` says why each of the others is not there.
@Suite("The test files of the Xcode project", .oneAtATime)
struct XcodeProjectTests {
    private static let tests = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    /// The files and folders under `Tests` that the test target of the project compiles for iOS.
    private static func named() throws -> [String] {
        let project = try String(contentsOf: tests.appending(path: "../Example/FyreShowcase/project.yml"), encoding: .utf8)
        let target = try #require(project.components(separatedBy: "\n  FyreShowcaseTests:\n").dropFirst().first?
            .components(separatedBy: "\n  FyreShowcaseWatchTests:\n").first)
        return target.matches(of: /- path: \.\.\/\.\.\/Tests\/(\S+)((?:\n        .*)*)/).compactMap { entry in
            let filters = entry.2.firstMatch(of: /destinationFilters: \[(.*)\]/)?.1
            return filters?.contains("iOS") == false ? nil : String(entry.1)
        }
    }

    /// Whether `#if os(macOS)` is around all of a file.
    private static func isForMacOnly(_ source: String) -> Bool {
        let lines = source.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("//") }
        guard let first = lines.first, first.hasPrefix("#if os(macOS)"), !first.contains("||") else { return false }
        var depth = 0
        for (index, line) in lines.enumerated() {
            if line.hasPrefix("#if") { depth += 1 }
            if depth == 1, line.hasPrefix("#else") || line.hasPrefix("#elseif") { return false }
            if line.hasPrefix("#endif") { depth -= 1 }
            if depth == 0 { return index == lines.count - 1 }
        }
        return false
    }

    /// The files under `Tests` with tests that can run on iOS.
    private static func testFiles() throws -> [String] {
        let files = try FileManager.default.subpathsOfDirectory(atPath: tests.path(percentEncoded: false))
        return try files.filter { $0.hasSuffix(".swift") }.filter { file in
            let source = try String(contentsOf: tests.appending(path: file), encoding: .utf8)
            return source.contains(/@Test\b|XCTestCase/) && !isForMacOnly(source)
        }.sorted()
    }

    /// The files of `NotOnIOS.txt`. A line with `#` above each group of them says why.
    private static func listed() throws -> [String] {
        let list = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "NotOnIOS.txt")
        return try String(contentsOf: list, encoding: .utf8).components(separatedBy: "\n\n").flatMap { group in
            let lines = group.split(separator: "\n")
            let files = lines.filter { !$0.hasPrefix("#") }.map(String.init)
            #expect(files.isEmpty || lines.first?.hasPrefix("#") == true, "Say why these are not on iOS: \(files)")
            return files
        }
    }

    @Test("Each test file that can run on iOS is in the Xcode project, or the list says why not")
    func files() throws {
        let files = try Self.testFiles()
        let named = try Self.named()
        let listed = try Self.listed()
        func isNamed(_ file: String) -> Bool { named.contains { file == $0 || file.hasPrefix($0 + "/") } }
        #expect(
            files.filter { !isNamed($0) && !listed.contains($0) } == [],
            "Add each to Example/FyreShowcase/project.yml, or to NotOnIOS.txt with the reason"
        )
        #expect(listed.filter { !files.contains($0) || isNamed($0) } == [], "NotOnIOS.txt names files that need no reason")
    }
}
#endif
