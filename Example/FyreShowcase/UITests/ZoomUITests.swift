import XCTest

/// Takes pictures while a page slowly zooms out of a photo. The result bundle keeps all of them.
final class ZoomUITests: ShowcaseUITestCase {
    func testPhotoIsHiddenWhileItsPageZoomsOutOfIt() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--zoom-test"]
        app.launch()
        let photo = app.buttons["Photo"]
        expectToExist(photo)
        let frame = photo.frame
        photo.tap()

        var pictures = 0
        let deadline = Date().addingTimeInterval(2 * timeout)
        while Date() < deadline {
            let screenshot = XCUIScreen.main.screenshot()
            let picture = try XCTUnwrap(Picture(screenshot))
            if picture.isBlue(at: CGPoint(x: frame.midX, y: frame.maxY + 400)), picture.isBlue(at: CGPoint(x: 4, y: 400)) {
                break
            }
            guard picture.hasGrown(beyond: frame) else { continue }
            pictures += 1
            let attachment = XCTAttachment(screenshot: screenshot)
            attachment.name = "Zoom \(pictures)"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTAssertFalse(picture.showsWholePhoto(in: frame), "In picture \(pictures), the photo is there twice.")
        }
        XCTAssertGreaterThan(pictures, 2, "The zoom was too fast to see it.")
    }
}

/// The colors of a screenshot, in points.
private struct Picture {
    private let bytes: [UInt8]
    private let width: Int
    private let height: Int
    private let scale: CGFloat

    init?(_ screenshot: XCUIScreenshot) {
        guard let image = screenshot.image.cgImage else { return nil }
        width = image.width
        height = image.height
        scale = screenshot.image.scale
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let context else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        self.bytes = bytes
    }

    private func color(at point: CGPoint) -> (red: Int, green: Int, blue: Int) {
        let x = min(max(Int(point.x * scale), 0), width - 1)
        let y = min(max(Int(point.y * scale), 0), height - 1)
        let index = (y * width + x) * 4
        return (Int(bytes[index]), Int(bytes[index + 1]), Int(bytes[index + 2]))
    }

    private func isWhite(at point: CGPoint) -> Bool {
        let color = color(at: point)
        return min(color.red, color.green, color.blue) > 235
    }

    private func isRed(at point: CGPoint) -> Bool {
        let color = color(at: point)
        return color.red > 200 && color.green < 90 && color.blue < 90
    }

    func isBlue(at point: CGPoint) -> Bool {
        let color = color(at: point)
        return color.blue > 200 && color.red < 90 && color.green < 90
    }

    /// Whether something is visible far below the photo, where only the growing page can be.
    func hasGrown(beyond photo: CGRect) -> Bool {
        !isWhite(at: CGPoint(x: photo.midX, y: photo.maxY + 40))
    }

    /// Whether the photo is at its place, and not just a part of the growing page: then nothing is right beside it.
    func showsWholePhoto(in photo: CGRect) -> Bool {
        let inside = photo.insetBy(dx: 4, dy: 4)
        let outside = photo.insetBy(dx: -6, dy: -6)
        return corners(of: inside).allSatisfy(isRed) && corners(of: outside).contains(where: isWhite)
    }

    private func corners(of rect: CGRect) -> [CGPoint] {
        [rect.minX, rect.maxX].flatMap { x in [rect.minY, rect.maxY].map { CGPoint(x: x, y: $0) } }
    }
}
