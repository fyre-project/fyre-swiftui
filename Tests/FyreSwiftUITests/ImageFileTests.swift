import CoreGraphics
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// How the client decodes the file of an image.
@MainActor
@Suite("Files of images", .oneAtATime)
struct ImageFileTests {
    /// The longer side of the smaller images is 2851, 2016, 1426, 1008, 713, 504, 356 and 252 pixels long.
    @Test("An image has between 1.4 and 2 pixels for each one that its view has on the screen, if the file has so many")
    func sizes() throws {
        let file = try FyreImageFile.decode(photoFile(width: 4032, height: 3024, type: .png), for: .zero).file
        for (pixels, halvings) in [
            (CGSize(width: 144, height: 108), 8), (CGSize(width: 181, height: 1), 7), (CGSize(width: 1, height: 162), 7),
            (CGSize(width: 1206, height: 905), 2), (CGSize(width: 1439, height: 1079), 2), (CGSize(width: 1441, height: 1080), 1),
            (CGSize(width: 2037, height: 100), 0), (CGSize(width: 9000, height: 9000), 0), (CGSize.zero, 8),
            (CGSize(width: CGFloat.infinity, height: .infinity), 0), (CGSize(width: CGFloat.nan, height: 1), 0), (nil, 0),
        ] as [(CGSize?, Int)] {
            #expect(file.halvings(for: pixels) == halvings, "\(pixels?.debugDescription ?? "all pixels")")
        }
    }

    #if os(macOS)
    /// The longer side of the smaller images is 2016, 1008, 504 and 252 pixels long.
    @Test("The sides of a photo become half as long with each step")
    func sizesOfPhoto() throws {
        let file = try FyreImageFile.decode(photoFile(width: 4032, height: 3024), for: .zero).file
        for (pixels, halvings) in [
            (CGSize.zero, 8), (CGSize(width: 181, height: 1), 6), (CGSize(width: 359, height: 269), 6), (CGSize(width: 1, height: 271), 4),
            (CGSize(width: 719, height: 539), 4), (CGSize(width: 721, height: 541), 2), (CGSize(width: 1439, height: 1079), 2),
            (CGSize(width: 1441, height: 1081), 0), (CGSize(width: 9000, height: 9000), 0), (nil, 0),
        ] as [(CGSize?, Int)] {
            #expect(file.halvings(for: pixels) == halvings, "\(pixels?.debugDescription ?? "all pixels")")
        }
        let small = try FyreImageFile.decode(photoFile(width: 1600, height: 1200), maxPixels: 1_000_000)
        #expect(small.pixelWidth == 800 && small.pixelHeight == 600)
    }
    #endif

    @Test("An image has at most as many pixels as the client can keep in memory, and no side is too long for a graphics chip", arguments: [
        (1600, 1200, 2_000_000, 1600, 1200), (1600, 1200, 1_000_000, 1132, 849), (1600, 1200, 480_000, 800, 600), (9000, 60, 1_000_000, 6364, 43),
    ])
    func largestSize(width: Int, height: Int, maxPixels: Int, expectedWidth: Int, expectedHeight: Int) throws {
        let image = try FyreImageFile.decode(photoFile(width: width, height: height, type: .png), maxPixels: maxPixels)
        #expect(image.pixelWidth == expectedWidth && abs(image.pixelHeight - expectedHeight) <= 1)
        #expect(image.file.width == width && image.file.height == height)
        #expect(image.file.halvings(for: CGSize(width: 9000, height: 9000)) == image.halvings)
    }

    @Test("Views that need an image in the same size share it, and it goes with the last one")
    func sharedImage() async throws {
        let file = try FyreImageFile.decode(photoFile(width: 1600, height: 1200), for: .zero).file
        #expect(file.largest == nil)
        var images: [CGImage] = []
        for _ in 1...3 { images.append(try await file.image(halved: 2).cgImage) }
        async let one = file.image(halved: 4)
        async let other = file.image(halved: 4)
        let (first, second) = try await (one.cgImage, other.cgImage)
        #expect(first === second && first.width == 400)
        #expect(Set(images.map { ObjectIdentifier($0) }).count == 1 && images[0].width == 800)
        #expect(file.largest?.halvings == 2)
        images = []
        #expect(await waitUntil { file.largest?.cgImage === first })
    }

    /// 6 means that the camera was turned by a quarter.
    @Test("A photo stands upright in each size", arguments: [0, 2, 4], [1, 3, 6, 8])
    func turnedPhoto(halvings: Int, orientation: Int) async throws {
        let decoded = try FyreImageFile.decode(photoFile(width: 1600, height: 1200, orientation: orientation), for: .zero)
        let isTurned = orientation > 4
        #expect(decoded.file.width == (isTurned ? 1200 : 1600) && decoded.file.height == (isTurned ? 1600 : 1200))
        let image = try await decoded.file.image(halved: halvings)
        let divisor = 1 << (halvings / 2)
        #expect(image.pixelWidth == decoded.file.width / divisor && image.pixelHeight == decoded.file.height / divisor)
    }
}
