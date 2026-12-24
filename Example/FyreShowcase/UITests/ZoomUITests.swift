import notify
import XCTest

/// Takes pictures while a page slowly zooms out of a photo. The result bundle keeps all of them.
final class ZoomUITests: ShowcaseUITestCase {
    override func tearDown() async throws {
        slowAnimations(false)
    }

    func testPhotoIsHiddenWhileItsPageZoomsOutOfIt() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--zoom-test"]
        app.launch()
        let photo = app.buttons["Photo"]
        expectToExist(photo)
        let frame = photo.frame
        photo.tap()
        slowAnimations(true)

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
            XCTAssertFalse(picture.showsTop(of: frame), "In picture \(pictures), the photo is there twice.")
        }
        XCTAssertGreaterThan(pictures, 4, "The zoom was too fast to see it.")
    }

    /// Does what "Slow Animations" in the menu of the Simulator app does: everything moves ten times slower.
    private func slowAnimations(_ isOn: Bool) {
        let name = "com.apple.UIKit.SimulatorSlowMotionAnimationState"
        var token: Int32 = 0
        notify_register_check(name, &token)
        notify_set_state(token, isOn ? 1 : 0)
        notify_post(name)
        notify_cancel(token)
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

    /// White, or the light gray that it becomes during the zoom.
    private func isBackground(at point: CGPoint) -> Bool {
        let color = color(at: point)
        return min(color.red, color.green) > 210 && abs(color.blue - color.red) < 10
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
        !isBackground(at: CGPoint(x: photo.midX, y: photo.maxY + 40))
    }

    /// Whether the photo is still at its place. The page moves down while it grows, so the top of the photo would be
    /// visible above it. The page itself is wider than the photo, and a red back button on its way is narrower.
    func showsTop(of photo: CGRect) -> Bool {
        stride(from: photo.minY, to: photo.minY + 24, by: 2).contains { y in
            isRed(at: CGPoint(x: photo.minX + 4, y: y)) && isRed(at: CGPoint(x: photo.maxX - 4, y: y))
                && isBackground(at: CGPoint(x: photo.minX - 6, y: y))
        }
    }
}
