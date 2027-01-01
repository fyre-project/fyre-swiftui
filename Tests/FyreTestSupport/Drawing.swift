import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The pixels a view draws, all in one format, so that two drawings can be compared.
public struct Drawing: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// How many pixels there are per point, in each direction.
    private let scale: CGFloat
    /// Red, green, blue and alpha of every pixel, row by row, one byte each.
    private let pixels: Data

    public init?(_ image: CGImage, scale: CGFloat) {
        width = image.width
        height = image.height
        self.scale = scale
        var pixels = Data(count: image.width * image.height * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard isDrawn, !pixels.isEmpty else { return nil }
        self.pixels = pixels
    }

    /// Whether every pixel is the same. Two views that both draw nothing are equal, so a test that
    /// compares drawings also has to check that there is something to compare.
    public var isBlank: Bool {
        // Every pixel equals the next one.
        pixels.dropFirst(4) == pixels.dropLast(4)
    }

    /// Whether both look the same.
    public func looksLike(_ other: Drawing) -> Bool {
        // A control that sits a fraction of a pixel to the side reaches 700 with three pixels per point, as on an iPhone,
        // and 200 with two. "1 of 8" in place of "1 of 3", in small grey text, reaches 800 with two.
        let limit = scale > 2 ? 1_000 : 400
        return difference(from: other, upTo: limit) <= limit
    }

    /// How far the colors of both drawings are apart, summed up over all pixels.
    ///
    /// The same view can sit a fraction of a pixel to the side, which changes the edges of its text. So a color only
    /// counts as far as it lies outside the colors of the nine pixels around the same place in the other drawing.
    ///
    /// It stops as soon as the sum is above `limit`. For a whole window, it can take many seconds to count to the end.
    public func difference(from other: Drawing, upTo limit: Int = .max) -> Int {
        guard self != other else { return 0 }
        guard width == other.width, height == other.height else { return .max }
        // Nobody sees less than this. A test draws the shadow of a picker on tvOS slightly too light, and the edge of a glass
        // tab bar on iOS.
        let invisible = 8
        return pixels.withUnsafeBytes { pixels in
            other.pixels.withUnsafeBytes { otherPixels in
                let colors = pixels.assumingMemoryBound(to: SIMD4<UInt8>.self)
                let otherColors = otherPixels.assumingMemoryBound(to: SIMD4<UInt8>.self)
                var sum = 0
                for pixel in 0..<width * height {
                    let (color, otherColor) = (colors[pixel], otherColors[pixel])
                    guard color != otherColor else { continue }
                    // The pixels around it can only make the difference smaller, and to compare all of them takes long.
                    let distance = pointwiseMax(color, otherColor) &- pointwiseMin(color, otherColor)
                    guard distance.max() > invisible else { continue }
                    let difference = max(
                        excess(of: pixel, in: pixels, over: otherPixels),
                        excess(of: pixel, in: otherPixels, over: pixels)
                    )
                    if difference > invisible { sum += difference }
                    if sum > limit { break }
                }
                return sum
            }
        }
    }

    private func excess(of pixel: Int, in pixels: UnsafeRawBufferPointer, over other: UnsafeRawBufferPointer) -> Int {
        let (y, x) = pixel.quotientAndRemainder(dividingBy: width)
        var excess = 0
        for channel in 0..<4 {
            var lowest = 255
            var highest = 0
            for y in max(y - 1, 0)...min(y + 1, height - 1) {
                for x in max(x - 1, 0)...min(x + 1, width - 1) {
                    let neighbor = Int(other[(y * width + x) * 4 + channel])
                    lowest = min(lowest, neighbor)
                    highest = max(highest, neighbor)
                }
            }
            let color = Int(pixels[pixel * 4 + channel])
            excess = max(excess, lowest - color, color - highest)
        }
        return excess
    }

    /// Where the first and the last pixel with this color are in the row of pixels at `y`, in points.
    public func part(ofRowAt y: CGFloat, red: UInt8, green: UInt8, blue: UInt8) -> ClosedRange<CGFloat>? {
        let row = min(max(Int(y * scale), 0), height - 1) * width * 4
        let matches = (0..<width).filter { x in
            // The color of a display is never quite the one of the page.
            zip(pixels[(row + x * 4)...], [red, green, blue]).allSatisfy { abs(Int($0) - Int($1)) < 40 }
        }
        guard let first = matches.first, let last = matches.last else { return nil }
        return CGFloat(first) / scale...CGFloat(last + 1) / scale
    }

    /// The drawing as a PNG file, to attach to a failed test.
    public var png: Data? {
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              )
        else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

/// Draws `view` with an `ImageRenderer`, and again for as long as the picture is blank. Only for a view of SwiftUI itself.
///
/// On a busy simulator, Metal can take several seconds to compile its pipeline on the first picture,
/// so RenderBox's image provider times out and returns a blank image. Once the picture of SwiftUI is there, Metal is ready. So draw
/// the same view of a page after that, with ``drawingAtOnce(of:scale:)``: its first picture has to be right.
@MainActor
public func renderedDrawing(
    of view: some View,
    scale: CGFloat = 1,
    timeout: Duration = .seconds(60),
    maximumAttempts: Int = 200
) async -> Drawing? {
    await renderedDrawing(timeout: timeout, maximumAttempts: maximumAttempts) { drawingAtOnce(of: view, scale: scale) }
}

/// Draws `view` with an `ImageRenderer`, once. The picture can be blank.
@MainActor
public func drawingAtOnce(of view: some View, scale: CGFloat = 1) -> Drawing? {
    let renderer = ImageRenderer(content: view)
    renderer.scale = scale
    return renderer.cgImage.flatMap { Drawing($0, scale: scale) }
}

/// Calls `draw` until it returns a non-blank drawing, or until `timeout` has passed or `maximumAttempts`
/// have been tried.
@MainActor
public func renderedDrawing(
    timeout: Duration = .seconds(60),
    maximumAttempts: Int = 200,
    retryDelay: Duration = .milliseconds(50),
    draw: @MainActor () -> Drawing?
) async -> Drawing? {
    let limit = max(1, maximumAttempts)
    let deadline = ContinuousClock.now.advanced(by: timeout)
    for attempt in 1...limit {
        if let drawing = draw(), !drawing.isBlank { return drawing }
        if attempt == limit || Task.isCancelled || (attempt >= 2 && ContinuousClock.now >= deadline) {
            return nil
        }
        if attempt == 1 {
            await Task.yield()
        } else {
            try? await Task.sleep(for: retryDelay)
        }
    }
    return nil
}
