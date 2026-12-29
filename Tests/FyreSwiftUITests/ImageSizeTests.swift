#if !os(watchOS)
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// How many pixels of an image the client keeps in memory. All of them would be 46 MB for a photo with 12 megapixels.
@MainActor
@Suite("Sizes of images", .oneAtATime)
struct ImageSizeTests {
    private nonisolated static let small = "resizable().frame(width: 72, height: 54)"
    private nonisolated static let large = "resizable().frame(width: 288, height: 216)"

    #if os(macOS)
    /// The wide ones would take 480 MB as thumbnails, because Core Animation copies those on a Mac.
    private nonisolated static let views = [(small, 72, 100), ("resizable().scaledToFit()", 390, 300)]
    #else
    private nonisolated static let views = [(small, 72, 100)]
    #endif

    @Test("40 photos with 12 megapixels do not take much memory", arguments: views)
    func manyPhotos(style: String, width: Int, limit: Int) async throws {
        let photo = try photoFile(width: 4032, height: 3024)
        let names = (1...40).map { "\($0).jpg" }
        let images = names.map { "<AsyncImage url='\($0)' style='\(style)'/>" }.joined()
        let before = memoryFootprint()
        let app = try await PhotoApp(
            "<ScrollView><VStack>\(images)</VStack></ScrollView>", photos: Dictionary(uniqueKeysWithValues: names.map { ($0, photo) })
        )
        #expect(await waitUntil { names.allSatisfy { app.image($0) != nil } && app.engine.imageLoader.inFlightRequestCount == 0 })
        _ = app.window.draw()
        let memory = (memoryFootprint() - before) >> 20
        #expect(memory < limit, "\(memory) MB")
        let widths = Set(names.compactMap { app.image($0)?.pixelWidth })
        #expect(widths.allSatisfy { $0 >= width * Int(app.pixelsPerPoint) && $0 < 4032 }, "\(widths) pixels in a row")
        await app.close()
    }

    @Test("The first image that a view shows already has a pixel for each one of the view", arguments: [
        "<ScrollView><AsyncImage url='photo.jpg' style='resizable().scaledToFit()'/></ScrollView>",
        "<AsyncImage url='photo.jpg' style='resizable().scaledToFill().frame(width: 400, height: 90).clipped()'/>",
        "<VStack><AsyncImage url='photo.jpg'><Loading template='phase.empty'/><AsyncImage image='true' template='phase.success' style='resizable()'/></AsyncImage></VStack>",
    ])
    func firstImage(page: String) async throws {
        let app = try await PhotoApp(page, photos: ["photo.jpg": photoFile(width: 4032, height: 3024)])
        #expect(await waitUntil { app.image("photo.jpg") != nil })
        let width = try #require(app.image("photo.jpg")).pixelWidth
        #expect(width >= Int(390 * app.pixelsPerPoint) && width < 4032, "\(width) pixels in a row")
        await app.close()
    }

    /// Until the photo is there, the view only knows that it is 400 points wide. The spinner is square, but the photo is not.
    @Test("The first image does not have more pixels than its view needs, whatever shape the photo has", arguments: [
        "<ScrollView><AsyncImage url='photo.png' style='resizable().scaledToFit()'/></ScrollView>",
        "<AsyncImage url='photo.png' style='resizable().scaledToFill().frame(width: 400, height: 90).clipped()'/>",
    ], [(4, 3), (3, 4)])
    func shapeOfPhoto(page: String, shape: (width: Int, height: Int)) async throws {
        // With 1.6 pixels for each one of the view, the client can halve their number once.
        let width = Int(400 * PhotoApp.neededPerPoint * 1.6 * 2.squareRoot())
        let app = try await PhotoApp(page, photos: [
            "photo.png": photoFile(width: width, height: width * shape.height / shape.width, type: .png),
        ])
        #expect(await waitUntil { app.image("photo.png") != nil })
        let first = try #require(app.image("photo.png")).pixelWidth
        #expect(CGFloat(first) >= 400 * PhotoApp.neededPerPoint && first < width, "\(first) of \(width) pixels in a row")
        await app.close()
    }

