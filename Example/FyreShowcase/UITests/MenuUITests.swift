import XCTest

final class MenuUITests: ShowcaseUITestCase {
    func testMenuShowsItsButtonsAndSendsTheTap() {
        let app = open("/buttons")
        let menu = app.buttons["Choose Action"]
        scroll(.down, to: menu, in: app)
        menu.tap()
        for action in ["Share", "Duplicate", "Archive", "Delete"] {
            expectToExist(app.buttons[action])
        }

        app.buttons["Duplicate"].tap()
        expectToExist(app.staticTexts["Duplicate selected"])
    }
}
