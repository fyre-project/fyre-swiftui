import XCTest

final class NavigationUITests: ShowcaseUITestCase {
    func testBackButtonReturnsFromADetailScreen() {
        let app = open("/navigation")
        openDetail(in: app)

        app.navigationBars["Detail #1"].buttons.firstMatch.tap()
        expectRoot(in: app, after: "Detail #1")
    }

    func testSwipeFromTheLeftEdgeReturnsFromADetailScreen() {
        let app = open("/navigation")
        openDetail(in: app)

        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.001, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)))
        expectRoot(in: app, after: "Detail #1")
    }

    func testShowcaseGoBackButtonReturnsFromADetailScreen() {
        let app = open("/navigation")
        openDetail(in: app)

        app.buttons["Go Back"].tap()
        expectRoot(in: app, after: "Detail #1")
        expectToBeGone(app.buttons["Go Back"])
    }

    func testInlineDestinationOpensAndReturns() {
        let app = open("/navigation")
        let inline = row("Inline Client Destination", in: app)
        expectToExist(inline)
        inline.tap()
        expectToExist(app.navigationBars["Inline Destination"])
        expectToExist(app.staticTexts["Client-Only Destination"])

        app.navigationBars["Inline Destination"].buttons.firstMatch.tap()
        expectRoot(in: app, after: "Inline Destination")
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
