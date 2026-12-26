import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Synchronization

/// An image with all of its pixels or fewer, ready to draw on any thread.
struct FyreDecodedImage: @unchecked Sendable {
    let cgImage: CGImage
    /// Has the pixels that are missing here.
    let file: FyreImageFile
    /// How often the client has halved the number of pixels. With 0, the image has all of them.
    let halvings: Int

    var pixelWidth: Int { cgImage.width }
    var pixelHeight: Int { cgImage.height }

    var byteCost: Int {
        let (bytes, isTooLarge) = cgImage.bytesPerRow.multipliedReportingOverflow(by: cgImage.height)
        return isTooLarge ? .max : bytes
    }

    /// In points. The size does not depend on the pixels that are here, so nothing moves when the image gets all of them.
    func size(scale: CGFloat) -> CGSize {
        CGSize(width: CGFloat(file.width) / scale, height: CGFloat(file.height) / scale)
    }

    func swiftUIImage(scale: CGFloat) -> SwiftUI.Image {
        SwiftUI.Image(decorative: cgImage, scale: scale * CGFloat(cgImage.width) / CGFloat(file.width), orientation: .up)
    }
}

/// An image as its server has sent it, and what the client has decoded of it.
///
/// All pixels of a photo from a phone take 50 MB of memory, and most pages show it small. So the client only decodes as many as its
/// view needs on the screen. A view can get larger, so the file stays for as long as somebody has the image.
final class FyreImageFile: Sendable {
    /// The image in one size, for as long as somebody has it.
    private struct Decoded {
        weak var image: CGImage?
        var decoding: Task<FyreDecodedImage, any Error>?
    }

    private static let smallestSide: CGFloat = 200
    /// Not every graphics chip draws an image with a longer side.
    private static let longestSide: CGFloat = 8192
    /// The formats where a smaller image takes less memory if it comes right out of the file: 1.5 bytes for each pixel. In a thumbnail that
    /// is 4 bytes, and a Mac needs them twice. On other systems, the thumbnail of a JPEG file takes no memory of the app.
    #if os(macOS)
    private static let formatsWithoutThumbnail = ["public.jpeg", "public.heic", "public.avif"]
    #else
    private static let formatsWithoutThumbnail = ["public.heic", "public.avif"]
    #endif

    /// Where the file is from. `nil` for an address that holds the image itself, because it is as large as that.
    let download: FyreDownload?

    /// How many pixels the file has, with the image upright.
    let width: Int
    let height: Int

    /// The client always decodes a small image as a whole. Fewer pixels would save hardly any memory.
    let isSmall: Bool

    private let isUpright: Bool
    /// Whether each smaller image is a thumbnail.
    private let usesThumbnails: Bool
    private let maxPixels: Int
    /// Empty for a small image, because nobody needs the file again.
    private let data: Data
    private let decoded = Mutex<[Int: Decoded]>([:])

    /// How large the file is that stays here.
    var byteCount: Int { data.count }

    private init(_ data: Data, from download: FyreDownload?, mayBeKept: Bool, maxPixels: Int) throws {
        guard !data.isEmpty else { throw FyreImageLoadError.emptyResponse }
        guard let source = Self.source(of: data),
              let type = (CGImageSourceGetType(source) as String?)?.lowercased(), !type.contains("svg"),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { throw FyreImageLoadError.decodeFailed }
        func number(_ key: CFString) -> Int { (properties[key] as? NSNumber)?.intValue ?? 0 }
        let size = (number(kCGImagePropertyPixelWidth), number(kCGImagePropertyPixelHeight))
        let (pixels, isTooLarge) = size.0.multipliedReportingOverflow(by: size.1)
        // A panorama from an iPhone has 63 megapixels. A GIF or a WebP file has to be in memory as a whole, also for a smaller image.
        let limit = type.contains("gif") || type.contains("webp") ? 4096 * 4096 : 8192 * 8192
        guard min(size.0, size.1) > 0, !isTooLarge, pixels <= limit else { throw FyreImageLoadError.decodeFailed }
        self.download = download?.url.isDataURL == true ? nil : download
        let orientation = number(kCGImagePropertyOrientation)
        isUpright = orientation <= 1
        // A thumbnail can be upright when the photo in the file is not. SwiftUI could turn the image, too, but gets a tile wrong then.
        usesThumbnails = !isUpright || !Self.formatsWithoutThumbnail.contains(type)
        // From 5 on, the photo lies on its side.
        (width, height) = orientation > 4 ? (size.1, size.0) : size
        isSmall = CGFloat(max(width, height)) < 2 * Self.smallestSide
        self.maxPixels = maxPixels
        self.data = if isSmall { Data() } else if mayBeKept { data.onDisk } else { data }
    }

