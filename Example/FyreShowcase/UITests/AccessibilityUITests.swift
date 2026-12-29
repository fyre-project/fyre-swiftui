import UIKit
import XCTest

final class AccessibilityUITests: ShowcaseUITestCase {
    func testCounterButtonsAreButtons() throws {
        let app = open(testArgument: "--controls-test")
        for label in ["-1", "+1", "-10", "+10", "Reset"] {
            expectToExist(app.buttons[label])
            XCTAssertTrue(try traits(of: app.buttons[label]).contains(.button), label)
        }
    }

    func testFormHeadingsAreHeadings() throws {
        let app = open(testArgument: "--forms-test")
        for title in ["Text Inputs", "Preferences & Controls", "Host State Mirror"] {
            let heading = app.staticTexts[title]
            scroll(.down, to: heading, in: app)
            XCTAssertTrue(try traits(of: heading).contains(.header), title)
        }
        // And a label is not one.
        let label = app.staticTexts["Display Name"]
        scroll(.down, to: label, in: app)
        XCTAssertFalse(try traits(of: label).contains(.header))
    }

    func testNavigationTitleIsAHeading() throws {
        let app = open(testArgument: "--navigation-test")
        let title = app.navigationBars.staticTexts["Navigation & Sheets"]
        expectToExist(title)
        XCTAssertTrue(try traits(of: title).contains(.header))
    }

    func testFormControlsHaveNamesAndValues() {
        let app = open(testArgument: "--forms-test")
        // SwiftUI reads the prompt of a text field in a form, not its label.
        expect(app.textFields.firstMatch, \.placeholderValue, "Enter display name")
        expect(app.secureTextFields.firstMatch, \.placeholderValue, "Enter passphrase")
        expect(app.switches["Live Sync Enabled"], \.text, "1")
        expect(app.sliders["Opacity"], \.text, 0.42.formatted(.percent))
        expect(app.steppers.firstMatch, \.label, "Batch Size: 3")
        expect(app.steppers.firstMatch, \.text, "3")
        expectToExist(app.buttons["Render Target, SwiftUI"])
        expect(app.segmentedControls.firstMatch.buttons["System"], \.isSelected, true)
        expect(app.segmentedControls.firstMatch.buttons["Light"], \.isSelected, false)
    }

    func testCounterPagePassesTheAudit() throws {
        let app = open("/counter")
        expectToExist(app.buttons["+1"])
        try audit(app, ignoring: [
            // The status bar of the showcase app is small grey text. It is not part of a page.
            (.contrast, ["/counter", "nodes", "commit"]),
            // The page draws these in SwiftUI's secondary color.
            (.contrast, [
                "Each tap sends a trusted activate event to LocalVMLMockHost and applies atomic RenderOp.setText "
                    + "diffs without re-parsing the view tree.",
                "Ready - 0 interactions",
                "No diffs applied yet - tap any button above.",
                "Only the changed text nodes update per tap; the surrounding SwiftUI view hierarchy stays untouched."
            ]),
            // The titles of SwiftUI's own tinted button styles.
            (.contrast, ["-1", "+1", "-10", "+10", "Reset"]),
            // The page gives the number a fixed size of 64 points.
            (.dynamicType, ["0"]),
            // The title in the showcase app's header is limited to one line.
            (.textClipped, ["Counter & Live Diffs"])
        ])
    }

    func testFormPagePassesTheAudit() throws {
        let app = open("/forms")
        expectToExist(app.textFields.firstMatch)
        try audit(app, ignoring: [
            // The status bar of the showcase app is small grey text. It is not part of a page.
            (.contrast, ["/forms", "nodes", "commit"]),
            // SwiftUI's own grey. XCTest often leaves out the names of these four, as in `withoutElement`.
            (.contrast, ["Text Inputs", "Notes", "Preferences & Controls", "Host State Mirror"]),
            // The title in the showcase app's header is limited to one line.
            (.textClipped, ["Form Controls"]),
            // A plain SwiftUI text field in a form gets the same finding.
            (.textClipped, ["Enter display name", "Enter passphrase"]),
            // The audit makes the text larger, which moves these off the screen. Then it does not find them any more.
            (.dynamicType, [
                "Live Sync Enabled", "0", "100", "Batch Size: 3", "Render Target", "Target Release", "Accent Color"
            ])
        ], withoutElement: [
            .contrast, .contrast, .contrast, .contrast,
            // A larger iPhone shows more of the page, and the audit finds more.
            .dynamicType, .dynamicType
        ])
    }

    /// Fails on every finding that is not listed. A finding is listed by its kind and by the label of
    /// its element, or the prompt of a text field.
    ///
    /// `withoutElement` has the kinds of those findings for which XCTest names no element, so that nothing else
    /// can tell them apart.
    private func audit(
        _ app: XCUIApplication,
        ignoring known: [(XCUIAccessibilityAuditType, [String])],
        withoutElement: [XCUIAccessibilityAuditType] = []
    ) throws {
        guard #available(iOS 27.0, *) else {
            throw XCTSkip("Older systems draw the same pages differently, so their audits find other things.")
        }
        var unnamed = withoutElement
        // XCTest's own message does not say which element it is about.
        var unknown: [String] = []
        try app.performAccessibilityAudit { issue in
            guard let element = issue.element else {
                if let index = unnamed.firstIndex(of: issue.auditType) {
                    unnamed.remove(at: index)
                } else {
                    unknown.append("\(issue.compactDescription): no element")
                }
                return true
            }
            let name = element.label.isEmpty ? element.placeholderValue ?? "" : element.label
            // The node count and the commit time in the status bar differ from run to run.
            let isStatusNumber = issue.auditType == .contrast
                && name.wholeMatch(of: /[0-9]{2,}|[0-9.]+ ms/) != nil
            if !isStatusNumber, !known.contains(where: { $0.0 == issue.auditType && $0.1.contains(name) }) {
                unknown.append("\(issue.compactDescription): \(element)")
            }
            return true
        }
        XCTAssertEqual(unknown, [])
    }

    /// XCTest has no public way to read traits such as "heading", so this asks the snapshot.
    private func traits(of element: XCUIElement) throws -> UIAccessibilityTraits {
        let snapshot = try XCTUnwrap(element.snapshot() as? NSObject)
        return UIAccessibilityTraits(rawValue: try XCTUnwrap(snapshot.value(forKey: "traits") as? UInt64))
    }
}
