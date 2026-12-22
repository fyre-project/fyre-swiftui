import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The pixels a view draws, all in one format, so that two drawings can be compared.
public struct Drawing: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// Red, green, blue and alpha of every pixel, row by row, one byte each.
    private let pixels: Data

    public init?(_ image: CGImage) {
        width = image.width
        height = image.height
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

    /// The share of pixels that look different, from 0 to 1. Drawings of a different size differ completely.
    ///
    /// The same view can sit a fraction of a pixel to the side, which changes the edges of its text. So a pixel only
    /// looks different when its color is not in the range of the nine pixels around the same place in the other drawing.
    public func difference(from other: Drawing) -> Double {
        guard self != other else { return 0 }
        guard width == other.width, height == other.height else { return 1 }
        let differing = pixels.withUnsafeBytes { pixels in
            other.pixels.withUnsafeBytes { otherPixels in
                (0..<width * height).count { pixel in
                    let bytes = pixel * 4..<pixel * 4 + 4
                    guard !pixels[bytes].elementsEqual(otherPixels[bytes]) else { return false }
                    return standsOut(pixel, of: pixels, in: otherPixels) || standsOut(pixel, of: otherPixels, in: pixels)
                }
            }
        }
        return Double(differing) / Double(width * height)
    }

    private func standsOut(_ pixel: Int, of pixels: UnsafeRawBufferPointer, in other: UnsafeRawBufferPointer) -> Bool {
        let (y, x) = pixel.quotientAndRemainder(dividingBy: width)
        // Nobody can see a difference of 8 or less. Red, green, blue and alpha go up to 255.
        let invisible = 8
        return (0..<4).contains { channel in
            var lowest = 255
            var highest = 0
            for y in max(y - 1, 0)...min(y + 1, height - 1) {
                for x in max(x - 1, 0)...min(x + 1, width - 1) {
                    let neighbor = Int(other[(y * width + x) * 4 + channel])
                    lowest = min(lowest, neighbor)
                    highest = max(highest, neighbor)
                }
            }
            return !(lowest - invisible...highest + invisible).contains(Int(pixels[pixel * 4 + channel]))
        }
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
