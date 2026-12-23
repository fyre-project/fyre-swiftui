import Foundation
import Testing
@testable import FyreSwiftUI
import FyreTestSupport

/// Developers see the same problem in the same way in every client. The table of client-spec 11.1 says how.
@Suite("Diagnostic codes", .oneAtATime)
struct DiagnosticCodeTests {
    /// A copy, for a computer without the specification.
    private static let table = """
    | **`FYRE-TAG-001`** | `warning` | `tag` |
    | **`FYRE-TAG-002`** | `warning` | `tag` |
    | **`FYRE-TAG-003`** | `warning` | `tag` |
    | **`FYRE-TAG-004`** | `error` | `tag` |
    | **`FYRE-MOD-001`** | `warning` | `modifier` |
    | **`FYRE-MOD-002`** | `warning` | `modifier` |
    | **`FYRE-MOD-003`** | `warning` | `modifier` |
    | **`FYRE-MOD-004`** | `warning` | `modifier` |
    | **`FYRE-ATTR-001`** | `warning` | `attribute` |
    | **`FYRE-VIEW-001`** | `error` | `view` |
    | **`FYRE-VIEW-002`** | `warning` | `view` |
    | **`FYRE-EVT-001`** | `warning` | `event` |
    | **`FYRE-EVT-002`** | `info` / `warning` | `event` |
    | **`FYRE-BRIDGE-001`** | `error` | `bridge` |
    | **`FYRE-ENV-001`** | `warning` | `environment` |
    | **`FYRE-NAV-001`** | `warning` | `navigation` |
    | **`FYRE-NAV-002`** | `warning` | `navigation` |
    | **`FYRE-NAV-003`** | `warning` / `error` | `navigation` |
    | **`FYRE-NAV-004`** | `warning` | `navigation` |
    | **`FYRE-CALL-001`** | `warning` | `capability` |
    | **`FYRE-REG-001`** | `error` | `general` |
    | **`FYRE-LIFECYCLE-001`** | `warning` | `network` / `general` |
    | **`FYRE-FONT-001`** | `warning` | `media` |
    | **`FYRE-FONT-002`** | `warning` | `media` |
    | **`FYRE-CONSOLE-001`** | `info`..`error` | `console` |
    | **`FYRE-DEVTOOLS-001`** | `warning` | `general` |
    """

    /// The specification, if its repository is in the same folder as this one, or in a folder around that.
    private static let specification: String? = {
        var folder = URL(filePath: #filePath)
        var text: String?
        while folder.path != "/" {
            folder.deleteLastPathComponent()
            // The outermost one counts. One next to a worktree can hold unfinished changes.
            text = (try? String(contentsOf: folder.appending(path: "client-spec/SPEC.md"), encoding: .utf8)) ?? text
        }
        return text
    }()

    /// The least and the most serious severity of each code, and its categories.
    private static func rows(in text: String) -> [String: [[String]]] {
        text.split(separator: "\n").reduce(into: [:]) { rows, line in
            let cells = line.split(separator: "|").map { $0.matches(of: /`([^`]+)`/).map { String($0.1) } }
            guard cells.count >= 3, let code = cells[0].first, code.hasPrefix("FYRE-") else { return }
            rows[code] = [[cells[1].first ?? "", cells[1].last ?? ""], cells[2]]
        }
    }

    @Test("Each code has the severity and the category of the specification", arguments: FyreDiagnosticCode.allCases)
    func table(code: FyreDiagnosticCode) throws {
        let (severities, category) = code.row
        let least = try #require(severities.first).rawValue
        let most = try #require(severities.last).rawValue
        #expect(severities == severities.sorted())
        #expect(Self.rows(in: Self.table)[code.rawValue] == [[least, most], [category.rawValue]])
    }

    @Test("The copy of the table is up to date", .enabled(if: specification != nil))
    func copy() throws {
        #expect(Self.rows(in: Self.table) == Self.rows(in: try #require(Self.specification)))
    }

    @Test("Only a code that leaves a choice takes another severity")
    @MainActor
    func severities() async {
        let events = await captureDiagnostics {
            FyreDiagnostics.emit(code: .nav004, severity: .error, message: "Always a warning")
            FyreDiagnostics.emit(code: .nav003, severity: .warning, message: "A refused deep link")
            FyreDiagnostics.emit(code: .nav003, message: "A page that did not load")
        }
        #expect(events.map(\.severity) == [.warning, .warning, .error])
    }
}
