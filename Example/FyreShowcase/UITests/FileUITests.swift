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
        closePreview(in: app)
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
        closePreview(in: app)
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
        closePreview(in: app)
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
        closePreview(in: app)
        expectToExist(app.navigationBars["Next"])
    }

    func testAFileFromASheetOpensAboveTheSheet() {
        let app = openFiles()
        app.buttons["Page With a Sheet"].tap()
        expectToExist(app.buttons["Quick File"])
        app.buttons["Quick File"].tap()
        closePreview(in: app)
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

    /// Where the system shows a file.
    private func preview(in app: XCUIApplication) -> XCUIElement { app.otherElements["QLPreviewControllerView"].firstMatch }

    /// The close button does nothing until the system has loaded the file, and nothing says when that is. A tap that comes too early can
    /// even hide the button, and one on the file brings it back. So this taps until the preview is gone, as a user does.
    private func closePreview(in app: XCUIApplication) {
        let preview = preview(in: app)
        // Before iOS 26, the button is called "Done".
        let isClose = NSPredicate(format: "identifier == 'QLOverlayDoneButtonAccessibilityIdentifier' OR label == 'Done'")
        let close = app.buttons.matching(isClose).firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 3 * timeout), "The preview does not open")
        for _ in 0..<10 where preview.exists {
            (close.exists ? close : preview).tap()
            if preview.waitForNonExistence(timeout: 5) { return }
        }
        XCTAssertFalse(preview.exists, "The preview does not close")
    }
}
#endif
