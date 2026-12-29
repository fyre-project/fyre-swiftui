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

    func open(_ route: String, theme: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--route", route] + (theme.map { ["--theme", $0] } ?? [])
        app.launch()
        return app
    }

    func open(testArgument: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [testArgument]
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
        guard !matches else { return }
        let actual: String
        if !element.exists {
            actual = "no element"
        } else if keyPath == \XCUIElement.isHittable {
            actual = "not hittable (frame: \(element.frame))"
        } else {
            actual = "\(element[keyPath: keyPath])"
        }
        XCTFail("Expected \(value), got \(actual)", file: file, line: line)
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

    /// Scrolls until the whole element stands inside the scrollable area, above the keyboard and bars,
    /// so a tap anywhere on it lands on it. It drags in the left margin, where no control is,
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
        for _ in 0..<15 {
            if isInView(element, in: app) { return }
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(isInView(element, in: app), "Cannot scroll to \(element)", file: file, line: line)
    }

    /// Whether the element can be tapped anywhere in its frame. `isHittable` alone can be true when only a few
    /// points of a control peek past the edge of a scroll view while its middle sits behind a bar (#505).
    private func isInView(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.exists, element.isHittable else { return false }
        let frame = element.frame
        guard !frame.isEmpty else { return false }
        let area = visibleScrollRange(in: app)
        if frame.height > area.upperBound - area.lowerBound {
            return frame.midY >= area.lowerBound && frame.midY <= area.upperBound
        }
        return frame.minY >= area.lowerBound - 1 && frame.maxY <= area.upperBound + 1
    }

    /// The vertical span inside the page's scroll view that no bar or keyboard covers.
    private func visibleScrollRange(in app: XCUIApplication) -> ClosedRange<CGFloat> {
        let container = [app.collectionViews.firstMatch, app.scrollViews.firstMatch]
            .filter(\.exists)
            .max { $0.frame.height < $1.frame.height }
        let bounds = container?.frame ?? app.frame
        var top = bounds.minY
        var bottom = bounds.maxY
        let navBar = app.navigationBars.firstMatch
        if navBar.exists {
            let navFrame = navBar.frame
            if !navFrame.isEmpty, navFrame.intersects(bounds), navFrame.height < bounds.height / 2 {
                top = max(top, navFrame.maxY)
            }
        }
        let tabBar = app.tabBars.firstMatch
        if tabBar.exists, tabBar.buttons.firstMatch.exists, tabBar.buttons.firstMatch.isHittable {
            let tabFrame = tabBar.frame
            if !tabFrame.isEmpty, tabFrame.intersects(bounds), tabFrame.minY > top {
                bottom = min(bottom, tabFrame.minY)
            }
        }
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            let keyboardFrame = keyboard.frame
            if !keyboardFrame.isEmpty, keyboardFrame.intersects(bounds), keyboardFrame.minY > top {
                bottom = min(bottom, keyboardFrame.minY)
            }
        }
        return top <= bottom ? top...bottom : bounds.minY...bounds.maxY
    }
}
