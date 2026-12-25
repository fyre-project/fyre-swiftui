import XCTest

/// Leaves pages as a user does: with the back button, with a swipe, and by closing a sheet. A page with a change asks first.
final class LeavingUITests: ShowcaseUITestCase {
    func testNobodyIsAskedWithoutAChange() {
        for leave in [tapBack, swipeFromTheEdge] {
            let app = openPage("Message")
            leave(app)
            expectToExist(app.buttons["Message on a Sheet"])
            expectToBeGone(app.textFields["Text"])
            XCTAssertEqual(app.alerts.count, 0)
        }
        let app = openPage("Message on a Sheet")
        pullDown(app)
        expectToBeGone(app.textFields["Text"])
        XCTAssertEqual(app.alerts.count, 0)
    }

    func testTheBackButton() {
        let app = openPage("Message")
        expectQuestion(in: app, after: tapBack)
        expectToExist(app.buttons["Message on a Sheet"])
    }

    func testASwipeFromTheEdge() {
        let app = openPage("Message")
        type(in: app)
        // Not far enough.
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.001, dy: 0.3))
        let near = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3))
        edge.press(forDuration: 0.05, thenDragTo: near, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2))
        expectQuestion(in: app, after: swipeFromTheEdge)
        expectToExist(app.buttons["Message on a Sheet"])
    }

    func testAPageThatBeginsToListenDuringASwipe() {
        let app = openPage("Message", arguments: ["--slow-script"])
        type(in: app)
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.001, dy: 0.3))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.3))
        edge.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 6)
        expectPageToComeBack(in: app)
        tapBack(app)
        answer("Leave", in: app)
        expectToExist(app.buttons["Message on a Sheet"])
    }

    func testASwipeOnThePage() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("This iOS only knows the swipe from the edge.") }
        let app = openPage("Message")
        expectQuestion(in: app) { app in
            let row = app.staticTexts["Row 3"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            row.press(forDuration: 0.05, thenDragTo: row.withOffset(CGVector(dx: 250, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
        }
        expectToExist(app.buttons["Message on a Sheet"])
    }

    func testTheMenuOfTheBackButton() {
        let app = openPage("Message")
        type(in: app)
        app.navigationBars["Message"].buttons.firstMatch.press(forDuration: 1.5)
        // The finger can already be on the only line of the menu.
        let line = app.collectionViews.buttons["Start"].firstMatch
        if line.waitForExistence(timeout: 3) { line.tap() }
        expectPageToComeBack(in: app)
    }

    /// The system does not let anybody hold these pages. So this one goes away, and comes back with the question.
    func testAPageThatZooms() {
        let app = openPage("Message That Zooms")
        type(in: app)
        swipeFromTheEdge(app)
        expectPageToComeBack(in: app)
        tapBack(app)
        answer("Leave", in: app)
        expectToExist(app.buttons["Message on a Sheet"])
    }

    func testASheet() {
        let app = openPage("Message on a Sheet")
        expectQuestion(in: app, after: pullDown)
        expectToExist(app.buttons["Message on a Sheet"])
    }

    func testAPageWithTabs() {
        let app = openPage("Message in a Tab")
        type(in: app)
        // The keyboard covers the tabs.
        app.textFields["Text"].typeText("\n")
        expectToBeGone(app.keyboards.firstMatch)
        // Another tab is not a way out.
        app.buttons["Other"].firstMatch.tap()
        expectToExist(app.staticTexts["Another tab"])
        app.buttons["Write"].firstMatch.tap()
        expect(app.textFields["Text"], \.text, "ab")

        for leave in [tapBack, swipeFromTheEdge] {
            leave(app)
            answer("Stay", in: app)
            expect(app.textFields["Text"], \.isHittable, true)
        }
        tapBack(app)
        answer("Leave", in: app)
        expectToExist(app.buttons["Message on a Sheet"])
    }

    func testAPageInAStackOfTheApp() {
        let app = openPage("Page in My Stack")
        expectQuestion(in: app, after: tapBack)
        expectToExist(app.navigationBars["My App"])
    }

    func testAPageOnASheetOfTheApp() {
        let app = openPage("Page on My Sheet")
        expectQuestion(in: app, after: pullDown)
        expect(app.buttons["Tab"], \.isHittable, true)
    }

    // MARK: - What the User Does

    private func openPage(_ name: String, arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--leaving-test"] + arguments
        app.launch()
        expectToExist(app.buttons["Tab"])
        if !name.contains("My") { app.buttons["Tab"].tap() }
        expectToExist(app.buttons[name])
        app.buttons[name].tap()
        expect(app.textFields["Text"], \.isHittable, true)
        return app
    }

    private func type(in app: XCUIApplication) {
        app.textFields["Text"].tap()
        if app.textFields["Text"].text != "ab" { app.textFields["Text"].typeText("ab") }
    }

    private func tapBack(_ app: XCUIApplication) { app.navigationBars["Message"].buttons.firstMatch.tap() }

    private func swipeFromTheEdge(_ app: XCUIApplication) {
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.001, dy: 0.3))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.3)))
    }

    private func pullDown(_ app: XCUIApplication) {
        app.navigationBars["Message"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)))
    }

    /// Types something and leaves the page. The first time, the user stays, and can go on typing.
    private func expectQuestion(in app: XCUIApplication, after leave: (XCUIApplication) -> Void) {
        let field = app.textFields["Text"]
        type(in: app)
        leave(app)
        answer("Stay", in: app)
        expect(field, \.hasKeyboardFocus, true)
        field.typeText("c")
        expect(field, \.text, "abc")
        leave(app)
        answer("Leave", in: app)
        expectToBeGone(field)
    }

    /// The user has already left the page. It has new views, but the user can go on as before.
    private func expectPageToComeBack(in app: XCUIApplication) {
        answer("Stay", in: app)
        expect(app.textFields["Text"], \.text, "ab")
        expect(app.textFields["Text"], \.hasKeyboardFocus, true)
    }

    private func answer(_ button: String, in app: XCUIApplication) {
        let question = app.alerts["Leave this page?"]
        expectToExist(question)
        question.buttons[button].tap()
        expectToBeGone(question)
    }
}
