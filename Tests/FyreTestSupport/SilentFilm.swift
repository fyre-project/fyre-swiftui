#if !os(watchOS)
import AVFoundation
import CommonCrypto
import UniformTypeIdentifiers

/// A black film without a sound track, 64 by 64 points, which the test makes itself.
public enum SilentFilm {
    private static let framesPerSecond: CMTimeScale = 30

    /// The film in one file.
    public static func mp4(seconds: Int = 1) async throws -> Data {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: file) }
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        try await write(seconds, with: writer)
        return try Data(contentsOf: file)
    }

    /// The film as a stream (HLS) with a part for each second: the head that all parts need, and the parts.
    public static func parts(seconds: Int = 4) async throws -> (head: Data, parts: [Data]) {
        let writer = AVAssetWriter(contentType: .mpeg4Movie)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = CMTime(value: 1, timescale: 1)
        writer.initialSegmentStartTime = .zero
        let collector = Collector()
        writer.delegate = collector
        try await write(seconds, with: writer)
        return (collector.head, collector.parts)
    }

    /// A part as `EXT-X-KEY` has it with the method `AES-128`.
    public static func encrypted(_ part: Data, key: Data, start: Data) -> Data {
        var (output, count) = (Data(count: part.count + kCCBlockSizeAES128), 0)
        let size = output.count
        output.withUnsafeMutableBytes { output in
            part.withUnsafeBytes { part in
                key.withUnsafeBytes { key in
                    start.withUnsafeBytes { start in
                        _ = CCCrypt(
                            CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), key.baseAddress, key.count,
                            start.baseAddress, part.baseAddress, part.count, output.baseAddress, size, &count
                        )
                    }
                }
            }
        }
        return output.prefix(count)
    }

    private final class Collector: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
        var head = Data()
        var parts: [Data] = []

        func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData data: Data, segmentType: AVAssetSegmentType) {
            if segmentType == .initialization { head = data } else { parts.append(data) }
        }
    }

    private static func write(_ seconds: Int, with writer: AVAssetWriter) async throws {
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalDurationKey: 1],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        if let pool = adaptor.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) }
        guard let black = buffer else { throw CocoaError(.fileWriteUnknown) }
        CVPixelBufferLockBaseAddress(black, [])
        memset(CVPixelBufferGetBaseAddress(black), 0, CVPixelBufferGetDataSize(black))
        CVPixelBufferUnlockBaseAddress(black, [])
        for frame in 0..<seconds * Int(framesPerSecond) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            guard adaptor.append(black, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: framesPerSecond)) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        input.markAsFinished()
        await withCheckedContinuation { done in writer.finishWriting { done.resume() } }
        if let error = writer.error { throw error }
    }
}
#endif
