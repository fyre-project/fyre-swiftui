import Foundation
import Testing
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Compares what the client registers on this platform with `SwiftUICoverage.txt`,
/// which `scripts/swiftui-coverage.py` writes from Apple's SDKs, as it does `SwiftUIForms.txt`.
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
            guard !note.isEmpty, !note.hasPrefix("own name") else { return false }
            guard let colon = note.firstIndex(of: ":"), note[..<colon].split(separator: " ").allSatisfy({
                ["ios", "macos", "tvos", "watchos", "visionos"].contains($0)
            }) else { return true }
            return note[..<colon].split(separator: " ").contains(Substring(platform))
        }

        /// The modifier that a form is one of.
        var modifier: String { String(name.prefix { $0 != "(" }) }

        func isInRunningSystem() -> Bool {
            guard let first = platforms[CoverageTests.platform] else { return false }
            let parts = first.split(separator: ".").compactMap { Int($0) }
            guard let major = parts.first else { return true }
            return ProcessInfo.processInfo.isOperatingSystemAtLeast(
                OperatingSystemVersion(majorVersion: major, minorVersion: parts.dropFirst().first ?? 0, patchVersion: 0)
            )
        }
    }

    private final class InThisBundle {}

    static func list(_ section: String, of resource: String = "SwiftUICoverage") throws -> [Entry] {
        // A real device does not have the source code, so the Xcode project puts a copy into the bundle.
        let file = Bundle(for: InThisBundle.self).url(forResource: resource, withExtension: "txt")
            ?? URL(filePath: #filePath).deletingLastPathComponent().appending(path: "\(resource).txt")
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
        let expected = entries.filter { $0.platforms[platform] != nil }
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
        let entries = try Self.list("elements")
        #expect(entries.count > 150)
        Self.check(FyreElementRegistry.standard().registeredElementNames, against: entries)
    }

    /// Whether a modifier takes the form of an entry of `SwiftUIForms.txt`. Each value is `x`, so parsing can fail, but
    /// not over a label that the modifier does not know, or over one argument too many.
    static func takes(_ form: Entry, _ registry: FyreElementRegistry) -> Bool {
        let name = form.modifier
        let labels = form.name.dropFirst(name.count + 1).dropLast().split(separator: ":").map(String.init)
        // The views that SwiftUI takes come as templates, with their labels or without.
        let views = form.note.dropFirst("views ".count).split(separator: ",").map { $0.split(separator: " ").map(String.init) }
        let calls = [labels] + views.flatMap { [labels + $0, labels + $0.map { _ in "_" }] }
        return calls.contains { labels in
            let call = ModifierCall(name: name, arguments: labels.map {
                ModifierArgument(label: $0 == "_" ? nil : $0, expression: .identifier("x"))
            })
            let view = registry.resolveViewModifierWithDiagnostic(named: name, syntax: call)
            let text = registry.resolveTextModifierWithDiagnostic(named: name, syntax: call)
            let image = registry.resolveImageModifierWithDiagnostic(named: name, syntax: call)
            let shape = registry.resolveShapeModifierWithDiagnostic(named: name, syntax: call)
            return view.modifier != nil || text.modifier != nil || image.modifier != nil || shape.modifier != nil
                || [view.lastError, text.lastError, image.lastError, shape.lastError].contains { $0.map(knowsItsLabels) == true }
        }
    }

    nonisolated static func knowsItsLabels(_ error: any Error) -> Bool {
        guard let error = error as? ModifierParseError else { return true }
        switch error {
        case .unexpectedArgumentCount, .ambiguousVariant, .closureNotSupported: return false
        case .invalidArgumentValue(_, _, let reason): return !reason.contains("argument label")
        case .noMatchingVariant(_, let errors): return errors.contains(where: knowsItsLabels)
        default: return true
        }
    }

    @Test("Each form of a modifier is taken, or the list says why")
    func forms() throws {
        let registry = FyreElementRegistry.standard()
        let registered = registry.registeredModifierNames
        let all = try Self.list("forms", of: "SwiftUIForms")
        let listed = try Self.list("forms")
        #expect(all.count > 700)

        let unknown = Set(listed.map(\.name)).subtracting(all.map(\.name))
        #expect(unknown.isEmpty, "Listed, but SwiftUI has no such form: \(unknown.sorted())")

        let leftOut = Set(listed.filter { $0.isLeftOut(on: Self.platform) }.map(\.name))
        let here = all.filter { $0.isInRunningSystem() && registered.contains($0.modifier) }
        let missing = here.filter { !leftOut.contains($0.name) && !Self.takes($0, registry) }.map(\.name)
        #expect(missing.isEmpty, "Not taken on \(Self.platform), and the list does not say why: \(missing)")

        let stale = here.filter { leftOut.contains($0.name) && Self.takes($0, registry) }.map(\.name)
        #expect(stale.isEmpty, "Taken on \(Self.platform), so the note is out of date: \(stale)")
    }

    @Test("Each note gives a reason")
    func reasons() throws {
        let reason = /([a-z ]+: )?(takes code.*|SwiftUI makes it|old name|an attribute|own name of the client|not done yet \(#[0-9]+\))/
        let unclear = try (Self.list("modifiers") + Self.list("elements") + Self.list("forms"))
            .filter { !$0.note.isEmpty && $0.note.wholeMatch(of: reason) == nil }
            .map { "\($0.name): \($0.note)" }
        #expect(unclear.isEmpty, "\(unclear)")
    }
}
