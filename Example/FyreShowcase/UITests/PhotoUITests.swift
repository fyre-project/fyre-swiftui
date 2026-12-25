#if targetEnvironment(simulator)
import XCTest

/// Each new simulator comes with a few photos. These tests never run on a device, because the picker would show those of its
/// user there.
final class PhotoUITests: ShowcaseUITestCase {
    func testAFormSendsPhotosFromTheLibrary() {
        sendTwoPhotos()
    }

    /// There, the picker covers the whole page.
    func testAFormSendsPhotosFromAnIPhoneOnItsSide() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        sendTwoPhotos()
    }

    private func sendTwoPhotos() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--photo-test"]
        app.launch()
        expectToExist(app.buttons["Choose Photos"])
        app.buttons["Choose Photos"].tap()
        // Right after its first start, a simulator still adds its photos to the library.
        let photos = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'"))
        XCTAssertTrue(photos.element(boundBy: 1).waitForExistence(timeout: 120))
        for index in 0...1 { photos.element(boundBy: index).tap() }
        app.buttons["Add"].firstMatch.tap()

        // The picker closes when the photos are there.
        expectToBeGone(app.buttons["Add"].firstMatch)
        app.buttons["Send"].tap()
        let answer = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '2 photos with '")).firstMatch
        expectToExist(answer)
        let size = answer.label.split(separator: " ").compactMap { Int($0) }.last ?? 0
        XCTAssertGreaterThan(size, 200, answer.label)
    }
}
#endif
