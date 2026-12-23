import XCTest

/// SwiftUI cannot show a stack inside of another one. So a page with tabs is next to the stack of the pages around it, and
/// the client brings what a stack would do for it.
final class StackUITests: ShowcaseUITestCase {
    func testAPageWithTabsHasABackButton() {
        let app = openTabs()
        app.navigationBars["Inbox"].buttons["Back"].tap()
        expectLogin(in: app)
    }

    func testAPageWithTabsGoesAwayWithASwipeFromTheEdge() {
        let app = openTabs()
        swipeBack(in: app, to: 0.2)
        // That was not far enough.
        expectToExist(app.navigationBars["Inbox"])
        swipeBack(in: app, to: 0.95)
        expectLogin(in: app)
    }

    func testAPageInATabLeavesTheTabsWhereTheyAre() {
        let app = openTabs()
        app.buttons["Open Mail"].tap()
        expectToExist(app.staticTexts["Dear reader"])
        XCTAssertTrue(app.tabBars.buttons["Settings"].isHittable)
        // The stack of the tab comes first.
        swipeBack(in: app, to: 0.95)
        expectToExist(app.navigationBars["Inbox"])
        expectToExist(app.buttons["Open Mail"])
        expectToBeGone(app.staticTexts["Dear reader"])
    }

    func testAPageThatCoversTheTabsIsAlone() {
        let app = openTabs()
        app.textFields.firstMatch.tap()
        expectToExist(app.keyboards.firstMatch)
        let link = app.buttons["Open Letter"]
        scroll(.down, to: link, in: app)
        link.tap()
        expectToExist(app.staticTexts["Dear writer"])
        expectToBeGone(app.keyboards.firstMatch)
        // VoiceOver finds nothing of the page below.
        expectToBeGone(app.tabBars.firstMatch)
        XCTAssertFalse(app.staticTexts["Row 60"].exists)

        app.navigationBars["Letter"].buttons.firstMatch.tap()
        expectToBeGone(app.staticTexts["Dear writer"])
        // The list is where it was.
        expectToExist(link)
        XCTAssertTrue(link.isHittable)
    }

    func testAnOfflineScreenHidesThePageFromVoiceOver() {
        let app = openLogin()
        app.buttons["Go Offline"].tap()
        expectToExist(app.staticTexts["No connection"])
        expectToBeGone(app.buttons["Log In"])
    }

    private func openLogin() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--stack-test"]
        app.launch()
        expectToExist(app.buttons["Log In"])
        return app
    }

    private func openTabs() -> XCUIApplication {
        let app = openLogin()
        app.buttons["Log In"].tap()
        expectToExist(app.navigationBars["Inbox"])
        expectToExist(app.tabBars.buttons["Settings"])
        expectToBeGone(app.buttons["Log In"])
        // The large title has the margin that it has in every stack.
        XCTAssertGreaterThanOrEqual(app.navigationBars["Inbox"].staticTexts["Inbox"].frame.minX, 16)
        return app
    }

    private func swipeBack(in app: XCUIApplication, to end: CGFloat) {
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.001, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    private func expectLogin(in app: XCUIApplication) {
        expectToExist(app.buttons["Log In"])
        expectToBeGone(app.tabBars.firstMatch)
        XCTAssertTrue(app.buttons["Log In"].isHittable)
    }
}
