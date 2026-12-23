import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Observation
import SwiftUI
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import FyreBridge
@testable import FyreSwiftUI
@testable import FyreShowcaseKit
import FyreTestSupport

// MARK: - Synthetic PNG & Mock Fetcher Helpers

private enum MediaTestFixtures {
    static func makePNGData(width: Int, height: Int, r: UInt8 = 64, g: UInt8 = 128, b: UInt8 = 255) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            throw FyreImageLoadError.decodeFailed
        }
        context.setFillColor(red: CGFloat(r) / 255.0, green: CGFloat(g) / 255.0, blue: CGFloat(b) / 255.0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let cgImage = context.makeImage() else {
            throw FyreImageLoadError.decodeFailed
        }

        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw FyreImageLoadError.decodeFailed
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw FyreImageLoadError.decodeFailed
        }
        return mutableData as Data
    }
}

private final class StubImageFetcher: FyreImageResourceFetcher, Sendable {
    private struct State: Sendable {
        var responses: [URL: Result<FyreImageFetchResponse, any Error>] = [:]
        var fetchCounts: [URL: Int] = [:]
        var totalFetchCount: Int = 0
        var cancelledCount: Int = 0
        var isHeld: Bool = false
    }

    private let state = Mutex(State())

    /// With `isHeld`, no fetch finishes before ``release()``, so a test can act while one is in flight.
    init(
        responses: [URL: Result<FyreImageFetchResponse, any Error>] = [:],
        isHeld: Bool = false
    ) {
        state.withLock {
            $0.responses = responses
            $0.isHeld = isHeld
        }
    }

    func hold() {
        state.withLock { $0.isHeld = true }
    }

    func release() {
        state.withLock { $0.isHeld = false }
    }

    var totalFetchCount: Int {
        state.withLock { $0.totalFetchCount }
    }

    var cancelledCount: Int {
        state.withLock { $0.cancelledCount }
    }

    func fetchCount(for url: URL) -> Int {
        state.withLock { $0.fetchCounts[url] ?? 0 }
    }

    func setResponse(_ result: Result<FyreImageFetchResponse, any Error>, for url: URL) {
        state.withLock { $0.responses[url] = result }
    }

    func fetchImageData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreImageFetchResponse {
        let result: Result<FyreImageFetchResponse, any Error>? = state.withLock { state in
            state.totalFetchCount += 1
            state.fetchCounts[url, default: 0] += 1
            return state.responses[url]
        }

        _ = await waitUntil { !state.withLock { $0.isHeld } }

        if Task.isCancelled {
            state.withLock { $0.cancelledCount += 1 }
            throw CancellationError()
        }

        guard let result else {
            throw FyreImageLoadError.invalidHTTPStatus(404)
        }
        let response = try result.get()
        if response.data.count > maxBytes {
            throw FyreImageLoadError.responseTooLarge(limitBytes: maxBytes)
        }
        return response
    }
}

// MARK: - FyreImageLoader Tests

