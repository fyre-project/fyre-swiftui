import XCTest

final class LayoutUITests: ShowcaseUITestCase {
    func testScrollPosition() {
        let app = open(testArgument: "--controls-test")
        let button = app.buttons["Go to Row 40"]
        let rows = app.scrollViews["layout-rows"]
        scroll(.down, to: rows.staticTexts["Row 3"], in: app)
        XCTAssertEqual(topRow(in: app), 1)

        rows.swipeUp()
        expectTopRow(of: rows, in: app) { $0 > 1 }

        button.tap()
        expectTopRow(of: rows, in: app) { $0 == 40 }

        rows.swipeDown()
        expectTopRow(of: rows, in: app) { $0 < 40 }

        button.tap()
        expectTopRow(of: rows, in: app) { $0 == 40 }
    }

    /// The row that the page has written down.
    private func topRow(in app: XCUIApplication) -> Int? {
        let text = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'is at the top'")).firstMatch
        return text.exists ? Int(text.label.split(separator: " ")[1]) : nil
    }

    /// Waits until the page names a row that matches, and that row is at the top of the list.
    private func expectTopRow(
        of rows: XCUIElement,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ matches: @escaping (Int) -> Bool
    ) {
        let isAtTop = NSPredicate { [self] _, _ in
            MainActor.assumeIsolated {
                guard let number = topRow(in: app), matches(number) else { return false }
                let row = rows.staticTexts["Row \(number)"]
                // On an iPhone, SwiftUI already names the next row when a quarter of one has gone. A row is 40 points high.
                return row.exists && abs(row.frame.minY - rows.frame.minY) < 40
            }
        }
        let result = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: isAtTop, object: nil)], timeout: timeout)
        let row = topRow(in: app).map { "Row \($0)" } ?? "no row"
        let distance = rows.staticTexts[row].exists ? "\(rows.staticTexts[row].frame.minY - rows.frame.minY)" : "no row"
        XCTAssertEqual(result, .completed, "The page says \(row), which is at \(distance)", file: file, line: line)
    }
}
