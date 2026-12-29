import XCTest

final class SheetsAndDialogsUITests: ShowcaseUITestCase {
    func testDismissButtonClosesTheSheetAndItOpensAgain() {
        let app = open(testArgument: "--navigation-test")
        for _ in 1...2 {
            openSheet(in: app)
            app.buttons["Dismiss"].tap()
            expectToBeGone(app.staticTexts["Native Sheet Presentation"])
        }
    }

    func testSwipingDownClosesTheSheetAndItOpensAgain() {
        let app = open(testArgument: "--navigation-test")
        for _ in 1...2 {
            openSheet(in: app)
            let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99))
            app.navigationBars["Modal Sheet"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
                .press(forDuration: 0.05, thenDragTo: bottom)
            expectToBeGone(app.staticTexts["Native Sheet Presentation"])
        }
    }

    func testAlert() {
        let app = open(testArgument: "--navigation-test")
        let alert = openDialog("alert()", in: app)
        expectToExist(alert.staticTexts["Hello from LocalVMLMockHost alert()!"])

        alert.buttons["OK"].tap()
        expectResponse("alert() #1 -> accepted", in: app)
    }

    func testConfirm() {
        let app = open(testArgument: "--navigation-test")
        for (number, button, answer) in [(1, "OK", "accepted"), (2, "Cancel", "dismissed")] {
            let alert = openDialog("confirm()", in: app)
            expectToExist(alert.staticTexts["Confirm native dialog action from VML?"])
            alert.buttons[button].tap()
            expectResponse("confirm() #\(number) -> \(answer)", in: app)
        }
    }

    func testPrompt() {
        let app = open(testArgument: "--navigation-test")
        let alert = openDialog("prompt()", in: app)
        expectToExist(alert.staticTexts["Enter a custom tag for this showcase tab:"])
        let field = alert.textFields.firstMatch
        expect(field, \.text, "Fyre SwiftUI")

        expect(field, \.hasKeyboardFocus, true)
        field.typeText(" 42")
        alert.buttons["OK"].tap()
        expectResponse("prompt() #1 -> accepted: Fyre SwiftUI 42", in: app)

        openDialog("prompt()", in: app).buttons["Cancel"].tap()
        expectResponse("prompt() #2 -> dismissed", in: app)
    }

    private func openSheet(in app: XCUIApplication) {
        let present = row("Present Native Sheet", in: app)
        scroll(.down, to: present, in: app)
        present.tap()
        expectToExist(app.staticTexts["Native Sheet Presentation"])
    }

    private func openDialog(_ button: String, in app: XCUIApplication) -> XCUIElement {
        scroll(.down, to: app.buttons[button], in: app)
        app.buttons[button].tap()
        let alert = app.alerts.firstMatch
        expectToExist(alert)
        return alert
    }

    private func expectResponse(_ response: String, in app: XCUIApplication) {
        expectToBeGone(app.alerts.firstMatch)
        let shown = value(nextTo: "Last Response", in: app)
        scroll(.down, to: shown, in: app)
        expect(shown, \.label, response)
    }
}
