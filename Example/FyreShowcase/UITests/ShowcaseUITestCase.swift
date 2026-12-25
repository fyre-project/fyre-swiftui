import XCTest

/// Starts the showcase app on one page and holds what the UI tests share.
@MainActor
class ShowcaseUITestCase: XCTestCase {
    /// GitHub's machines are slow.
    let timeout: TimeInterval = 30

    /// Another test may have left the iPhone on its side.
    override func setUp() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    func open(_ route: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--route", route]
        app.launch()
        return app
    }

    func expectToExist(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Missing: \(element)", file: file, line: line)
    }

    func expectToBeGone(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForNonExistence(timeout: timeout), "Still there: \(element)", file: file, line: line)
    }

    func expect<Value: Equatable>(
        _ element: XCUIElement,
        _ keyPath: KeyPath<XCUIElement, Value>,
        _ value: Value,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let matches = element.wait(for: keyPath, toEqual: value, timeout: timeout)
        let actual = element.exists ? "\(element[keyPath: keyPath])" : "no element"
        XCTAssertTrue(matches, "Expected \(value), got \(actual)", file: file, line: line)
    }

    /// The text on the right of a label, in the same row of a form.
    func value(nextTo label: String, in app: XCUIApplication) -> XCUIElement {
        app.cells.containing(.staticText, identifier: label).staticTexts.element(boundBy: 1)
    }

    /// A row that is a button. VoiceOver reads its title and then its subtitle.
    func row(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title + ",")).firstMatch
    }

    enum ScrollDirection {
        case down, up
    }

    /// Scrolls until the element can be tapped. It drags in the left margin, where no control is,
    /// and above the keyboard.
    func scroll(
        _ direction: ScrollDirection,
        to element: XCUIElement,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.55))
        let high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.25))
        let (start, end) = direction == .down ? (low, high) : (high, low)
        expectToExist(app.staticTexts.firstMatch, file: file, line: line)
        for _ in 0..<12 where !(element.exists && element.isHittable) {
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(element.exists && element.isHittable, "Cannot scroll to \(element)", file: file, line: line)
    }
}