    /// Reads an image for a view that has `pixels` on the screen, or with all of its pixels, but with no more than `maxPixels`.
    ///
    /// An image that takes the place of `old` is not halved more often than that one. So it is as sharp from the start.
    static func decode(
        _ data: Data,
        from download: FyreDownload? = nil,
        for pixels: CGSize? = nil,
        replacing old: FyreDecodedImage? = nil,
        mayBeKept: Bool = true,
        maxPixels: Int = FyreImageLoaderConfiguration.default.maxPixels
    ) throws -> FyreDecodedImage {
        let file = try FyreImageFile(data, from: download, mayBeKept: mayBeKept, maxPixels: maxPixels)
        let halvings = max(file.fewestHalvings, min(file.halvings(for: pixels), old?.halvings ?? .max))
        return try file.decode(file.isSmall ? data : file.data, halved: halvings)
    }

    /// How often the client can halve the number of pixels for a view that has `pixels` on the screen.
    ///
    /// With such steps, a window that somebody resizes does not decode its images all the time.
    func halvings(for pixels: CGSize?) -> Int {
        var halvings = fewestHalvings
        guard let pixels, !isSmall else { return halvings }
        // With fewer than 1.4 pixels for each one on the screen, an image looks soft.
        let needed = 1.4 * max(pixels.width / CGFloat(width), pixels.height / CGFloat(height)) * side(halved: 0)
        while side(halved: halvings + step) >= max(needed, Self.smallestSide) { halvings += step }
        return halvings
    }

    /// How often the client halves the number of pixels at least.
    private var fewestHalvings: Int {
        var halvings = 0
        while (width * height) >> halvings > maxPixels || side(halved: halvings) > Self.longestSide { halvings += step }
        return halvings
    }

    /// Without a thumbnail, both sides become half as long at once.
    private var step: Int { usesThumbnails ? 1 : 2 }

    /// The longer side of the image.
    private func side(halved halvings: Int) -> CGFloat {
        CGFloat(max(width, height)) / pow(2, CGFloat(halvings) / 2)
    }

    /// The image with the most pixels that somebody has.
    var largest: FyreDecodedImage? {
        decoded.withLock { decoded in
            decoded.lazy.compactMap { halvings, decoded in decoded.image.map { (halvings, $0) } }.min { $0.0 < $1.0 }
        }.map { FyreDecodedImage(cgImage: $1, file: self, halvings: $0) }
    }

    /// Everybody who asks for the same size gets the same image, also if they ask while it is decoded.
    func image(halved halvings: Int) async throws -> FyreDecodedImage {
        let decoding = decoded.withLock { decoded in
            if let image = decoded[halvings]?.image {
                let image = FyreDecodedImage(cgImage: image, file: self, halvings: halvings)
                return Task<FyreDecodedImage, any Error> { image }
            }
            if let decoding = decoded[halvings]?.decoding { return decoding }
            let decoding = Task.detached(priority: .userInitiated) { [self] in try decode(data, halved: halvings) }
            decoded[halvings] = Decoded(decoding: decoding)
            return decoding
        }
        return try await decoding.value
    }

    private func decode(_ data: Data, halved halvings: Int) throws -> FyreDecodedImage {
        var image: CGImage?
        defer { decoded.withLock { $0[halvings] = Decoded(image: image) } }
        guard let source = Self.source(of: data) else { throw FyreImageLoadError.decodeFailed }
        // ImageIO can divide the sides of an image by 2, 4 and 8.
        image = if halvings == 0 && isUpright || !usesThumbnails && halvings <= 6 {
            CGImageSourceCreateImageAtIndex(source, 0, [
                kCGImageSourceSubsampleFactor: 1 << (halvings / 2), kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
        } else {
            CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(side(halved: halvings).rounded(.up)),
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
        }
        guard let image else { throw FyreImageLoadError.decodeFailed }
        return FyreDecodedImage(cgImage: image, file: self, halvings: halvings)
    }

    private static func source(of data: Data) -> CGImageSource? {
        CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
    }
}

private extension Data {
    /// The same bytes from a file, which the system only reads when somebody needs them. The file has no name any more, so nothing stays
    /// when the app ends.
    var onDisk: Data {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            // The app may have to read it while the device is locked.
            try write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication)
            return try Data(contentsOf: file, options: .alwaysMapped)
        } catch {
            return self
        }
    }
}
