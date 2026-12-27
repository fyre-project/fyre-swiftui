#if os(macOS)
import Foundation
import Testing
import FyreTestSupport

/// The client supports the current version of each system and the one before it. So the oldest one moves up once a year, and
/// `Package.swift` says which it is.
@Suite("Supported versions", .oneAtATime)
struct SupportedVersionsTests {
    private static let package = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func text(of file: String) throws -> String {
        try String(contentsOf: package.appending(path: file), encoding: .utf8)
    }

    /// The versions that a file names in this way.
    private static func versions(in file: String, _ pattern: Regex<(Substring, Substring)>) throws -> Set<String> {
        Set(try text(of: file).matches(of: pattern).map { String($0.1) })
    }

    @Test("Every system has the same oldest version, and the README, the starter and the Xcode project name it, too")
    func oldestVersion() throws {
        let oldest = try Self.versions(in: "Package.swift", /\.v(\d+)\)/)
        #expect(oldest.count == 1)
        #expect(try Self.versions(in: "Example/FyreStarter/Package.swift", /\.v(\d+)\)/) == oldest)
        #expect(try Self.versions(in: "Example/FyreShowcase/project.yml", /(?:OS|deploymentTarget): "(\d+)\.0"/) == oldest)
        #expect(try Self.versions(in: "README.md", /Today, these are \d+ and (\d+)\./) == oldest)
    }

    @Test("No code asks for a version that every supported system has", arguments: ["Sources", "Tests", "Example"])
    func questions(folder: String) throws {
        let oldest = try #require(Self.versions(in: "Package.swift", /\.v(\d+)\)/).first.flatMap { Double($0) })
        let files = try FileManager.default.subpathsOfDirectory(atPath: Self.package.appending(path: folder).path)
            .filter { $0.hasSuffix(".swift") && !$0.contains(".build/") }
        #expect(!files.isEmpty)
        var old: [String] = []
        for file in files {
            for question in try Self.text(of: "\(folder)/\(file)").matches(of: /available\(([^()]+)\)/) {
                let asked = question.1.matches(of: /(\w+OS) (\d+(?:\.\d+)?)/).map { (system: $0.1, version: Double($0.2) ?? 0) }
                let isNewOnPhone = asked.contains { $0.system == "iOS" && $0.version > oldest }
                // A Vision Pro takes over what is said about iOS, unless the question names it.
                if asked.contains(where: { $0.version <= oldest && !($0.system == "visionOS" && isNewOnPhone) }) {
                    old.append("\(file): \(question.0)")
                }
            }
        }
        #expect(old == [])
    }
}
#endif
