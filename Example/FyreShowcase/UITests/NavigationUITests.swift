import XCTest

final class NavigationUITests: ShowcaseUITestCase {
    func testBackButtonReturnsFromADetailScreen() {
        let app = open(testArgument: "--navigation-test")
        openDetail(in: app)

        app.navigationBars["Detail #1"].buttons.firstMatch.tap()
        expectRoot(in: app, after: "Detail #1")
    }

    func testSwipeFromTheLeftEdgeReturnsFromADetailScreen() {
        let app = open(testArgument: "--navigation-test")
        openDetail(in: app)

        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.001, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)))
        expectRoot(in: app, after: "Detail #1")
    }

    func testShowcaseGoBackButtonReturnsFromADetailScreen() {
        let app = open(testArgument: "--navigation-test")
        openDetail(in: app)

        app.buttons["Go Back"].tap()
        expectRoot(in: app, after: "Detail #1")
        expectToBeGone(app.buttons["Go Back"])
    }

    func testInlineDestinationOpensAndReturns() {
        let app = open(testArgument: "--navigation-test")
        let inline = row("Inline Client Destination", in: app)
        expectToExist(inline)
        inline.tap()
        expectToExist(app.navigationBars["Inline Destination"])
        expectToExist(app.staticTexts["Client-Only Destination"])

        app.navigationBars["Inline Destination"].buttons.firstMatch.tap()
        expectRoot(in: app, after: "Inline Destination")
    }

    func testRenamingAPageInItsTitleBar() {
        let app = open(testArgument: "--navigation-test")
        let detail = row("Detail Screen #2", in: app)
        expectToExist(detail)
        detail.tap()

        rename("Detail #2", to: "Draft", in: app)
        expectToExist(app.navigationBars.buttons["Draft"])
        // The page does not take this name.
        rename("Draft", to: "Detail #1", in: app)
        expectToExist(app.navigationBars.buttons["Draft"])
        expectToBeGone(app.navigationBars.buttons["Detail #1"])
    }

    func testComingBackToALongList() {
        comeBackToALongList(accuracy: 1) { _ in }
    }

    /// The app builds the list again, and the engine only knows which row was the first one.
    func testComingBackToALongListAfterMemoryGotShort() {
        comeBackToALongList(accuracy: 60) { $0.buttons["Let Memory Get Short"].tap() }
    }

    private func comeBackToALongList(accuracy: CGFloat, onTheWay: (XCUIApplication) -> Void) {
        let app = open(testArgument: "--navigation-test")
        let link = row("Long List With a Note", in: app)
        scroll(.down, to: link, in: app)
        link.tap()
        let field = app.textFields.firstMatch
        expectToExist(field)
        field.tap()
        field.typeText("Call Ada\n")
        expect(field, \.text, "Call Ada")

        let order = app.buttons["Order 30"]
        scroll(.down, to: order, in: app)
        let position = order.frame.minY
        order.tap()
        expectToExist(app.staticTexts["Now Go Back"])
        onTheWay(app)

        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.001, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)))
        expectToBeGone(app.staticTexts["Now Go Back"])
        expect(order, \.isHittable, true)
        XCTAssertEqual(order.frame.minY, position, accuracy: accuracy)

        scroll(.up, to: field, in: app)
        expect(field, \.text, "Call Ada")
    }

    private func rename(_ title: String, to newTitle: String, in app: XCUIApplication) {
        let bar = app.navigationBars.firstMatch
        expectToExist(bar.buttons[title])
        bar.buttons[title].tap()
        expectToExist(app.buttons["Rename"])
        app.buttons["Rename"].tap()
        let field = bar.textFields.firstMatch
        expectToExist(field)
        field.typeText(newTitle + "\n")
        expectToBeGone(field)
    }

    private func openDetail(in app: XCUIApplication) {
        let detail = row("Detail Screen #1", in: app)
        expectToExist(detail)
        detail.tap()
        expectToExist(app.navigationBars["Detail #1"])
    }

    private func expectRoot(in app: XCUIApplication, after title: String) {
        expectToBeGone(app.navigationBars[title])
        expectToExist(app.navigationBars["Navigation & Sheets"])
        expectToExist(row("Detail Screen #1", in: app))
    }
}
