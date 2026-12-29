import UIKit
import XCTest

final class MenuUITests: ShowcaseUITestCase {
    func testMenuShowsItsButtonsAndSendsTheTap() {
        let app = open(testArgument: "--controls-test")
        let menu = app.buttons["Choose Action"]
        scroll(.down, to: menu, in: app)
        menu.tap()
        // The menu has a "Delete" too, but so does the page behind it. "Duplicate" has the style `accessibilityFocused`,
        // with which SwiftUI would leave it out (#131).
        for action in ["Share", "Duplicate", "Archive"] {
            expectToExist(app.buttons[action])
        }

        app.buttons["Duplicate"].tap()
        expectToExist(app.staticTexts["Duplicate selected"])
    }

    func testPasteButtonGivesThePageTheText() {
        UIPasteboard.general.string = "Ada"
        let app = open(testArgument: "--controls-test")
        let button = app.buttons["Paste"]
        scroll(.down, to: button, in: app)
        button.tap()
        expectToExist(app.staticTexts["Pasted: Ada"])
    }
}