    @Test("When a view gets larger, its image gets more pixels, and the server does not hear of it", arguments: [
        large, "\(small).scaleEffect(4)",
    ])
    func growingView(style: String) async throws {
        let app = try await PhotoApp(
            "<VStack><AsyncImage id='photo' url='photo.jpg' style='\(Self.small)'><Loading template='phase.empty'/></AsyncImage></VStack>",
            photos: ["photo.jpg": photoFile(width: 2016, height: 1512)]
        )
        #expect(await waitUntil { app.image("photo.jpg") != nil })
        let first = try #require(app.image("photo.jpg")?.pixelWidth)
        #expect(first < 512)

        app.setStyle(style)
        let needed = Int(288 * app.pixelsPerPoint)
        #expect(await waitUntil { app.image("photo.jpg")?.pixelWidth ?? 0 >= needed })
        #expect(app.server.requests.count == 1)
        #expect(app.loadings == 1)

        // It keeps them, because the view could get larger again.
        let grown = app.image("photo.jpg")?.cgImage
        app.setStyle(Self.small)
        app.setStyle("\(Self.small).border(.red)")
        #expect(await waitUntil { app.style == "\(Self.small).border(.red)" })
        app.window.layout()
        #expect(app.image("photo.jpg")?.cgImage === grown)
        await app.close()
    }

    @Test("A view that is small gets an image of its own, after a large view has shown the same photo")
    func smallViewAfterLargeOne() async throws {
        let app = try await PhotoApp(
            "<VStack><AsyncImage url='photo.jpg' style='\(Self.large)'/></VStack>",
            photos: ["photo.jpg": photoFile(width: 2016, height: 1512)],
            maxEntries: 0
        )
        let needed = Int(288 * app.pixelsPerPoint)
        #expect(await waitUntil { app.image("photo.jpg")?.pixelWidth ?? 0 >= needed })
        weak let large = app.image("photo.jpg")?.cgImage
        #expect(large != nil)
        // At the same place, the view would stay, and keep its image as one does that gets smaller.
        app.replacePage(with: "<HStack><AsyncImage url='photo.jpg' style='\(Self.small)'/></HStack>")
        #expect(await app.waitWhileDrawing { app.image("photo.jpg").map { $0.pixelWidth < needed } == true })
        #expect(large == nil)
        #expect(app.server.requests.count == 2)
        await app.close()
    }

    @Test("A small view that reuses a large photo from the page before gives up the large image once its own is ready")
    func smallViewReusingLargeFile() async throws {
        let app = try await PhotoApp(
            "<VStack><AsyncImage url='photo.jpg' style='\(Self.large)'/></VStack>",
            photos: ["photo.jpg": photoFile(width: 2016, height: 1512)],
            maxEntries: 0
        )
        let needed = Int(288 * app.pixelsPerPoint)
        #expect(await waitUntil { app.image("photo.jpg")?.pixelWidth ?? 0 >= needed })
        var kept: FyreDecodedImage? = app.image("photo.jpg")
        weak let large = kept?.cgImage
        weak let file = kept?.file
        #expect(large != nil)
        // Hold the file across the page change so the small view starts with the large image and scales down in place.
        app.replacePage(with: "<HStack><AsyncImage url='photo.jpg' style='\(Self.small)'/></HStack>")
        #expect(await app.waitWhileDrawing { app.server.requests.count == 2 && app.engine.imageLoader.inFlightRequestCount == 0 })
        kept = nil
        #expect(await app.waitWhileDrawing { app.image("photo.jpg").map { $0.pixelWidth < needed } == true })
        #expect(app.image("photo.jpg")?.file === file)
        #expect(large == nil)
        await app.close()
    }

    @Test("When memory is short, a covered page gives up its photos, and it has them again when the user comes back")
    func coveredPage() async throws {
        let app = try await PhotoApp(
            "<NavigationStack><VStack><AsyncImage url='photo.jpg' style='\(Self.large)'/></VStack></NavigationStack>",
            next: "<NavigationStack><Text>Next</Text></NavigationStack>",
            photos: ["photo.jpg": photoFile(width: 2016, height: 1512)]
        )
        #expect(await waitUntil { app.image("photo.jpg")?.pixelWidth ?? 0 >= Int(288 * app.pixelsPerPoint) })
        weak let photo = app.image("photo.jpg")?.cgImage
        app.session.navigate(to: app.nextPage, presentationHint: .push)
        #expect(await waitUntil { app.session.navigation.coveredPageCount == 1 && app.session.pageURL == app.nextPage })
        #expect(photo != nil)
        app.engine.handleMemoryPressure(.critical)
        #expect(app.session.navigation.coveredPageCount == 0)
        #if os(macOS)
        // On all other systems, SwiftUI does not touch a covered page until the user comes back.
        #expect(await waitUntil { photo == nil })
        #endif

        app.session.goBack()
        #expect(await waitUntil { app.image("photo.jpg")?.pixelWidth ?? 0 >= Int(288 * app.pixelsPerPoint) })
        await app.close()
    }

