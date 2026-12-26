import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Observation
import SwiftUI
import Synchronization
import Testing
import UniformTypeIdentifiers
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
@testable import FyreShowcaseKit
import FyreTestSupport

// MARK: - Synthetic PNG Helpers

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
            throw FyreFileError.unreadable
        }
        context.setFillColor(red: CGFloat(r) / 255.0, green: CGFloat(g) / 255.0, blue: CGFloat(b) / 255.0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let cgImage = context.makeImage() else {
            throw FyreFileError.unreadable
        }

        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw FyreFileError.unreadable
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw FyreFileError.unreadable
        }
        return mutableData as Data
    }
}

// MARK: - FyreImageLoader Tests

@Suite("Media: FyreImageLoader & AsyncImage", .oneAtATime)
struct Phase2ImageLoaderTests {
    @Test("ImageIO decoding decodes valid PNGs, downsamples oversized dimensions, and rejects corrupt bytes")
    func imageIODecodeAndDownsample() throws {
        let smallPNG = try MediaTestFixtures.makePNGData(width: 12, height: 8)
        let small = try FyreImageFile.decode(smallPNG, maxPixels: 128 * 128)
        #expect(small.pixelWidth == 12)
        #expect(small.pixelHeight == 8)
        #expect(small.byteCost >= 12 * 8 * 4)

        let largePNG = try MediaTestFixtures.makePNGData(width: 128, height: 64)
        let downsampled = try FyreImageFile.decode(largePNG, maxPixels: 512)
        #expect(downsampled.pixelWidth == 32)
        #expect(downsampled.pixelHeight == 16)

        #expect(throws: FyreFileError.empty) {
            _ = try FyreImageFile.decode(Data())
        }
        #expect(throws: FyreFileError.unreadable) {
            _ = try FyreImageFile.decode(Data("not-a-valid-image".utf8))
        }
    }

    @Test("An image goes on loading for as long as one element waits for it")
    @MainActor
    func imageForOtherElement() async throws {
        let address = "https://cdn.fyre.local/shared.png"
        let url = try #require(URL(string: address))
        let host = ProgrammaticMockHost()
        let server = FileServer()
        server.serve(host)
        let engine = FyreEngine(host: host)
        let loader = engine.imageLoader
        let page = FyreFileUser.page(of: engine)

        let cancelledWaiter = Task { try await loader.loadImage(from: url, for: page) }
        let survivingWaiter = Task { try await loader.loadImage(from: url, for: page) }
        #expect(await waitUntil { loader.waiterCount(from: url, for: page) == 2 })
        cancelledWaiter.cancel()
        await #expect(throws: CancellationError.self) { try await cancelledWaiter.value }
        // It did not wait for the download, which goes on for the other one.
        #expect(loader.waiterCount(from: url, for: page) == 1)

        server.deliver(try MediaTestFixtures.makePNGData(width: 10, height: 10), at: address)
        #expect(try await survivingWaiter.value.pixelWidth == 10)
        #expect(host.recordedResources.count == 1)
        #expect(loader.inFlightRequestCount == 0)
        await engine.shutdown()
    }

    @Test("LRU eviction enforces maxEntries and maxMemoryBytes and clears on engine memory pressure")
    @MainActor
    func lruEvictionAndEngineMemoryPressure() async throws {
        let urlA = URL(string: "https://cdn.fyre.local/a.png")!
        let urlB = URL(string: "https://cdn.fyre.local/b.png")!
        let urlC = URL(string: "https://cdn.fyre.local/c.png")!
        let png = try MediaTestFixtures.makePNGData(width: 8, height: 8)
        let host = ProgrammaticMockHost()
        let server = FileServer(files: Dictionary(uniqueKeysWithValues: [urlA, urlB, urlC].map { ($0.absoluteString, png) }))
        server.serve(host)
        let engine = FyreEngine(host: host)
        let page = FyreFileUser.page(of: engine)

        let config = FyreImageLoaderConfiguration(
            maxEntries: 2,
            maxMemoryBytes: 1024 * 1024,
            maxDownloadBytes: 1024 * 1024,
            maxPixels: 1024 * 1024
        )
        let loader = FyreImageLoader(configuration: config)

        _ = try await loader.loadImage(from: urlA, for: page)
        _ = try await loader.loadImage(from: urlB, for: page)
        // Touch A so B becomes least-recently-used.
        #expect(loader.cachedImage(from: urlA, for: page.page) != nil)
        _ = try await loader.loadImage(from: urlC, for: page)

        #expect(loader.cachedEntryCount == 2)
        #expect(loader.cachedImage(from: urlA, for: page.page) != nil)
        #expect(loader.cachedImage(from: urlC, for: page.page) != nil)
        // The last task that has the image can end a moment later.
        #expect(await waitUntil { loader.cachedImage(from: urlB, for: page.page) == nil })

        // Byte-budget enforcement: 2 images of 16x16 (~1024 bytes each) with 1500 byte budget keeps only newest.
        let bigPNG = try MediaTestFixtures.makePNGData(width: 16, height: 16)
        let decodedSample = try FyreImageFile.decode(bigPNG)
        for url in [urlA, urlB] { server.deliver(bigPNG, at: url.absoluteString) }
        let byteLoader = FyreImageLoader(configuration: FyreImageLoaderConfiguration(
            maxEntries: 10,
            maxMemoryBytes: decodedSample.byteCost + 16,
            maxDownloadBytes: 1024 * 1024,
            maxPixels: 1024 * 1024
        ))
        _ = try await byteLoader.loadImage(from: urlA, for: page)
        _ = try await byteLoader.loadImage(from: urlB, for: page)
        #expect(byteLoader.cachedEntryCount == 1)
        #expect(byteLoader.cachedByteCount <= decodedSample.byteCost + 16)
        #expect(byteLoader.cachedImage(from: urlB, for: page.page) != nil)

        // The engine clears its cache on memory pressure.
        _ = try await engine.imageLoader.loadImage(from: urlA, for: page)
        #expect(engine.imageLoader.cachedEntryCount == 1)

        engine.handleMemoryPressure(.critical)
        #expect(engine.imageLoader.cachedEntryCount == 0)
        #expect(engine.imageLoader.cachedByteCount == 0)

        await engine.shutdown()
    }

    /// Only the engine knows how large a file is before all of it is there. A `data:` address holds the image itself.
    @Test("An image has a limit for its bytes and one for its pixels, also in a `data:` address", arguments: [false, true])
    @MainActor
    func limitsOfImage(isInAddress: Bool) async throws {
        let png = try MediaTestFixtures.makePNGData(width: 32, height: 16)
        // The start of a PNG file with 40,000 x 30,000 pixels.
        let tooManyPixels = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAnEAAAHUwCAIAAABDdHdX"))
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Text>Page</Text>")
        let server = FileServer()
        server.serve(host)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let page = FyreFileUser.page(in: session.id, of: engine)
        func url(of file: Data) throws -> URL {
            let address = "https://app.example/\(file.count).png"
            server.deliver(file, at: address)
            return try #require(URL(string: isInAddress ? "data:image/png;base64,\(file.base64EncodedString())" : address))
        }
        let loader = FyreImageLoader(configuration: FyreImageLoaderConfiguration(
            maxEntries: 8, maxMemoryBytes: 1024 * 1024, maxDownloadBytes: png.count, maxPixels: 128
        ))

        let image = try await loader.loadImage(from: url(of: png), for: page)
        #expect(image.pixelWidth == 16)
        #expect(image.pixelHeight == 8)
        let addressSize = try isInAddress ? url(of: png).absoluteString.utf8.count : 0
        #expect(loader.cachedByteCount == image.byteCost + image.file.byteCount + addressSize)

        await #expect(throws: FyreFileError.tooLarge(limitBytes: png.count)) {
            try await loader.loadImage(from: url(of: png + [0]), for: page)
        }
        await #expect(throws: FyreFileError.unreadable) {
            try await FyreImageLoader().loadImage(from: url(of: tooManyPixels), for: page)
        }
        #expect(loader.cachedEntryCount == 1)
        await engine.shutdown()
    }

    /// Such as one from the `<head>`, for the time without a network.
    @Test("A screen of the app shows an image that is in the address itself, and loads no other one")
    func imageOfScreen() async throws {
        let png = try MediaTestFixtures.makePNGData(width: 32, height: 16)
        let loader = FyreImageLoader()
        let url = try #require(URL(string: "data:image/png;base64,\(png.base64EncodedString())"))
        #expect(try await loader.loadImage(from: url, for: nil).pixelWidth == 32)
        for address in ["https://app.example/logo.png", "data:text/html;base64,PGI+", "data:image/png,hello"] {
            let url = try #require(URL(string: address))
            await #expect(throws: FyreFileError.unreadable) { try await loader.loadImage(from: url, for: nil) }
        }
    }

    #if os(macOS)
    @Test("Mounted <AsyncImage> loads through engine.imageLoader and handles failure without spurious diagnostics")
    @MainActor
    func asyncImageUsesEngineImageLoader() async throws {
        let successURL = URL(string: "https://cdn.fyre.local/banner.png")!
        let failureURL = URL(string: "https://cdn.fyre.local/broken.png")!
        let png = try MediaTestFixtures.makePNGData(width: 24, height: 24)
        let server = FileServer(files: [successURL.absoluteString: png])
        server.answer(nil, at: failureURL.absoluteString)

        let host = ProgrammaticMockHost()
        server.serve(host)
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
            server.requests.count == 2 && engine.imageLoader.cachedImage(from: successURL, for: session.pageURL) != nil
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
            maxPixels: 1024 * 1024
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

        let first = try registry.registerFont(data: fontData)
        #expect(!first.familyNames.isEmpty)
        #expect(!first.postScriptNames.isEmpty)
        #expect(registry.registeredFontCount == 1)
        #expect(registry.isRegistered(familyName: first.familyNames[0]))
        #expect(FileManager.default.fileExists(atPath: first.fileURL.path))

        // Identical bytes deduplicate without writing another file or incrementing count.
        let second = try registry.registerFont(data: fontData)
        #expect(second == first)
        #expect(registry.registeredFontCount == 1)

        registry.unregisterAll()
        #expect(registry.registeredFontCount == 0)
        #expect(registry.registeredFamilyNames.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: first.fileURL.path))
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
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Text>Page</Text>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let descriptor = FyreFontFaceDescriptor(family: "Embedded", sourceURL: URL(string: "data:font/ttf;base64,\(base64)"))
        let page = FyreFileUser.page(in: session.id, of: engine)
        let registry = engine.fontRegistry
        let loaded = try await registry.loadFile(for: FyreFontFacePayload(tabID: session.id, descriptor: descriptor), on: page)
        // The engine can have written the file anew.
        #expect(try loaded.font.postScriptNames == registry.registerFont(data: font).postScriptNames)
        await engine.shutdown()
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
            _ = try registry.registerFont(data: woff2Bytes)
        }
        #expect(throws: FyreFontRegistrationError.unsupportedFormat("WOFF")) {
            _ = try registry.registerFont(data: woffBytes)
        }

        let gotDiagnostics = await waitUntil {
            observed.filter { $0.code == "FYRE-FONT-002" }.count >= 2
        }
        #expect(gotDiagnostics == true)
    }

    @Test("CSS @font-face family/weight/italic alias matching, and surgical per-family @Observable invalidation")
    @MainActor
    func cssAliasMatchingAndReactiveObservation() throws {
        guard let regularData = Self.loadSystemFontSample(candidates: ["Georgia", "Baskerville", "TimesNewRomanPSMT"]),
              let boldData = Self.loadSystemFontSample(candidates: ["Georgia-Bold", "Arial-BoldMT", "CourierNewPS-BoldMT"]),
              let italicData = Self.loadSystemFontSample(candidates: ["Georgia-Italic", "Arial-ItalicMT", "CourierNewPS-ItalicMT"]) else {
            return
        }

        let registry = FyreFontRegistry()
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

        func register(_ data: Data, weight: FyreFontWeight, style: FyreFontStyle) throws -> FyreRegisteredFont {
            let font = try registry.registerFont(data: data)
            registry.bindAlias(for: FyreFontFaceDescriptor(family: "AlphaFamily", weight: weight, style: style), registered: font)
            return font
        }
        let regularRegistered = try register(regularData, weight: .regular, style: .normal)
        let boldRegistered = try register(boldData, weight: .bold, style: .normal)
        let italicRegistered = try register(italicData, weight: .regular, style: .italic)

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
    }

    @Test("Host emitFontFace, declarative <FontFace> VML element, and Typography showcase remote font buttons work end-to-end")
    @MainActor
    func hostEmitFontFaceAndDeclarativeFontFaceElementWorkEndToEnd() async throws {
        guard let sampleData = Self.loadSystemFontSample(candidates: ["Georgia", "Arial", "CourierNewPSMT"]) else {
            return
        }

        let server = FileServer(files: ["https://cdn.fyre.local/vml-element.ttf": sampleData])
        let host = LocalVMLMockHost()
        server.serve(host)
        let engine = FyreEngine(host: host)

        // 1. Declarative <FontFace> VML element triggers remote load and reactive swap on <Text>.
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
                session.pageFiles.fonts?.resolveCustomFont(family: "DeclarativeWebFont").matchedAlias == true
            }
            #expect(elementLoaded == true)
            #expect(server.requests == ["https://cdn.fyre.local/vml-element.ttf"])
            #expect(session.debugDiagnostics.isEmpty)
        }
        #endif

        // 2. The host can also send the file itself (Crane delivery path).
        host.emitFontFace(
            FyreFontFacePayload(
                tabID: session.id,
                descriptor: FyreFontFaceDescriptor(family: "CranePushedFont", weight: .bold, style: .normal),
                data: sampleData
            )
        )
        let pushedRegistered = await waitUntil {
            session.pageFiles.fonts?.resolveCustomFont(family: "CranePushedFont", weight: .bold).matchedAlias == true
        }
        #expect(pushedRegistered == true)

        await engine.shutdown()

        #if !os(tvOS)
        // 3. Showcase Typography remote font buttons work end-to-end with zero diagnostics.
        let controller = ShowcaseController()
        controller.selectedRoute = .typography
        await controller.ensureStartedAndOpenActive()
        let typoSession = try #require(controller.sessionsByRoute[.typography])
        let root = try #require(controller.host.currentRoot(for: typoSession.id))
        let loadBtn = try #require(ShowcaseFixtures.findElement(withElementID: "btn-font-load-editorial", in: root))
        typoSession.activate(loadBtn.id)

        #expect(await waitUntil {
            typoSession.pageFiles.fonts?.resolveCustomFont(family: "FyreEditorial").matchedAlias == true
        })
        #expect(typoSession.debugDiagnostics.isEmpty)
        await controller.shutdown()
        #endif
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
        let names = ["head", "body", "absolute", "new"]
        let server = FileServer(files: Dictionary(uniqueKeysWithValues: names.map { ("https://app.example/shop/\($0).ttf", bytes) }))
        server.answer(.file(Data(), status: 404), at: "https://app.example/shop/missing.ttf")
        let host = LocalVMLMockHost()
        server.serve(host)
        host.registerRoute("/", vml: "<Text>Start</Text>")
        let page = """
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
                    <FontFace family="Forbidden" src="https://cdn.example/brand.ttf" />
                </VStack>
            </body>
        </vml>
        """
        host.registerDynamicRoute("/shop/orders") { _ in
            FyreRouteResponse(headers: ["Content-Security-Policy": "font-src 'self'"], body: Data(page.utf8))
        }
        let events = FontEvents(of: host)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        session.navigate(to: try #require(URL(string: "https://app.example/shop/orders")))

        var expected = [
            "error Forbidden", "error Missing", "error Refused", "error Refused in head", "load Absolute", "load Body", "load Head",
        ]
        #expect(await waitUntil { events.all.count >= expected.count })
        #expect(events.all == expected)
        #expect(!server.requests.contains("https://cdn.example/brand.ttf"))

        // An attribute that has nothing to do with the font changes nothing, and neither does a full copy of the page.
        let root = try #require(session.store.root)
        let body = try #require(host.currentRoot(for: session.id))
        let missing = try #require(ShowcaseFixtures.findElement(withElementID: "missing", in: body))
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
    }

    @Test("The engine alone says which font a <FontFace> gets, and none is an error")
    @MainActor
    func fontsOfTheEngine() async throws {
        let bytes = try #require(Self.loadSystemFontSample(candidates: ["Georgia", "Arial", "CourierNewPSMT"]))
        let address = try #require(URL(string: "https://cdn.example/brand.ttf"))
        let server = FileServer(files: [address.absoluteString: bytes])
        let host = ProgrammaticMockHost()
        server.serve(host)
        let engine = FyreEngine(host: host)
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
        #expect(server.requests == [address.absoluteString])
        await engine.shutdown()
    }

    @Test("A damaged font counts as one that is not there, and the developer hears of it")
    @MainActor
    func damagedFont() async throws {
        var reports: [FyreDiagnosticEvent] = []
        let observer = FyreDiagnostics.addObserver { reports.append($0) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let font = try #require(Self.loadSystemFontSample(candidates: ["Georgia", "Arial", "CourierNewPSMT"]))
        let server = FileServer(files: ["https://app.example/half.ttf": Data(font.prefix(font.count / 2))])
        let host = LocalVMLMockHost()
        server.serve(host)
        host.registerRoute("/", vml: #"<VStack><FontFace family="Half" src="/half.ttf" /></VStack>"#)
        let events = FontEvents(of: host)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))

        #expect(await waitUntil { !events.all.isEmpty })
        #expect(events.all == ["error Half"])
        #expect(engine.fontRegistry.registeredFontCount == 0)
        #expect(await waitUntil { reports.contains { $0.code == "FYRE-FONT-001" && $0.message.contains("half.ttf") } }, "\(reports)")
        await engine.closeTab(session)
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

    @Test("A server that other computers could reach does not start, and the developer hears why", arguments: [
        "0.0.0.0", "::", "app.example",
    ])
    @MainActor
    func reachableDevTools(address: String) async throws {
        var reports: [FyreDiagnosticEvent] = []
        let observer = FyreDiagnostics.addObserver { reports.append($0) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let options = FyreDevToolsOptions(host: address, enableMCP: true)
        let engine = FyreEngine(host: LocalVMLMockHost())
        engine.devToolsOptions = options

        try await engine.start()
        #expect(engine.isStarted)
        #expect(engine.activeDevToolsInfo == nil)
        await #expect(throws: (any Error).self) { try await engine.startDevTools(options) }
        #expect(engine.activeDevToolsInfo == nil)

        #expect(reports.map(\.code) == ["FYRE-DEVTOOLS-001", "FYRE-DEVTOOLS-001"])
        #expect(reports.allSatisfy { $0.message.contains(address) && $0.hint?.contains("127.0.0.1") == true }, "\(reports)")
        await engine.shutdown()
    }

    #if os(macOS)
    @Test("The developer sees where an agent finds the app, and its token")
    @MainActor
    func addressAndTokenForAgents() async throws {
        let info = FyreDevToolsInfo(
            inspectorURL: URL(string: "ws://127.0.0.1:9222/devtools/page/1"),
            mcpURL: URL(string: "http://127.0.0.1:9223/mcp"),
            bearerToken: String(repeating: "0123456789abcdef", count: 4),
            port: 9222
        )
        let window = HostedWindow(FyreDevToolsStatusRow(info: info), size: CGSize(width: 400, height: 100))
        defer { window.close() }
        var texts: [String] { window.accessibilityElements.flatMap(\.all).compactMap { $0.value ?? $0.label } }
        #expect(await waitUntil {
            texts == [
                "ws://127.0.0.1:9222/devtools/page/1", "http://127.0.0.1:9223/mcp", "Authorization: Bearer \(info.bearerToken)",
            ]
        }, "\(texts)")
    }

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
