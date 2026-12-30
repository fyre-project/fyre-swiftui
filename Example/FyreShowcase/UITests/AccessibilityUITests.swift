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

    func testScreeningPagePassesTheAudit() throws {
        let app = open("/screening", theme: "system")
        expectToExist(app.buttons["Watch Daily"])
        try audit(app, ignoring: [
            // The page draws these in SwiftUI's secondary color.
            (.contrast, [
                "Editorial",
                "Cinema",
                "Source",
                "Hanna Lindholm · 2026 · 114 min",
                "19:30 · Screening Room A",
                "A maritime radio archivist on the Faroe coast uncovers a recurring weather-band broadcast "
                    + "that predicts coastal blackouts down to the minute.",
                "4 reels · 2 saved"
            ]),
            // The titles of SwiftUI's own tinted button styles.
            (.contrast, ["System", "Watch Daily", "In Watchlist", "Book Screening"]),
            // The audit makes the text larger, which moves these off the screen or collapses the
            // horizontal theme bar into its ViewThatFits menu. Then it does not find them any more.
            (.dynamicType, [
                "System", "Editorial", "Cinema",
                "Watch Daily", "In Watchlist", "Book Screening", "Current Slate", "4 reels · 2 saved"
            ])
        ], withoutElement: [
            // A larger iPhone shows more of the page, and the audit finds more.
            .dynamicType, .dynamicType
        ])
    }

    func testComposerPagePassesTheAudit() throws {
        let app = open("/composer", theme: "system")
        expectToExist(app.textFields.firstMatch)
        try audit(app, ignoring: [
            // The page draws these in SwiftUI's secondary color.
            (.contrast, [
                "Editorial",
                "Cinema",
                "Source",
                "Salt & Static · Northlight Pictures Day 12"
            ]),
            // The title of SwiftUI's own tinted button style.
            (.contrast, ["System"]),
            // SwiftUI's own grey. XCTest often leaves out the names of these three, as in `withoutElement`.
            (.contrast, ["Scene Identification", "Camera & Lighting", "Schedule, Color & Stills"]),
            // A plain SwiftUI text field in a form gets the same finding.
            (.textClipped, ["Enter scene title", "4-digit screener PIN"]),
            // The audit makes the text larger, which moves these off the screen or collapses the
            // horizontal theme bar into its ViewThatFits menu. Then it does not find them any more.
            (.dynamicType, [
                "System", "Editorial", "Cinema",
                "Circle Print Take",
                "0",
                "6",
                "Takes Logged: 3",
                "Camera Rig",
                "Lighting Setup",
                "Natural",
                "Tungsten",
                "HMI Night",
                "Call Time"
            ])
        ], withoutElement: [
            .contrast, .contrast, .contrast,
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
            if !known.contains(where: { $0.0 == issue.auditType && $0.1.contains(name) }) {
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
