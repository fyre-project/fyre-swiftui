#if os(iOS)
import XCTest

/// Pastes with the keys of a keyboard into an element that is no text field. In a simulator, only a UI test can do that.
///
/// The simulator has to be without full keyboard access, as it comes. With it, every key of a test connects a keyboard and
/// takes it away again, and each time the element loses the focus, in an app without a page as well.
final class PasteUITests: ShowcaseUITestCase {
    func testThePageHearsThatSomethingPastedDoesNotCome() throws {
        guard #available(iOS 27, *) else { throw XCTSkip("`pasteDestination` needs iOS 27.") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--paste-test"]
        app.launch()
        // One after the other in the same app, as somebody copies and pastes.
        XCTAssertEqual(paste("text text", in: app), "Came: tea, tea.")
        XCTAssertEqual(paste("text text lost", in: app), "Came: tea, tea. Something is missing.")
        XCTAssertEqual(paste("lost", in: app), "Came: nothing. Something is missing.")
        XCTAssertEqual(paste("text", in: app), "Came: tea.")
        let lostInTheMiddle = paste("text lost text", in: app)
        XCTAssertTrue(lostInTheMiddle.hasSuffix("Something is missing."), lostInTheMiddle)
        XCTExpectFailure("UIKit loses the things behind one that does not load (#374).") {
            XCTAssertEqual(lostInTheMiddle, "Came: tea, tea. Something is missing.")
        }
    }

    /// Copies the things with the button that has their names, pastes them into the text, and returns what the page says about it.
    private func paste(_ things: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> String {
        let button = app.buttons[things]
        expectToExist(button, file: file, line: line)
        button.tap()
        expectToExist(app.descendants(matching: .any)["Copied: \(things)."].firstMatch, file: file, line: line)
        let report = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Came:'")).firstMatch
        // The system can lose the first key after the start of an app. Each key gets time, because a paste that is still under way
        // must not arrive after the next copy.
        for _ in 0..<6 where !report.exists {
            app.typeKey("v", modifierFlags: .command)
            _ = report.waitForExistence(timeout: 10)
        }
        expectToExist(report, file: file, line: line)
        return report.label
    }
}
#endif
