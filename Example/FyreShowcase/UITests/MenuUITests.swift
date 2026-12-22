import XCTest

final class MenuUITests: ShowcaseUITestCase {
    func testMenuShowsItsButtonsAndSendsTheTap() {
        let app = open("/buttons")
        let menu = app.buttons["Choose Action"]
        scroll(.down, to: menu, in: app)
        menu.tap()
        // The menu has a "Delete" too, but so does the page behind it.
        for action in ["Share", "Duplicate", "Archive"] {
            expectToExist(app.buttons[action])
        }

        app.buttons["Duplicate"].tap()
        expectToExist(app.staticTexts["Duplicate selected"])
    }
}
