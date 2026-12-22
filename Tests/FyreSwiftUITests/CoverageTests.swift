import Foundation
import Testing
import FyreSwiftUI
import FyreTestSupport

/// Compares what the client registers on this platform with `SwiftUICoverage.txt`,
/// which `scripts/swiftui-coverage.py` writes from Apple's SDKs.
@MainActor
@Suite("SwiftUI coverage", .oneAtATime)
struct CoverageTests {
    #if os(iOS)
    static let platform = "ios"
    #elseif os(macOS)
    static let platform = "macos"
    #elseif os(tvOS)
    static let platform = "tvos"
    #elseif os(watchOS)
    static let platform = "watchos"
    #elseif os(visionOS)
    static let platform = "visionos"
    #endif

    @MainActor
    struct Entry {
        let name: String
        /// Each platform of the SDK that has the name, with its first version if the package supports older ones.
        var platforms: [String: String] = [:]
        var note = ""

        /// Whether the note explains why the name is not registered on a platform.
        func isLeftOut(on platform: String) -> Bool {
            guard !note.isEmpty, !note.contains("stand-in"), !note.hasPrefix("own name") else { return false }
            guard let colon = note.firstIndex(of: ":"), note[..<colon].split(separator: " ").allSatisfy({
                ["ios", "macos", "tvos", "watchos", "visionos"].contains($0)
            }) else { return true }
            return note[..<colon].split(separator: " ").contains(Substring(platform))
        }

        /// Whether the client draws a stand-in for what Apple does not have on a platform.
        func hasStandIn(on platform: String) -> Bool {
            guard let colon = note.firstIndex(of: ":"), note[colon...].contains("stand-in") else { return false }
            return note[..<colon].split(separator: " ").contains(Substring(platform))
        }

        func isInRunningSystem() -> Bool {
            guard let first = platforms[CoverageTests.platform] else { return false }
            let parts = first.split(separator: ".").compactMap { Int($0) }
            guard let major = parts.first else { return true }
            return ProcessInfo.processInfo.isOperatingSystemAtLeast(
                OperatingSystemVersion(majorVersion: major, minorVersion: parts.dropFirst().first ?? 0, patchVersion: 0)
            )
        }
    }

    static func list(_ section: String) throws -> [Entry] {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "SwiftUICoverage.txt")
        var current = ""
        var entries: [Entry] = []
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            if line.hasPrefix("#") { continue }
            if line.hasPrefix("[") {
                current = String(line.dropFirst().dropLast())
                continue
            }
            guard current == section else { continue }
            let columns = line.split(separator: "|", maxSplits: 1)
            let words = columns[0].split(separator: " ")
            var entry = Entry(name: String(words[0]))
            for word in words.dropFirst() {
                let parts = word.split(separator: ":")
                entry.platforms[String(parts[0])] = parts.count > 1 ? String(parts[1]) : ""
            }
            entry.note = columns.count > 1 ? columns[1].trimmingCharacters(in: .whitespaces) : ""
            entries.append(entry)
        }
        return entries
    }

    static func check(_ registered: Set<String>, against entries: [Entry]) {
        let expected = entries.filter { $0.platforms[platform] != nil || $0.hasStandIn(on: platform) }
        let extra = registered.subtracting(expected.map(\.name))
        #expect(extra.isEmpty, "Registered on \(platform), but Apple does not have it there: \(extra.sorted())")

        let missing = expected.filter { $0.isInRunningSystem() && !$0.isLeftOut(on: platform) }
            .map(\.name).filter { !registered.contains($0) }
        #expect(missing.isEmpty, "Not registered on \(platform), and the list does not say why: \(missing)")

        // An old name may be registered or not.
        let stale = expected.filter { $0.isLeftOut(on: platform) && !$0.note.hasSuffix("old name") }
            .map(\.name).filter { registered.contains($0) }
        #expect(stale.isEmpty, "Registered on \(platform), so the note is out of date: \(stale)")
    }

    @Test("The registered modifiers are the ones Apple has on this platform")
    func modifiers() throws {
        let entries = try Self.list("modifiers")
        #expect(entries.count > 500)
        Self.check(FyreElementRegistry.standard().registeredModifierNames, against: entries)
    }

    @Test("The registered elements are the ones Apple has on this platform")
    func elements() throws {
        Self.check(FyreElementRegistry.standard().registeredElementNames, against: try Self.list("elements"))
    }

    @Test("Each note gives a reason")
    func reasons() throws {
        let reason = /([a-z ]+: )?(takes code.*|old name|own name of the client|stand-in, .+|not done yet \((#[0-9]+|no issue)\))/
        let unclear = try (Self.list("modifiers") + Self.list("elements"))
            .filter { !$0.note.isEmpty && $0.note.wholeMatch(of: reason) == nil }
            .map { "\($0.name): \($0.note)" }
        #expect(unclear.isEmpty, "\(unclear)")
    }
}