    @Test("An image has all of its pixels from the start, if the page does not stretch all of it to the size of a view", arguments: [
        "frame(width: 50, height: 50)", "resizable(resizingMode: .tile)", "resizable(capInsets: EdgeInsets(top: 9, leading: 9, bottom: 9, trailing: 9))",
        "resizable().interpolation(.none).frame(width: 50, height: 50)", "resizable().modifierOfApp().frame(width: 50, height: 50)",
    ], [false, true])
    func imageInItsOwnSize(style: String, isInTemplate: Bool) async throws {
        let image = isInTemplate
            ? "<AsyncImage url='photo.jpg'><AsyncImage image='true' template='phase.success' style='\(style)'/></AsyncImage>"
            : "<AsyncImage url='photo.jpg' style='\(style)'/>"
        let app = try await PhotoApp("<VStack>\(image)</VStack>", photos: ["photo.jpg": photoFile(width: 1200, height: 900)])
        #expect(await waitUntil { app.image("photo.jpg") != nil })
        #expect(app.image("photo.jpg")?.pixelWidth == 1200)
        await app.close()
    }

    @Test("A photo with more pixels than the client decodes looks as in SwiftUI", arguments: [(8064, 6048), (16_000, 3800)])
    func hugePhoto(width: Int, height: Int) async throws {
        let file = try photoFile(width: width, height: height)
        let source = try #require(CGImageSourceCreateWithData(file as CFData, nil))
        let photo = SwiftUI.Image(decorative: try #require(CGImageSourceCreateImageAtIndex(source, 0, nil)), scale: 1)
        for style in ["resizable().scaledToFit()", "resizable().scaledToFill().frame(width: 200, height: 100).clipped()", "frame(width: 100, height: 100).clipped()"] {
            let app = try await PhotoApp("<AsyncImage url='photo.jpg' style='\(style)'/>", photos: ["photo.jpg": file])
            #expect(await waitUntil { app.image("photo.jpg") != nil })
            let pixels = (app.image("photo.jpg")?.pixelWidth ?? 0) * (app.image("photo.jpg")?.pixelHeight ?? 0)
            #expect(pixels <= 4096 * 4096)
            await expectMatch(FyreView(session: app.session)) {
                switch style {
                case "resizable().scaledToFit()": photo.resizable().scaledToFit()
                case "frame(width: 100, height: 100).clipped()": photo.frame(width: 100, height: 100).clipped()
                default: photo.resizable().scaledToFill().frame(width: 200, height: 100).clipped()
                }
            }
            await app.close()
        }
    }

    /// SwiftUI gets a tile wrong if it has to turn the image itself.
    @Test("A photo from a camera that was turned stands upright", arguments: [3, 6], ["resizable().scaledToFit()", "resizable(resizingMode: .tile)"])
    func turnedPhoto(orientation: Int, style: String) async throws {
        let file = try photoFile(width: 1600, height: 1200, orientation: orientation)
        let app = try await PhotoApp("<AsyncImage url='photo.jpg' style='\(style)'/>", photos: ["photo.jpg": file])
        let source = try #require(CGImageSourceCreateWithData(file as CFData, nil))
        let photo = SwiftUI.Image(decorative: try #require(CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600,
        ] as CFDictionary)), scale: 1)
        await expectMatch(FyreView(session: app.session)) {
            if style.contains("tile") { photo.resizable(resizingMode: .tile) } else { photo.resizable().scaledToFit() }
        }
        await app.close()
    }

    /// The photo has an odd size, so no smaller image can have exactly its shape.
    @Test("A page with fewer pixels of a photo looks like SwiftUI with all of them", arguments: [
        "resizable().scaledToFit().border(.red)", "resizable().scaledToFill().frame(width: 200, height: 40).clipped()",
        "resizable().frame(width: 100, height: 200)", "resizable().interpolation(.high).scaledToFit()",
        "resizable().scaledToFit().clipShape(.circle)", "renderingMode(.template).resizable().scaledToFit().foregroundStyle(.red)",
        "resizable(resizingMode: .tile)", "frame(width: 100, height: 100).clipped()",
    ])
    func looksTheSame(style: String) async throws {
        let file = try photoFile(width: 2561, height: 1707)
        let app = try await PhotoApp("<AsyncImage url='photo.jpg' style='\(style)'/>", photos: ["photo.jpg": file])
        let source = try #require(CGImageSourceCreateWithData(file as CFData, nil))
        let photo = SwiftUI.Image(decorative: try #require(CGImageSourceCreateImageAtIndex(source, 0, nil)), scale: 1)
        await expectMatch(FyreView(session: app.session)) {
            switch style {
            case "resizable().scaledToFit().border(.red)": photo.resizable().scaledToFit().border(.red)
            case "resizable().scaledToFill().frame(width: 200, height: 40).clipped()":
                photo.resizable().scaledToFill().frame(width: 200, height: 40).clipped()
            case "resizable().frame(width: 100, height: 200)": photo.resizable().frame(width: 100, height: 200)
            case "resizable().interpolation(.high).scaledToFit()": photo.resizable().interpolation(.high).scaledToFit()
            case "resizable().scaledToFit().clipShape(.circle)": photo.resizable().scaledToFit().clipShape(.circle)
            case "resizable(resizingMode: .tile)": photo.resizable(resizingMode: .tile)
            case "frame(width: 100, height: 100).clipped()": photo.frame(width: 100, height: 100).clipped()
            default: photo.renderingMode(.template).resizable().scaledToFit().foregroundStyle(.red)
            }
        }
        await app.close()
    }
}

