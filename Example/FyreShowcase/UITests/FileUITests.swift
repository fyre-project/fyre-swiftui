#if targetEnvironment(simulator)
import XCTest

/// Gets files from a server, as a user does. These tests never run on a device, because the preview of the system would open
/// in front of its user there.
final class FileUITests: ShowcaseUITestCase {
    func testTheInvoiceOfTheShowcaseOpensAboveItsPage() {
        let app = open("/navigation")
        let link = row("Invoice (PDF)", in: app)
        scroll(.down, to: link, in: app)
        link.tap()
        closePreview(of: "Invoice 42", in: app)
        expect(link, \.isHittable, true)
    }

    func testASlowFileLeavesThePageUsableAndOpensInTheEnd() {
        let app = openFiles()
        app.buttons["Slow File"].tap()
        expectToExist(app.buttons["Cancel"])
        // The card is above the tab bar.
        let otherTab = app.buttons["Other"].firstMatch
        expect(otherTab, \.isHittable, true)
        otherTab.tap()
        expectToExist(app.staticTexts["Another tab"])
        app.buttons["Files"].firstMatch.tap()
        closePreview(of: "slow", in: app)
        expectToBeGone(app.buttons["Cancel"])
        expect(app.buttons["Slow File"], \.isHittable, true)
    }

    func testACancelledFileDoesNotOpen() {
        let app = openFiles()
        app.buttons["Slow File"].tap()
        expectToExist(app.buttons["Cancel"])
        app.buttons["Cancel"].tap()
        expectToBeGone(app.buttons["Cancel"])

        // This one opens, and nothing else is behind it.
        app.buttons["Broken File"].tap()
        expectToExist(app.buttons["Try Again"])
        app.buttons["Try Again"].tap()
        closePreview(of: "broken", in: app)
        expect(app.buttons["Slow File"], \.isHittable, true)
    }

    func testAFileWaitsForAUserWhoHasGoneOn() {
        let app = openFiles()
        app.buttons["Slow File"].tap()
        expectToExist(app.buttons["Cancel"])
        app.buttons["Next Page"].tap()
        expectToExist(app.navigationBars["Next"])

        let open = app.buttons["Open"]
        XCTAssertTrue(open.waitForExistence(timeout: 3 * timeout))
        XCTAssertFalse(preview(in: app).exists)
        open.tap()
        closePreview(of: "slow", in: app)
        expectToExist(app.navigationBars["Next"])
    }

    func testAFileFromASheetOpensAboveTheSheet() {
        let app = openFiles()
        app.buttons["Page With a Sheet"].tap()
        expectToExist(app.buttons["Quick File"])
        app.buttons["Quick File"].tap()
        closePreview(of: "quick", in: app)
        expect(app.buttons["Quick File"], \.isHittable, true)
    }

    private func openFiles() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--file-test"]
        app.launch()
        expectToExist(app.buttons["Slow File"])
        return app
    }

    /// The button that closes the preview. Before iOS 26, it is called "Done".
    private func preview(in app: XCUIApplication) -> XCUIElement {
        let isClose = NSPredicate(format: "identifier == 'QLOverlayDoneButtonAccessibilityIdentifier' OR label == 'Done'")
        return app.buttons.matching(isClose).firstMatch
    }

    /// The button is there before the system has loaded the file, and does nothing until then. The bar gets the name with the file.
    private func closePreview(of name: String, in app: XCUIApplication) {
        let close = preview(in: app)
        XCTAssertTrue(close.waitForExistence(timeout: 3 * timeout), "The preview does not open")
        expectToExist(app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH %@", name)).firstMatch)
        close.tap()
        expectToBeGone(close)
    }
}
#endif
