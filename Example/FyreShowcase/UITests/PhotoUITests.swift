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
        // A test that fails ends at once, without its `defer`.
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        sendTwoPhotos()
    }

    private func sendTwoPhotos() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--photo-test"]
        // The picker also has icons with names such as "Photos".
        let photos = app.images.matching(identifier: "PXGGridLayout-Info")
        // Another program draws the picker, and at times XCTest does not find it. Then only a new start of the app helps. Right
        // after its first start, a simulator also still adds its photos to the library.
        for _ in 1...3 {
            app.launch()
            expectToExist(app.buttons["Choose Photos"])
            app.buttons["Choose Photos"].tap()
            if photos.element(boundBy: 1).waitForExistence(timeout: 60) { break }
        }
        for index in 0...1 { photos.element(boundBy: index).tap() }
        app.buttons["Add"].firstMatch.tap()

        // The picker covers the page until the photos are there.
        expect(app.buttons["Send"], \.isHittable, true)
        app.buttons["Send"].tap()
        let answer = app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' photos with '")).firstMatch
        expectToExist(answer)
        XCTAssertTrue(answer.label.hasPrefix("2 "), answer.label)
        let size = answer.label.split(separator: " ").compactMap { Int($0) }.last ?? 0
        XCTAssertGreaterThan(size, 200, answer.label)
    }
}
#endif