/// A page with photos from a server that is the test.
@MainActor
private final class PhotoApp {
    private static let origin = "https://app.example/"

    let server: FileServer
    let engine: FyreEngine
    let session: FyreTabSession
    let window: HostedWindow<FyreView>
    private let host = LocalVMLMockHost()
    private let loading = Loading()

    @MainActor
    private final class Loading { var count = 0 }

    /// How many times the page has shown something in place of a photo.
    var loadings: Int { loading.count }

    /// How many pixels of the screen there are for each point. On a Vision Pro, people can come close to a window.
    static var neededPerPoint: CGFloat {
        #if os(macOS)
        2
        #elseif os(visionOS)
        2 * sceneOfApp.traitCollection.displayScale
        #else
        sceneOfApp.traitCollection.displayScale
        #endif
    }

    #if os(macOS)
    let pixelsPerPoint: CGFloat = 2
    #else
    var pixelsPerPoint: CGFloat { window.window.traitCollection.displayScale }
    #endif

    let nextPage = URL(string: origin + "next")!

    /// `maxEntries` is for how many images the loader has room.
    init(_ page: String, next: String = "", photos: [String: Data], maxEntries: Int = 64) async throws {
        host.registerRoute("/", vml: page)
        host.registerRoute("/next", vml: next)
        server = FileServer(files: Dictionary(uniqueKeysWithValues: photos.map { (Self.origin + $0, $1) }))
        var configuration = FyreImageLoaderConfiguration.default
        configuration.maxEntries = maxEntries
        let registry = FyreElementRegistry.standard()
        registry.registerView("Loading") { [loading] _ in SwiftUI.Color.gray.onAppear { loading.count += 1 } }
        registry.registerImageModifier("modifierOfApp") { _ in { $0.renderingMode(.original) } }
        server.serve(host)
        engine = FyreEngine(host: host, registry: registry, imageLoader: FyreImageLoader(configuration: configuration))
        session = try await engine.openTab(url: URL(string: Self.origin))
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 300))
    }

    /// The image with the most pixels that the page has of a photo.
    func image(_ name: String) -> FyreDecodedImage? {
        engine.imageLoader.cachedImage(from: URL(string: Self.origin + name)!, for: session.pageURL)
    }

    private var photo: FyreNode? { session.store.root?.children.first?.children.first }
    var style: String? { photo?.attributeValue(for: "style") }

    func setStyle(_ style: String) {
        guard let photo else { return }
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: photo.id, name: "style", value: style)])
    }

    func replacePage(with page: String) {
        host.loadVML(page, into: session.id, url: nextPage, presentationHint: .replace)
    }

    /// On an Apple TV, SwiftUI keeps a view that is gone until the next frame, and nothing else asks for one here.
    func waitWhileDrawing(until condition: @MainActor () -> Bool) async -> Bool {
        await waitUntil {
            _ = window.draw()
            return condition()
        }
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}

/// A photo with soft shapes. Core Graphics and ImageIO do not draw a hard edge in the same way.
func photoFile(width: Int, height: Int, orientation: Int = 1, type: UTType = .jpeg) throws -> Data {
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ))
    let sky = [CGColor(red: 1, green: 0.8, blue: 0.2, alpha: 1), CGColor(red: 0.1, green: 0.2, blue: 0.7, alpha: 1)] as CFArray
    let gradient = try #require(CGGradient(colorsSpace: nil, colors: sky, locations: nil))
    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
    let sun = [CGColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1), CGColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 0)] as CFArray
    let center = CGPoint(x: width / 4, y: 2 * height / 3)
    context.drawRadialGradient(
        try #require(CGGradient(colorsSpace: nil, colors: sun, locations: nil)),
        startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(height) / 4, options: []
    )
    let file = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(file, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try #require(context.makeImage()), [kCGImagePropertyOrientation: orientation] as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
    return file as Data
}
#endif