@Suite("Media: FyreImageLoader & AsyncImage", .oneAtATime)
struct Phase2ImageLoaderTests {
    @Test("ImageIO decoding decodes valid PNGs, downsamples oversized dimensions, and rejects corrupt bytes")
    func imageIODecodeAndDownsample() throws {
        let smallPNG = try MediaTestFixtures.makePNGData(width: 12, height: 8)
        let small = try FyreImageLoader.decodeImage(from: smallPNG, maxPixelDimension: 128)
        #expect(small.pixelWidth == 12)
        #expect(small.pixelHeight == 8)
        #expect(small.byteCost >= 12 * 8 * 4)

        let largePNG = try MediaTestFixtures.makePNGData(width: 128, height: 64)
        let downsampled = try FyreImageLoader.decodeImage(from: largePNG, maxPixelDimension: 32)
        #expect(max(downsampled.pixelWidth, downsampled.pixelHeight) == 32)
        #expect(downsampled.pixelWidth == 32)
        #expect(downsampled.pixelHeight == 16)

        #expect(throws: FyreImageLoadError.emptyResponse) {
            _ = try FyreImageLoader.decodeImage(from: Data())
        }
        #expect(throws: FyreImageLoadError.decodeFailed) {
            _ = try FyreImageLoader.decodeImage(from: Data("not-a-valid-image".utf8))
        }
    }

    @Test("FyreDefaultImageFetcher rejects non-HTTP(S) schemes before touching the network")
    func defaultFetcherRejectsUnsafeSchemes() async {
        let fetcher = FyreDefaultImageFetcher()
        let fileURL = URL(fileURLWithPath: "/etc/hosts")
        await #expect(throws: FyreImageLoadError.unsupportedScheme("file")) {
            _ = try await fetcher.fetchImageData(from: fileURL, for: nil, maxBytes: 1024)
        }

        let jsURL = URL(string: "javascript:alert(1)")!
        await #expect(throws: FyreImageLoadError.unsupportedScheme("javascript")) {
            _ = try await fetcher.fetchImageData(from: jsURL, for: nil, maxBytes: 1024)
        }
    }

    @Test("FyreImageLoader coalesces concurrent requests and hits cache synchronously afterwards")
    @MainActor
    func requestCoalescingAndSyncCacheHit() async throws {
        let url = URL(string: "https://cdn.fyre.local/avatar.png")!
        let png = try MediaTestFixtures.makePNGData(width: 16, height: 16)
        let fetcher = StubImageFetcher(
            responses: [url: .success(FyreImageFetchResponse(data: png, mimeType: "image/png", statusCode: 200))],
            isHeld: true
        )
        let loader = FyreImageLoader(fetcher: fetcher)

        #expect(loader.cachedImage(from: url, for: nil) == nil)

        let results = try await withThrowingTaskGroup(of: FyreDecodedImage.self) { group in
            for _ in 0..<6 {
                group.addTask {
                    try await loader.loadImage(from: url)
                }
            }
            let allWait = await waitUntil { loader.waiterCount(from: url, for: nil) == 6 }
            #expect(allWait)
            fetcher.release()

            var images: [FyreDecodedImage] = []
            for try await img in group {
                images.append(img)
            }
            return images
        }

        #expect(results.count == 6)
        #expect(fetcher.fetchCount(for: url) == 1)
        #expect(loader.inFlightRequestCount == 0)
        #expect(loader.cachedEntryCount == 1)
        #expect(loader.cachedImage(from: url, for: nil)?.pixelWidth == 16)

        // Subsequent load uses cache without fetching again.
        let cachedReload = try await loader.loadImage(from: url)
        #expect(cachedReload.pixelWidth == 16)
        #expect(fetcher.fetchCount(for: url) == 1)
    }

    @Test("Cancelling one coalesced waiter preserves shared fetch; cancelling last waiter cancels fetch")
    @MainActor
    func coalescedCancellationSemantics() async throws {
        let sharedURL = URL(string: "https://cdn.fyre.local/shared.png")!
        let soloURL = URL(string: "https://cdn.fyre.local/solo.png")!
        let png = try MediaTestFixtures.makePNGData(width: 10, height: 10)
        let fetcher = StubImageFetcher(
            responses: [
                sharedURL: .success(FyreImageFetchResponse(data: png, mimeType: "image/png", statusCode: 200)),
                soloURL: .success(FyreImageFetchResponse(data: png, mimeType: "image/png", statusCode: 200)),
            ],
            isHeld: true
        )
        let loader = FyreImageLoader(fetcher: fetcher)

        let cancelledWaiter = Task { try await loader.loadImage(from: sharedURL) }
        let survivingWaiter = Task { try await loader.loadImage(from: sharedURL) }
        #expect(await waitUntil { loader.waiterCount(from: sharedURL, for: nil) == 2 })
        cancelledWaiter.cancel()
        await #expect(throws: CancellationError.self) { try await cancelledWaiter.value }
        // It did not wait for the download, which goes on for the other one.
        #expect(loader.waiterCount(from: sharedURL, for: nil) == 1)

        fetcher.release()
        let survivingImage = try await survivingWaiter.value
        #expect(survivingImage.pixelWidth == 10)
        #expect(fetcher.fetchCount(for: sharedURL) == 1)
        #expect(fetcher.cancelledCount == 0)

        // Solo waiter cancellation must cancel the underlying fetch.
        fetcher.hold()
        let soloTask = Task { try await loader.loadImage(from: soloURL) }
        #expect(await waitUntil { fetcher.fetchCount(for: soloURL) == 1 })
        soloTask.cancel()
        await #expect(throws: CancellationError.self) { try await soloTask.value }
        #expect(await waitUntil { fetcher.cancelledCount == 1 })
        #expect(loader.inFlightRequestCount == 0)
    }

    @Test("LRU eviction enforces maxEntries and maxMemoryBytes and clears on engine memory pressure")
    @MainActor
    func lruEvictionAndEngineMemoryPressure() async throws {
        let urlA = URL(string: "https://cdn.fyre.local/a.png")!
        let urlB = URL(string: "https://cdn.fyre.local/b.png")!
        let urlC = URL(string: "https://cdn.fyre.local/c.png")!
        let png = try MediaTestFixtures.makePNGData(width: 8, height: 8)
        let fetcher = StubImageFetcher(responses: [
            urlA: .success(FyreImageFetchResponse(data: png)),
            urlB: .success(FyreImageFetchResponse(data: png)),
            urlC: .success(FyreImageFetchResponse(data: png)),
        ])

        let config = FyreImageLoaderConfiguration(
            maxEntries: 2,
            maxMemoryBytes: 1024 * 1024,
            maxDownloadBytes: 1024 * 1024,
            maxPixelDimension: 1024
        )
        let loader = FyreImageLoader(fetcher: fetcher, configuration: config)

        _ = try await loader.loadImage(from: urlA)
        _ = try await loader.loadImage(from: urlB)
        // Touch A so B becomes least-recently-used.
        #expect(loader.cachedImage(from: urlA, for: nil) != nil)
        _ = try await loader.loadImage(from: urlC)

        #expect(loader.cachedEntryCount == 2)
        #expect(loader.cachedImage(from: urlA, for: nil) != nil)
        #expect(loader.cachedImage(from: urlC, for: nil) != nil)
        #expect(loader.cachedImage(from: urlB, for: nil) == nil)

        // Byte-budget enforcement: 2 images of 16x16 (~1024 bytes each) with 1500 byte budget keeps only newest.
        let bigPNG = try MediaTestFixtures.makePNGData(width: 16, height: 16)
        let decodedSample = try FyreImageLoader.decodeImage(from: bigPNG)
        let byteFetcher = StubImageFetcher(responses: [
            urlA: .success(FyreImageFetchResponse(data: bigPNG)),
            urlB: .success(FyreImageFetchResponse(data: bigPNG)),
        ])
        let byteLoader = FyreImageLoader(
            fetcher: byteFetcher,
            configuration: FyreImageLoaderConfiguration(
                maxEntries: 10,
                maxMemoryBytes: decodedSample.byteCost + 16,
                maxDownloadBytes: 1024 * 1024,
                maxPixelDimension: 1024
            )
        )
        _ = try await byteLoader.loadImage(from: urlA)
        _ = try await byteLoader.loadImage(from: urlB)
        #expect(byteLoader.cachedEntryCount == 1)
        #expect(byteLoader.cachedByteCount <= decodedSample.byteCost + 16)
        #expect(byteLoader.cachedImage(from: urlB, for: nil) != nil)

        // Engine adopts host.imageResourceFetcher and clears cache on memory pressure.
        let host = ProgrammaticMockHost()
        host.imageResourceFetcher = fetcher
        let engine = FyreEngine(host: host)
        _ = try await engine.imageLoader.loadImage(from: urlA)
        #expect(engine.imageLoader.cachedEntryCount == 1)

        engine.handleMemoryPressure(.critical)
        #expect(engine.imageLoader.cachedEntryCount == 0)
        #expect(engine.imageLoader.cachedByteCount == 0)

        await engine.shutdown()
    }

    @Test("FyreImageLoader enforces maxDownloadBytes ceiling on fetched payloads")
    func enforcesMaxDownloadBytes() async throws {
        let url = URL(string: "https://cdn.fyre.local/oversized.png")!
        let png = try MediaTestFixtures.makePNGData(width: 32, height: 32)
        let fetcher = StubImageFetcher(responses: [
            url: .success(FyreImageFetchResponse(data: png))
        ])
        let loader = FyreImageLoader(
            fetcher: fetcher,
            configuration: FyreImageLoaderConfiguration(
                maxEntries: 8,
                maxMemoryBytes: 1024 * 1024,
                maxDownloadBytes: max(1, png.count - 1),
                maxPixelDimension: 1024
            )
        )
        await #expect(throws: FyreImageLoadError.responseTooLarge(limitBytes: max(1, png.count - 1))) {
            _ = try await loader.loadImage(from: url)
        }
        #expect(loader.cachedEntryCount == 0)
    }

    @Test("An image in a data address needs no fetcher and has the limits of any other image")
    func imageInDataAddress() async throws {
        func address(of png: Data) throws -> URL {
            try #require(URL(string: "data:image/png;base64,\(png.base64EncodedString())"))
        }
        let png = try MediaTestFixtures.makePNGData(width: 32, height: 16)
        let fetcher = StubImageFetcher()
        let loader = FyreImageLoader(
            fetcher: fetcher,
            configuration: FyreImageLoaderConfiguration(
                maxEntries: 8,
                maxMemoryBytes: 1024 * 1024,
                maxDownloadBytes: png.count,
                maxPixelDimension: 16
            )
        )

        let url = try address(of: png)
        let image = try await loader.loadImage(from: url)
        #expect(image.pixelWidth == 16)
        #expect(image.pixelHeight == 8)
        #expect(fetcher.totalFetchCount == 0)
        #expect(loader.cachedImage(from: url, for: nil) != nil)
        #expect(loader.cachedByteCount == image.byteCost + url.absoluteString.utf8.count)

        let tooManyBytes = try address(of: png + [0])
        await #expect(throws: FyreImageLoadError.responseTooLarge(limitBytes: png.count)) {
            _ = try await loader.loadImage(from: tooManyBytes)
        }
        let tooManyPixels = try address(of: MediaTestFixtures.makePNGData(width: 4097, height: 1))
        await #expect(throws: FyreImageLoadError.decodeFailed) {
            _ = try await FyreImageLoader(fetcher: fetcher).loadImage(from: tooManyPixels)
        }
        let page = try #require(URL(string: "data:text/html;base64,PGI+"))
        await #expect(throws: FyreImageLoadError.unsupportedScheme("data")) {
            _ = try await loader.loadImage(from: page)
        }
        #expect(loader.cachedEntryCount == 1)
    }

    @Test("Custom-configured FyreDefaultImageFetcher and FyreDefaultFontFetcher deallocate cleanly with zero URLSession delegate retain cycle")
    @MainActor
    func customFetchersDeallocateWithoutRetainCycle() async {
        weak var weakImageFetcher: FyreDefaultImageFetcher?
        weak var weakImageClient: AnyObject?
        weak var weakFontFetcher: FyreDefaultFontFetcher?
        weak var weakFontClient: AnyObject?

        do {
            let imageConfig = URLSessionConfiguration.ephemeral
            let imageFetcher = FyreDefaultImageFetcher(configuration: imageConfig)
            weakImageFetcher = imageFetcher
            weakImageClient = imageFetcher.debugStreamingClientForTesting

            let fontConfig = URLSessionConfiguration.ephemeral
            let fontFetcher = FyreDefaultFontFetcher(configuration: fontConfig)
            weakFontFetcher = fontFetcher
            weakFontClient = fontFetcher.debugStreamingClientForTesting

            #expect(weakImageFetcher != nil)
            #expect(weakImageClient != nil)
            #expect(weakFontFetcher != nil)
            #expect(weakFontClient != nil)
        }

        // URLSession lets go of its delegate on its own queue.
        _ = await waitUntil {
            weakImageFetcher == nil && weakImageClient == nil && weakFontFetcher == nil && weakFontClient == nil
        }

        #expect(weakImageFetcher == nil)
        #expect(weakImageClient == nil)
        #expect(weakFontFetcher == nil)
        #expect(weakFontClient == nil)
    }

    #if os(macOS)
    @Test("Mounted <AsyncImage> loads through engine.imageLoader and handles failure without spurious diagnostics")
    @MainActor
    func asyncImageUsesEngineImageLoader() async throws {
        let successURL = URL(string: "https://cdn.fyre.local/banner.png")!
        let failureURL = URL(string: "https://cdn.fyre.local/broken.png")!
        let png = try MediaTestFixtures.makePNGData(width: 24, height: 24)
        let fetcher = StubImageFetcher(responses: [
            successURL: .success(FyreImageFetchResponse(data: png, mimeType: "image/png", statusCode: 200)),
            failureURL: .failure(FyreImageLoadError.invalidHTTPStatus(503)),
        ])

        let host = ProgrammaticMockHost()
        host.imageResourceFetcher = fetcher
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://cdn.fyre.local/")!)

        let doc = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [
                FyreSubtreeNode(
                    id: 2,
                    kind: .element,
                    tagName: "VStack",
                    children: [
                        FyreSubtreeNode(
                            id: 3,
                            kind: .element,
                            tagName: "AsyncImage",
                            attributes: ["url": successURL.absoluteString, "scale": "2"],
                            children: [
                                FyreSubtreeNode(
                                    id: 4,
                                    kind: .element,
                                    tagName: "AsyncImage",
                                    attributes: ["template": "phase.success", "image": "true", "style": "resizable().frame(width: 24, height: 24)"]
                                ),
                            ]
                        ),
                        FyreSubtreeNode(
                            id: 5,
                            kind: .element,
                            tagName: "AsyncImage",
                            attributes: ["url": failureURL.absoluteString],
                            children: [
                                FyreSubtreeNode(
                                    id: 6,
                                    kind: .element,
                                    tagName: "Text",
                                    attributes: ["template": "phase.failure"],
                                    children: [FyreSubtreeNode(id: 7, kind: .text, textValue: "Fallback")]
                                ),
                            ]
                        ),
                    ]
                ),
            ]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: doc)])

        let window = HostedWindow(
            FyreView(session: session).frame(width: 320, height: 240),
            size: CGSize(width: 320, height: 240)
        )
        defer { window.close() }

        let loaded = await waitUntil {
            fetcher.fetchCount(for: successURL) == 1
                && fetcher.fetchCount(for: failureURL) == 1
                && engine.imageLoader.cachedImage(from: successURL, for: session.pageURL) != nil
        }
        #expect(loaded == true)
        #expect(session.debugDiagnostics.isEmpty)

        let banner = try #require(NSImage(data: png))
        await expectMatch(FyreView(session: session)) {
            SwiftUI.VStack {
                SwiftUI.Image(nsImage: banner).resizable().frame(width: 24, height: 24)
                SwiftUI.Text("Fallback")
            }
        }

        await engine.shutdown()
    }

    @Test("A data address that shows no image leads to the failure view and one short diagnostic", arguments: [
        "data:text/html;base64,PGI+",
        "data:image/png,hello",
        "data:image/png;base64,bm90IGFuIGltYWdl",
        "data:image/png;base64,\(Data(count: 4096).base64EncodedString())",
    ])
    @MainActor
    func unusableDataAddress(address: String) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <AsyncImage src="\(address)"><Text template="phase.failure">Fallback</Text></AsyncImage>
        """)
        let configuration = FyreImageLoaderConfiguration(
            maxEntries: 8,
            maxMemoryBytes: 1024 * 1024,
            maxDownloadBytes: 1024,
            maxPixelDimension: 1024
        )
        let engine = FyreEngine(host: host, imageLoader: FyreImageLoader(configuration: configuration))
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))

        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240))
        #expect(await waitUntil { !session.debugDiagnostics.isEmpty })
        #expect(session.debugDiagnostics.map(\.code) == ["FYRE-ATTR-001"])
        #expect(session.debugDiagnostics.allSatisfy { $0.message.count < 500 })
        window.close()

        // A diagnostic would lie on top of the page.
        session.clearDiagnostics()
        await expectMatch(FyreView(session: session)) { SwiftUI.Text("Fallback") }
        #expect(session.debugDiagnostics.isEmpty)

        await engine.shutdown()
    }
    #endif
}

// MARK: - FyreFontRegistry Tests

@Suite("Media: FyreFontRegistry", .oneAtATime)
struct Phase2FontRegistryTests {
    @Test("Rejects non-file URLs, missing files, empty data, oversized data, and corrupt bytes with FYRE-FONT-001")
    @MainActor
    func rejectsInvalidFontInputsWithDiagnostics() async {
        var observed: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { observed.append($0) }
        defer { FyreDiagnostics.removeObserver(token) }

        let registry = FyreFontRegistry()
        let remoteURL = URL(string: "https://fyre.local/font.ttf")!
        #expect(throws: FyreFontRegistrationError.invalidFileURL(remoteURL)) {
            _ = try registry.registerFont(at: remoteURL)
        }

        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("fyre-nonexistent-\(UUID().uuidString).ttf")
        #expect(throws: FyreFontRegistrationError.invalidFileURL(missingURL.standardizedFileURL)) {
            _ = try registry.registerFont(at: missingURL)
        }

        #expect(throws: FyreFontRegistrationError.emptyData) {
            _ = try registry.registerFont(data: Data())
        }

        let oversized = Data(repeating: 0, count: FyreFontRegistry.maxFontBytes + 1)
        #expect(throws: FyreFontRegistrationError.dataTooLarge(limitBytes: FyreFontRegistry.maxFontBytes)) {
            _ = try registry.registerFont(data: oversized)
        }

        #expect(throws: FyreFontRegistrationError.invalidFontData) {
            _ = try registry.registerFont(data: Data("not-a-font-file".utf8))
        }

        let receivedDiagnostics = await waitUntil {
            observed.filter { $0.code == "FYRE-FONT-001" }.count >= 5
        }
        #expect(receivedDiagnostics == true)
        #expect(registry.registeredFontCount == 0)
    }

    @Test("Registers valid font bytes, deduplicates identical payloads, and cleans up on unregisterAll()")
    func registersAndDeduplicatesValidFontBytes() throws {
        let candidatePaths = [
            "/System/Library/Fonts/Supplemental/Arial.ttf",
            "/System/Library/Fonts/Supplemental/Courier New.ttf",
            "/System/Library/Fonts/Supplemental/Georgia.ttf",
            "/System/Library/Fonts/Monaco.ttf",
            "/System/Library/Fonts/Geneva.ttf",
        ]
        guard let fontPath = candidatePaths.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            return
        }

        let fontData = try Data(contentsOf: URL(fileURLWithPath: fontPath))
        let registry = FyreFontRegistry()
        defer { registry.unregisterAll() }

        let first = try registry.registerFont(data: fontData, fileExtension: "ttf")
        #expect(!first.familyNames.isEmpty)
        #expect(!first.postScriptNames.isEmpty)
        #expect(registry.registeredFontCount == 1)
        #expect(registry.isRegistered(familyName: first.familyNames[0]))
        #expect(FileManager.default.fileExists(atPath: first.fileURL.path))

        // Identical bytes deduplicate without writing another file or incrementing count.
        let second = try registry.registerFont(data: fontData, fileExtension: "ttf")
        #expect(second == first)
        #expect(registry.registeredFontCount == 1)

        registry.unregisterAll()
        #expect(registry.registeredFontCount == 0)
        #expect(registry.registeredFamilyNames.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: first.fileURL.path))
    }

    private final class MockFontFetcher: FyreFontResourceFetcher, Sendable {
        private struct State: Sendable {
            var responses: [URL: Result<FyreFontFetchResponse, any Error>] = [:]
            var fetchCounts: [URL: Int] = [:]
            var gate: CheckedContinuation<Void, Never>?
            var gated: Bool = false
        }

        private let state = Mutex(State())

        init(
            responses: [URL: Result<FyreFontFetchResponse, any Error>] = [:],
            gated: Bool = false
        ) {
            state.withLock {
                $0.responses = responses
                $0.gated = gated
            }
        }

        func fetchCount(for url: URL) -> Int {
            state.withLock { $0.fetchCounts[url] ?? 0 }
        }

        func releaseGate() {
            let cont: CheckedContinuation<Void, Never>? = state.withLock { state in
                state.gated = false
                let pending = state.gate
                state.gate = nil
                return pending
            }
            cont?.resume()
        }

        func fetchFontData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreFontFetchResponse {
            let (isGated, result): (Bool, Result<FyreFontFetchResponse, any Error>?) = state.withLock { state in
                state.fetchCounts[url, default: 0] += 1
                return (state.gated, state.responses[url])
            }
            if isGated {
                await withCheckedContinuation { continuation in
                    let shouldResumeNow = state.withLock { state -> Bool in
                        if !state.gated { return true }
                        state.gate = continuation
                        return false
                    }
                    if shouldResumeNow {
                        continuation.resume()
                    }
                }
            }
            try Task.checkCancellation()
            guard let result else {
                throw FyreFontRegistrationError.invalidHTTPStatus(404)
            }
            let response = try result.get()
            if response.data.count > maxBytes {
                throw FyreFontRegistrationError.dataTooLarge(limitBytes: maxBytes)
            }
            return response
        }
    }

    private static func loadSystemFontSample(candidates: [String]) -> Data? {
        for name in candidates {
            let ctFont = CTFontCreateWithName(name as CFString, 16, nil)
            if let fontURL = CTFontCopyAttribute(ctFont, kCTFontURLAttribute) as? URL,
               fontURL.isFileURL,
               let data = try? Data(contentsOf: fontURL),
               !data.isEmpty {
                return data
            }
        }
        return nil
    }

    @Test("Loads a font from a data address, also when its base64 is percent-encoded", arguments: [false, true])
    @MainActor
    func loadsFontFromDataAddress(isPercentEncoded: Bool) async throws {
        let font = try #require(Self.loadSystemFontSample(candidates: ["Georgia", "Arial"]))
        var base64 = font.base64EncodedString()
        if isPercentEncoded {
            base64 = base64.replacing("+", with: "%2B").replacing("/", with: "%2F").replacing("=", with: "%3D")
        }
        let registry = FyreFontRegistry()
        defer { registry.unregisterAll() }
        let loaded = try await registry.loadFont(FyreFontFaceDescriptor(
            family: "Embedded", sourceURL: URL(string: "data:font/ttf;base64,\(base64)")
        ))
        #expect(try Data(contentsOf: loaded.fileURL) == font)
    }

    @Test("Rejects WOFF and WOFF2 container bytes with explicit FYRE-FONT-002 diagnostic")
    @MainActor
    func rejectsWOFFAndWOFF2WithClearDiagnostic() async {
        var observed: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { observed.append($0) }
        defer { FyreDiagnostics.removeObserver(token) }

        let registry = FyreFontRegistry()
        let woff2Bytes = Data([0x77, 0x4F, 0x46, 0x32, 0x00, 0x01, 0x00, 0x00])
        let woffBytes = Data([0x77, 0x4F, 0x46, 0x46, 0x00, 0x01, 0x00, 0x00])

        #expect(throws: FyreFontRegistrationError.unsupportedFormat("WOFF2")) {
            _ = try registry.registerFont(data: woff2Bytes, fileExtension: "woff2")
        }
        #expect(throws: FyreFontRegistrationError.unsupportedFormat("WOFF")) {
            _ = try registry.registerFont(data: woffBytes, fileExtension: "woff")
        }

        let gotDiagnostics = await waitUntil {
            observed.filter { $0.code == "FYRE-FONT-002" }.count >= 2
        }
        #expect(gotDiagnostics == true)
    }

    @Test("A cancelled font load ends at once, and the download goes on for the other one")
    @MainActor
    func cancelledFontLoadEndsAtOnce() async throws {
        let url = URL(string: "https://cdn.fyre.local/shared.ttf")!
        let font = try #require(Self.loadSystemFontSample(candidates: ["Georgia", "Arial"]))
        let fetcher = MockFontFetcher(
            responses: [url: .success(FyreFontFetchResponse(data: font, mimeType: "font/ttf", statusCode: 200))],
            gated: true
        )
        let registry = FyreFontRegistry(fetcher: fetcher, cacheConfiguration: FyreFontCacheConfiguration(maxDiskBytes: 0))
        defer { registry.unregisterAll() }
        func load(_ family: String) async -> Task<FyreRegisteredFont, any Error> {
            let task = Task { try await registry.loadFont(FyreFontFaceDescriptor(family: family, sourceURL: url)) }
            #expect(await waitUntil { registry.loadState(for: family) == .loading(display: .swap) })
            return task
        }
        let staying = await load("Staying")
        let cancelled = await load("Cancelled")

        cancelled.cancel()
        let hasEnded = Mutex(false)
        Task {
            _ = await cancelled.result
            hasEnded.withLock { $0 = true }
        }
        #expect(await waitUntil { hasEnded.withLock(\.self) })

        fetcher.releaseGate()
        #expect(try await staying.value.fileURL.pathExtension == "ttf")
        #expect(fetcher.fetchCount(for: url) == 1)
    }

    /// A thread of its own asks about many families all the time, while they wait for the same download.
    @Test("A font counts as loaded only when its name can be used")
    func loadedFontHasItsName() async throws {
        let url = try #require(URL(string: "https://example.com/font.ttc"))
        // With many faces, it takes a moment to find the one for a family.
        let font = try #require(Self.loadSystemFontSample(candidates: ["HelveticaNeue"]))
        let families = (1...50).map { "Family \($0)" }
        for _ in 1...10 {
            let fetcher = MockFontFetcher(
                responses: [url: .success(FyreFontFetchResponse(data: font, mimeType: "font/collection", statusCode: 200))],
                gated: true
            )
            let registry = FyreFontRegistry(fetcher: fetcher, cacheConfiguration: FyreFontCacheConfiguration(maxDiskBytes: 0))
            defer { registry.unregisterAll() }

            let withoutName = Mutex<Set<String>>([])
            let isDone = Mutex(false)
            defer { isDone.withLock { $0 = true } }
            Thread.detachNewThread {
                while !isDone.withLock(\.self) {
                    for family in families
                        where registry.loadState(for: family) == .loaded && !registry.isRegistered(familyName: family) {
                        withoutName.withLock { _ = $0.insert(family) }
                    }
                }
            }
            try await withThrowingTaskGroup { group in
                for family in families {
                    group.addTask {
                        _ = try await registry.loadFont(FyreFontFaceDescriptor(family: family, sourceURL: url))
                    }
                }
                let allWait = await waitUntil {
                    families.allSatisfy { registry.loadState(for: $0) == .loading(display: .swap) }
                }
                #expect(allWait)
                fetcher.releaseGate()
                try await group.waitForAll()
            }
            #expect(withoutName.withLock(\.self) == [])
        }
    }

    @Test("Remote font downloads coalesce concurrent loads, persist to disk cache, and hit disk with zero network fetches on restart")
    @MainActor
    func remoteFontCoalescingAndPersistentDiskCache() async throws {
        guard let ttfData = Self.loadSystemFontSample(candidates: ["Georgia", "Arial", "CourierNewPSMT", "Didot"]) else {
            return
        }

        let cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fyre-font-cache-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let url = try #require(URL(string: "https://cdn.fyre.local/editorial-regular.ttf"))
        let fetcher1 = MockFontFetcher(
            responses: [url: .success(FyreFontFetchResponse(data: ttfData, mimeType: "font/ttf", statusCode: 200))],
            gated: true
        )
        let config = FyreFontCacheConfiguration(cacheDirectory: cacheDir)
        let registry1 = FyreFontRegistry(fetcher: fetcher1, cacheConfiguration: config)
        defer { registry1.unregisterAll() }

        let descriptor = FyreFontFaceDescriptor(
            family: "FyreBrandDisplay",
            sourceURL: url,
            weight: .regular,
            style: .normal,
            display: .swap
        )

        // 3 concurrent loads coalesce into a single HTTP request.
        async let r1 = registry1.loadFont(descriptor)
        async let r2 = registry1.loadFont(descriptor)
        async let r3 = registry1.loadFont(descriptor)
        #expect(await waitUntil { fetcher1.fetchCount(for: url) == 1 } == true)
        fetcher1.releaseGate()
        let (f1, f2, f3) = try await (r1, r2, r3)

        #expect(fetcher1.fetchCount(for: url) == 1)
        #expect(f1.fileURL == f2.fileURL)
        #expect(f2.fileURL == f3.fileURL)
        #expect(FileManager.default.fileExists(atPath: f1.fileURL.path))
        #expect(registry1.isRegistered(familyName: "FyreBrandDisplay"))

        // Second fresh registry sharing the same disk cache registers from disk with 0 network requests!
        let fetcher2 = MockFontFetcher(
            responses: [url: .success(FyreFontFetchResponse(data: ttfData, mimeType: "font/ttf", statusCode: 200))]
        )
        let registry2 = FyreFontRegistry(fetcher: fetcher2, cacheConfiguration: config)
        defer { registry2.unregisterAll() }

        let fromDisk = try await registry2.loadFont(descriptor)
        #expect(fetcher2.fetchCount(for: url) == 0)
        #expect(fromDisk.postScriptNames == f1.postScriptNames)
        #expect(registry2.isRegistered(familyName: "FyreBrandDisplay"))
    }

    @Test("CSS @font-face family/weight/italic alias matching, surgical per-family @Observable invalidation, and font-display: block")
    @MainActor
    func cssAliasMatchingReactiveObservationAndBlockDisplay() async throws {
        guard let regularData = Self.loadSystemFontSample(candidates: ["Georgia", "Baskerville", "TimesNewRomanPSMT"]),
              let boldData = Self.loadSystemFontSample(candidates: ["Georgia-Bold", "Arial-BoldMT", "CourierNewPS-BoldMT"]),
              let italicData = Self.loadSystemFontSample(candidates: ["Georgia-Italic", "Arial-ItalicMT", "CourierNewPS-ItalicMT"]) else {
            return
        }

        let cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fyre-font-alias-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let blockURL = try #require(URL(string: "https://cdn.fyre.local/block-display.ttf"))
        let gatedFetcher = MockFontFetcher(
            responses: [blockURL: .success(FyreFontFetchResponse(data: regularData, mimeType: "font/ttf", statusCode: 200))],
            gated: true
        )
        let registry = FyreFontRegistry(
            fetcher: gatedFetcher,
            cacheConfiguration: FyreFontCacheConfiguration(cacheDirectory: cacheDir, blockDisplayTimeout: .seconds(600))
        )
        defer { registry.unregisterAll() }

        // 1. Surgical per-family observation: bumping "AlphaFamily" does NOT bump "BetaFamily".
        let alphaBefore = registry.revision(for: "AlphaFamily")
        let betaBefore = registry.revision(for: "BetaFamily")

        let alphaObserved = Mutex(false)
        _ = withObservationTracking {
            registry.revision(for: "AlphaFamily")
        } onChange: {
            alphaObserved.withLock { $0 = true }
        }

        let betaObserved = Mutex(false)
        _ = withObservationTracking {
            registry.revision(for: "BetaFamily")
        } onChange: {
            betaObserved.withLock { $0 = true }
        }

        let regularRegistered = try await registry.registerFontFace(
            FyreFontFacePayload(
                tabID: 1,
                descriptor: FyreFontFaceDescriptor(family: "AlphaFamily", weight: .regular, style: .normal),
                data: regularData,
                fileExtension: "ttf"
            )
        )
        let boldRegistered = try await registry.registerFontFace(
            FyreFontFacePayload(
                tabID: 1,
                descriptor: FyreFontFaceDescriptor(family: "AlphaFamily", weight: .bold, style: .normal),
                data: boldData,
                fileExtension: "ttf"
            )
        )
        let italicRegistered = try await registry.registerFontFace(
            FyreFontFacePayload(
                tabID: 1,
                descriptor: FyreFontFaceDescriptor(family: "AlphaFamily", weight: .regular, style: .italic),
                data: italicData,
                fileExtension: "ttf"
            )
        )

        #expect(registry.revision(for: "AlphaFamily") > alphaBefore)
        #expect(registry.revision(for: "BetaFamily") == betaBefore)
        #expect(alphaObserved.withLock { $0 } == true)
        #expect(betaObserved.withLock { $0 } == false)

        // 2. CSS Fonts Level 4 weight/style alias matching (case-insensitive family lookup).
        let resRegular = registry.resolveCustomFont(family: "alphafamily", weight: .regular, isItalic: false)
        #expect(resRegular.matchedAlias == true)
        #expect(resRegular.matchedWeight == true)
        #expect(resRegular.coreTextName == regularRegistered.postScriptNames.first)

        let resBold = registry.resolveCustomFont(family: "AlphaFamily", weight: .bold, isItalic: false)
        #expect(resBold.matchedAlias == true)
        #expect(resBold.matchedWeight == true)
        #expect(resBold.coreTextName == boldRegistered.postScriptNames.first)

        // CSS rule: weight 600 (>500) prefers heavier (700) before lighter (400).
        let resSemibold = registry.resolveCustomFont(family: "AlphaFamily", weight: .semibold, isItalic: false)
        #expect(resSemibold.matchedAlias == true)
        #expect(resSemibold.coreTextName == boldRegistered.postScriptNames.first)

        let resItalic = registry.resolveCustomFont(family: "AlphaFamily", weight: .regular, isItalic: true)
        #expect(resItalic.matchedAlias == true)
        #expect(resItalic.matchedItalic == true)
        #expect(resItalic.coreTextName == italicRegistered.postScriptNames.first)

        // 3. font-display: block hides fallback text while download is in-flight, then reveals on load.
        let blockDescriptor = FyreFontFaceDescriptor(
            family: "BlockedWebFont",
            sourceURL: blockURL,
            weight: .regular,
            style: .normal,
            display: .block
        )
        let loadTask = Task {
            try await registry.loadFont(blockDescriptor)
        }
        let enteredBlock = await waitUntil {
            registry.resolveCustomFont(family: "BlockedWebFont").shouldHideForBlockDisplay
        }
        #expect(enteredBlock == true)

        gatedFetcher.releaseGate()
        _ = try await loadTask.value

        let afterLoad = registry.resolveCustomFont(family: "BlockedWebFont")
        #expect(afterLoad.shouldHideForBlockDisplay == false)
        #expect(afterLoad.matchedAlias == true)
    }

    @Test("Host emitFontFace, declarative <FontFace> VML element, and Typography showcase remote font buttons work end-to-end")
    @MainActor
    func hostEmitFontFaceAndDeclarativeFontFaceElementWorkEndToEnd() async throws {
        guard let sampleData = Self.loadSystemFontSample(candidates: ["Georgia", "Arial", "CourierNewPSMT"]) else {
            return
        }

        let cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fyre-font-e2e-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let remoteURL = try #require(URL(string: "https://cdn.fyre.local/vml-element.ttf"))
        let fetcher = MockFontFetcher(
            responses: [remoteURL: .success(FyreFontFetchResponse(data: sampleData, mimeType: "font/ttf", statusCode: 200))]
        )

        let host = LocalVMLMockHost()
        host.fontResourceFetcher = fetcher
        let customRegistry = FyreFontRegistry(
            fetcher: fetcher,
            cacheConfiguration: FyreFontCacheConfiguration(cacheDirectory: cacheDir)
        )
        let engine = FyreEngine(host: host, registry: .standard(), fontRegistry: customRegistry)
        let firstTab = try await engine.openTab()
        let noPage = URL(string: "about:blank")

        // 1. Host-pushed @font-face (Crane delivery path) registers automatically on engine.fontRegistry.
        host.emitFontFace(
            FyreFontFacePayload(
                tabID: firstTab.id,
                descriptor: FyreFontFaceDescriptor(family: "CranePushedFont", weight: .bold, style: .normal),
                data: sampleData,
                fileExtension: "ttf"
            )
        )
        let pushedRegistered = await waitUntil {
            engine.fontRegistry.isRegistered(familyName: "CranePushedFont", on: noPage)
        }
        #expect(pushedRegistered == true)
        #expect(engine.fontRegistry.resolveCustomFont(family: "CranePushedFont", weight: .bold, on: noPage).matchedAlias == true)

        // 2. Declarative <FontFace> VML element triggers remote load and reactive swap on <Text>.
        let vml = """
        <VStack>
            <FontFace family="DeclarativeWebFont" src="https://cdn.fyre.local/vml-element.ttf" weight="regular" display="swap" />
            <Text style="font(.custom(&quot;DeclarativeWebFont&quot;, size: 22)).underline()">Hello Remote Font</Text>
        </VStack>
        """
        host.registerRoute("/remote-font", vml: vml)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/remote-font")!)
        #expect(await waitUntil { session.store.root != nil } == true)

        #if os(macOS)
        do {
            let window = HostedWindow(
                FyreView(session: session).frame(width: 420, height: 240),
                size: CGSize(width: 420, height: 240)
            )
            defer { window.close() }

            let elementLoaded = await waitUntil {
                engine.fontRegistry.isRegistered(familyName: "DeclarativeWebFont", on: session.pageURL)
            }
            #expect(elementLoaded == true)
            #expect(fetcher.fetchCount(for: remoteURL) == 1)
            #expect(session.debugDiagnostics.isEmpty)
        }
        #endif

        await engine.shutdown()
        customRegistry.unregisterAll()

        // 3. Showcase Typography remote font buttons work end-to-end with zero diagnostics.
        let controller = ShowcaseController(usesDiskCache: false)
        controller.selectedRoute = .typography
        await controller.ensureStartedAndOpenActive()
        let typoSession = try #require(controller.sessionsByRoute[.typography])
        let root = try #require(controller.host.currentRoot(for: typoSession.id))
        let loadBtn = try #require(ShowcaseFixtures.findElement(withElementID: "btn-font-load-editorial", in: root))
        typoSession.activate(loadBtn.id)

        let editorialLoaded = await waitUntil {
            controller.engine.fontRegistry.isRegistered(familyName: "FyreEditorial")
        }
        #expect(editorialLoaded == true)
        #expect(typoSession.debugDiagnostics.isEmpty)

        controller.engine.fontRegistry.unregisterAll()
        controller.engine.fontRegistry.clearDiskCache()
        await controller.shutdown()
    }

    // MARK: - What an Element Hears About Its Font

    /// The `load` and `error` events that a page has got, each with the family of the font.
    private final class FontEvents: Sendable {
        private let events = Mutex<[String]>([])

        var all: [String] { events.withLock(\.self).sorted() }

        init(of host: LocalVMLMockHost) {
            host.onInput { [weak self] _, _, event in
                guard case .customEvent(_, let name, let detail, _) = event else { return }
                let font = detail.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any]
                self?.events.withLock { $0.append("\(name) \(font?["family"] as? String ?? "")") }
            }
        }
    }

    @Test("Every <FontFace> gets one `load` or `error`, without an attribute that asks for it")
    @MainActor
    func oneEventForEachFontElement() async throws {
        let bytes = try #require(Self.loadSystemFontSample(candidates: ["Georgia", "Arial", "CourierNewPSMT"]))
        let addresses = ["head", "body", "absolute", "new"].compactMap { URL(string: "https://app.example/shop/\($0).ttf") }
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Text>Start</Text>")
        host.registerRoute("/shop/orders", vml: """
        <vml>
            <head>
                <FontFace family="Head" src="head.ttf" />
                <FontFace family="Refused in head" src="file:///secret.ttf" />
            </head>
            <body>
                <VStack id="fonts">
                    <FontFace family="Body" src="body.ttf" weight="650" />
                    <FontFace family="Absolute" src="https://app.example/shop/absolute.ttf" />
                    <FontFace id="missing" family="Missing" src="missing.ttf" />
                    <FontFace family="Refused" src="file:///secret.ttf" />
                </VStack>
            </body>
        </vml>
        """)
        let events = FontEvents(of: host)
        let registry = FyreFontRegistry(
            fetcher: MockFontFetcher(responses: Dictionary(uniqueKeysWithValues: addresses.map {
                ($0, .success(FyreFontFetchResponse(data: bytes, mimeType: "font/ttf", statusCode: 200)))
            })),
            cacheConfiguration: FyreFontCacheConfiguration(maxDiskBytes: 0)
        )
        let engine = FyreEngine(host: host, fontRegistry: registry)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        session.navigate(to: try #require(URL(string: "https://app.example/shop/orders")))

        var expected = [
            "error Missing", "error Refused", "error Refused in head", "load Absolute", "load Body", "load Head",
        ]
        #expect(await waitUntil { events.all.count >= expected.count })
        #expect(events.all == expected)

        // An attribute that has nothing to do with the font changes nothing, and neither does a full copy of the page.
        let root = try #require(session.store.root)
        let page = try #require(host.currentRoot(for: session.id))
        let missing = try #require(ShowcaseFixtures.findElement(withElementID: "missing", in: page))
        host.emitOps(tabID: session.id, ops: [
            .setAttribute(nodeID: missing.id, name: "class", value: "brand"),
            .insertSubtree(parentID: root.id, previousSiblingID: nil, node: FyreSubtreeNode(
                id: try #require(host.allocateNodeID(in: session.id)),
                kind: .element,
                tagName: "FontFace",
                attributes: ["family": "Without address"]
            )),
        ])
        await host.requestResync(tabID: session.id)
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: missing.id, name: "src", value: "new.ttf")])
        expected += ["error Without address", "load Missing"]
        #expect(await waitUntil { events.all.count >= expected.count })
        #expect(events.all == expected.sorted())

        await engine.shutdown()
        registry.unregisterAll()
    }

    @Test("The engine alone says which font a <FontFace> gets, and none is an error")
    @MainActor
    func fontsOfTheEngine() async throws {
        let bytes = try #require(Self.loadSystemFontSample(candidates: ["Georgia", "Arial", "CourierNewPSMT"]))
        let address = try #require(URL(string: "https://cdn.example/brand.ttf"))
        let fetcher = MockFontFetcher(responses: [
            address: .success(FyreFontFetchResponse(data: bytes, mimeType: "font/ttf", statusCode: 200)),
        ])
        let registry = FyreFontRegistry(fetcher: fetcher, cacheConfiguration: FyreFontCacheConfiguration(maxDiskBytes: 0))
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, fontRegistry: registry)
        let session = try await engine.openTab()
        func element(_ id: FyreNodeID, _ family: String, _ source: String) -> FyreSubtreeNode {
            FyreSubtreeNode(id: id, kind: .element, tagName: "FontFace", attributes: ["family": family, "src": source])
        }
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: FyreSubtreeNode(
            id: 1, kind: .element, tagName: "body", children: [element(2, "Brand", "brand.ttf"), element(3, "Wrong", "https://")]
        ))])
        for (id, family, address) in [(2, "Brand", address), (3, "Wrong", nil)] as [(FyreNodeID, String, URL?)] {
            host.emitFontFace(FyreFontFacePayload(
                tabID: session.id, nodeID: id, descriptor: FyreFontFaceDescriptor(family: family, sourceURL: address)
            ))
        }

        var events: Set<String> {
            Set(host.recordedInputs.compactMap {
                if case .customEvent(let id, let name, _, _) = $0.event { "\(name) \(id)" } else { nil }
            })
        }
        #expect(await waitUntil { events.contains("load 2") && events.contains("error 3") })
        #expect(events == ["load 2", "error 3"])
        #expect(fetcher.fetchCount(for: address) == 1)
        await engine.shutdown()
        registry.unregisterAll()
    }

    @Test("The event of a font goes to the tab that the engine names")
    @MainActor
    func fontEventGoesToItsTab() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let tabs = [try await engine.openTab(), try await engine.openTab()]
        for tab in tabs {
            let font = FyreSubtreeNode(id: 2, kind: .element, tagName: "Text")
            let root = FyreSubtreeNode(id: 1, kind: .element, tagName: "VStack", children: [font])
            tab.receiveCommit(RenderCommit(tabID: tab.id, sequence: 1, ops: [.resetDocument(root: root)]))
        }
        let address = URL(string: "file:///secret.ttf")
        host.emitFontFace(FyreFontFacePayload(
            tabID: tabs[1].id,
            nodeID: 2,
            descriptor: FyreFontFaceDescriptor(family: "Refused", sourceURL: address)
        ))
        #expect(await waitUntil { !host.recordedInputs.isEmpty })
        #expect(host.recordedInputs.map(\.tabID) == [tabs[1].id])
        guard case .customEvent(2, "error", _, false) = host.recordedInputs.first?.event else {
            Issue.record("Got \(host.recordedInputs)")
            return
        }
        await engine.shutdown()
    }
}

// MARK: - Developer Experience Tests

@Suite("DX: Unified Logging, DevTools Lifecycle & Highlight Overlay", .oneAtATime)
struct Phase2DeveloperExperienceTests {
    @Test("FyreLoggers uses unified dev.fyre.crane subsystem and console warnings and errors emit FYRE-CONSOLE-001")
    @MainActor
    func unifiedLoggingAndConsoleErrorDiagnostics() async throws {
        #expect(FyreLoggers.subsystem == "dev.fyre.crane")

        var observed: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { observed.append($0) }
        defer { FyreDiagnostics.removeObserver(token) }

        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        try await engine.start()

        host.emitConsole(level: .info, message: "Regular info log")
        host.emitConsole(level: .warning, message: "Regular warning log")
        host.emitConsole(level: .error, message: "Uncaught ReferenceError: phx is not defined")

        #expect(await waitUntil { observed.contains { $0.severity == .error } })
        let messages = observed.filter { $0.code == "FYRE-CONSOLE-001" }
        #expect(messages.map(\.category) == [.console, .console])
        #expect(messages.map(\.severity) == [.warning, .error])
        #expect(messages.map(\.message) == ["Regular warning log", "Uncaught ReferenceError: phx is not defined"])

        #if DEBUG
        #expect(engine.consoleDiagnostics.map(\.message) == messages.map(\.message))
        #expect(engine.consoleDiagnosticsRevision >= 1)
        engine.clearConsoleDiagnostics()
        #expect(engine.consoleDiagnostics.isEmpty)
        #endif

        await engine.shutdown()
    }

    #if DEBUG
    @Test("DevTools starts automatically when configured and stops strictly BEFORE host.shutdown() (GH #202)")
    @MainActor
    func devToolsSafeTeardownOrder() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let options = FyreDevToolsOptions(
            enabled: true,
            host: "127.0.0.1",
            port: 9333,
            enableMCP: true,
            mcpPort: 9334
        )
        engine.devToolsOptions = options

        try await engine.start()
        let info = try #require(engine.activeDevToolsInfo)
        #expect(info.port == 9333)
        #expect(info.inspectorURL?.absoluteString == "ws://127.0.0.1:9333/devtools/page/1")
        #expect(info.frontendURL?.absoluteString == "http://127.0.0.1:9333/")
        #expect(info.mcpURL?.absoluteString == "http://127.0.0.1:9334/mcp")
        #expect(host.recordedDevToolsStarts == [options])
        #expect(host.queryDevToolsInfo() == info)

        await engine.shutdown()
        #expect(engine.activeDevToolsInfo == nil)
        #expect(host.devToolsStopCount == 1)

        // Verify strict GH #202 ordering: hostStart -> devToolsStart -> devToolsStop -> hostShutdown.
        #expect(host.lifecycleTrace == [
            .hostStart,
            .devToolsStart(options),
            .devToolsStop,
            .hostShutdown,
        ])
    }

    @Test("DevTools startup failure during engine.start() degrades resiliently with FYRE-DEVTOOLS-001")
    @MainActor
    func devToolsStartupFailureDegradesGracefully() async throws {
        struct BindError: Error, LocalizedError {
            var errorDescription: String? { "Address already in use" }
        }

        var observed: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { observed.append($0) }
        defer { FyreDiagnostics.removeObserver(token) }

        let host = ProgrammaticMockHost()
        host.setStubDevToolsStartError(BindError())
        let engine = FyreEngine(host: host)
        engine.devToolsOptions = FyreDevToolsOptions(enabled: true, host: "127.0.0.1", port: 9222)

        // Engine still boots even if DevTools port is already bound.
        try await engine.start()
        #expect(engine.isStarted == true)
        #expect(engine.activeDevToolsInfo == nil)
        #expect(observed.contains { $0.code == "FYRE-DEVTOOLS-001" })

        // Explicit startDevTools(_:) still throws for callers handling bind errors directly.
        await #expect(throws: BindError.self) {
            _ = try await engine.startDevTools(.standard)
        }

        await engine.shutdown()
        // Never calls stopDevTools when DevTools never became active.
        #expect(host.devToolsStopCount == 0)
    }

    #if os(macOS)
    @Test("DEBUG Overlay.highlightNode & filterable FyreDiagnosticsOverlay mount and update cleanly")
    @MainActor
    func debugHighlightAndDiagnosticsOverlayLiveMount() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        engine.devToolsOptions = FyreDevToolsOptions(enabled: true, host: "127.0.0.1", port: 9444)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/inspect")!)

        let doc = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [
                FyreSubtreeNode(
                    id: 42,
                    kind: .element,
                    tagName: "Text",
                    attributes: ["id": "hero-title"],
                    children: [FyreSubtreeNode(id: 43, kind: .text, textValue: "Inspectable Node")]
                ),
            ]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: doc)])
        #expect(await waitUntil { session.store.node(for: 42) != nil } == true)

        session.geometry.updateNode(
            42,
            frame: FyreRect(x: 24, y: 40, width: 180, height: 32),
            isRendered: true,
            zOrder: 1,
            renderedText: "Inspectable Node"
        )
        session.setHighlightedNode(42, label: "<Text#42>")
        #expect(session.highlightedNodeID == 42)
        #expect(session.highlightLabel == "<Text#42>")
        #expect(session.geometryRevision >= 1)

        session.recordDiagnostic("Sample warning", category: "modifier", severity: .warning, code: "FYRE-MOD-001")
        host.emitConsole(level: .error, message: "Sample console failure")
        #expect(await waitUntil { !engine.consoleDiagnostics.isEmpty } == true)

        // The text reports its real place on screen once the window has laid it out.
        let window = HostedWindow(
            FyreView(session: session).frame(width: 400, height: 300),
            size: CGSize(width: 400, height: 300)
        )
        defer { window.close() }
        #expect(await waitUntil {
            session.geometry.isRendered(42)
                && session.geometry.layoutBox(for: 42) != FyreRect(x: 24, y: 40, width: 180, height: 32)
        })

        // Fresh document reset clears active highlight cleanly.
        let nextDoc = FyreSubtreeNode(
            id: 100,
            kind: .document,
            children: [FyreSubtreeNode(id: 101, kind: .element, tagName: "VStack")]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: nextDoc)])
        #expect(await waitUntil { session.highlightedNodeID == nil } == true)

        await engine.shutdown()
    }

    @Test("A diagnostic in the list of a tab names its code once")
    @MainActor
    func diagnosticNamesItsCodeOnce() async throws {
        let engine = FyreEngine(host: ProgrammaticMockHost())
        let session = try await engine.openTab()
        let node = FyreNode(id: 7, kind: .element, tagName: "Text")
        FyreDiagnostics.emit(
            code: .view001, message: "Broken", node: node, session: session
        )

        let diagnostic = try #require(session.debugDiagnostics.last)
        #expect(diagnostic.code == "FYRE-VIEW-001")
        #expect(diagnostic.message == "<Text#7>: Broken")
        await engine.shutdown()
    }

    @Test("A highlighted element can have any size", arguments: ["1e300", "-1e300", ".infinity", ".nan"])
    @MainActor
    func highlightsElementOfAnySize(width: String) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/huge", vml: """
        <VStack style="frame(width: 100)">
            <Text style="frame(width: \(width))">Any size</Text>
            <Text>Small</Text>
        </VStack>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/huge"))
        let window = HostedWindow(
            FyreView(session: session).frame(width: 200, height: 200),
            size: CGSize(width: 200, height: 200)
        )
        defer { window.close() }
        var stack = session.store.root
        while let node = stack, node.tagName != "VStack" { stack = node.children.first }
        let texts = try #require(stack).children
        try #require(texts.count == 2)
        #expect(await waitUntil { texts.allSatisfy(\.lastReportedIsRendered) })
        let page = window.draw()

        session.setHighlightedNode(texts[0].id)
        window.layout()
        // SwiftUI cannot draw a highlight as large as 1e300. That of the next text shows that the page still works.
        session.setHighlightedNode(texts[1].id)
        #expect(await waitUntil { window.draw() != page })
        await engine.shutdown()
    }
    #endif
    #endif
}
