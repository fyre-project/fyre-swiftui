#if !os(watchOS)
import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Which images a page shows, and when it asks the server for them.
@MainActor
@Suite("Images of a page", .oneAtATime)
struct PageImagesTests {
    private static let logo = "https://app.example/logo.png"
    private static let other = "https://app.example/other.png"

    enum Change: CaseIterable {
        case reload, push, pageInPlace
    }

    @Test("A page shows an image of the last page at once, asks for it once, and shows a new one everywhere", arguments: Change.allCases)
    func changedImage(change: Change) async throws {
        let app = try await ImageApp(files: [Self.logo: imageFile(width: 100)])
        #expect(await waitUntil { app.widths == ["a": 100, "b": 100] })

        app.server.hold(Self.logo)
        app.show(change)
        #expect(await waitUntil { app.server.requests == [Self.logo, Self.logo] })
        #expect(app.widths == ["a": 100, "b": 100])
        app.server.deliver(imageFile(width: 200), at: Self.logo)
        #expect(await waitUntil { app.widths == ["a": 200, "b": 200] })

        // The page has asked for this one already.
        app.add("logo.png", name: "c")
        app.add("other.png")
        #expect(await waitUntil { app.server.requests.last == Self.other })
        #expect(await waitUntil { app.widths["c"] == 200 })
        #expect(app.server.requests == [Self.logo, Self.logo, Self.other])
        #expect(app.shownWidths.isSubset(of: [100, 200]))
        await app.close()
    }

    /// A photo of 3 MB can take 50 MB in memory. So on a page with several of them, the loader only has room for one.
    @Test("A page shows all images of the last page at once, also if the loader only has room for one of them")
    func manyImages() async throws {
        let files = [Self.logo: imageFile(width: 100), Self.other: imageFile(width: 200)]
        let app = try await ImageApp(files: files, images: ["logo.png", "other.png"], maxEntries: 1)
        #expect(await waitUntil { app.widths == ["a": 100, "b": 200] })
        for address in files.keys { app.server.hold(address) }
        app.show(.push)
        #expect(await waitUntil { app.server.requests.count == 4 })
        #expect(app.widths == ["a": 100, "b": 200])
        for (address, file) in files { app.server.deliver(file, at: address) }
        #expect(await waitUntil { app.loader.inFlightRequestCount == 0 })
        #expect(app.shownWidths == [100, 200])
        await app.close()
    }

    @Test("After a reload, an image that is in the address itself is still there, also if the loader has no room for it")
    func imageInAddress() async throws {
        let address = "data:image/png;base64,\(imageFile(width: 100).base64EncodedString())"
        let app = try await ImageApp(files: [:], images: [address, address], maxEntries: 0)
        #expect(await waitUntil { app.widths == ["a": 100, "b": 100] })
        let start = app.session.pageFiles.start
        app.show(.reload)
        #expect(await waitUntil { app.session.pageFiles.start != start })
        app.add("other.png")
        #expect(await waitUntil { app.server.requests == [Self.other] })
        #expect(app.shownWidths.isSubset(of: [100]))
        await app.close()
    }

    @Test("An image that has not changed is not decoded again")
    func sameImage() async throws {
        let app = try await ImageApp(files: [Self.logo: imageFile(width: 100)])
        #expect(await waitUntil { app.widths == ["a": 100, "b": 100] })
        let image = try #require(app.cachedImage(Self.logo))
        for count in 2...3 {
            app.show(.reload)
            #expect(await waitUntil { app.server.requests.count == count && app.loader.inFlightRequestCount == 0 })
            #expect(app.cachedImage(Self.logo) === image)
        }
        #expect(app.shownWidths.isSubset(of: [100]))
        await app.close()
    }

    @Test("If the server does not answer, the page keeps the image, and only the next page asks again")
    func noAnswer() async throws {
        let app = try await ImageApp(files: [Self.logo: imageFile(width: 100)])
        #expect(await waitUntil { app.widths == ["a": 100, "b": 100] })
        app.server.answer(nil, at: Self.logo)
        for count in 1...2 {
            app.show(.reload)
            #expect(await waitUntil { app.server.requests.count == 2 * count && app.loader.inFlightRequestCount == 0 })
            app.add("logo.png", name: "c")
            app.add("other.png")
            #expect(await waitUntil { app.server.requests.last == Self.other })
            #expect(await waitUntil { app.widths["c"] == 100 })
            #expect(app.server.requests.count == 2 * count + 1)
        }
        #expect(app.shownWidths.isSubset(of: [100]))
        await app.close()
    }

    /// Such as the picture of a user who has logged out.
    @Test("An image that is gone from the server goes from the page, too", arguments: [
        FyreRouteResponse.file(Data(), status: 404), .file(Data("<html>".utf8), status: 404), .file(Data("<html>".utf8)),
    ])
    func missingImage(answer: FyreRouteResponse) async throws {
        let app = try await ImageApp(files: [Self.logo: imageFile(width: 100)])
        #expect(await waitUntil { app.widths == ["a": 100, "b": 100] })
        app.server.answer(answer, at: Self.logo)
        app.show(.reload)
        #expect(await waitUntil { app.widths == ["a": 300, "b": 300] })
        #expect(app.cachedImage(Self.logo) == nil)
        await app.close()
    }

    @Test("A page loses an image of the page before that its own server forbids, and nobody asks for that image", arguments: Change.allCases)
    func forbiddenImage(change: Change) async throws {
        let photo = "https://cdn.example/photo.png"
        let files = [Self.logo: imageFile(width: 100), photo: imageFile(width: 200)]
        let app = try await ImageApp(files: files, images: ["logo.png", photo])
        #expect(await waitUntil { app.widths == ["a": 100, "b": 200] })
        app.policy = "img-src 'self'"
        app.show(change)
        #expect(await waitUntil { app.widths == ["a": 100, "b": 300] })
        #expect(app.server.requests.filter { $0 == photo }.count == 1)
        #expect(app.session.debugDiagnostics.count { $0.message.contains(photo) && $0.message.contains("img-src") } == 1)
        await app.close()
    }

    @Test("An image that is in the address itself follows the rules of the page, too", arguments: [
        ("img-src 'self'", 300), ("img-src data:", 100),
    ] as [(String, CGFloat)])
    func imageInAddressWithRule(policy: String, width: CGFloat) async throws {
        let address = "data:image/png;base64,\(imageFile(width: 100).base64EncodedString())"
        let app = try await ImageApp(files: [:], images: [address, address], policy: policy)
        #expect(await waitUntil { app.widths == ["a": width, "b": width] })
        await app.close()
    }

    @Test("As in a browser, an image counts whatever the status is")
    func imageWithStatus() async throws {
        let app = try await ImageApp(files: [:])
        app.server.answer(.file(imageFile(width: 100), status: 404), at: Self.logo)
        #expect(await waitUntil { app.widths == ["a": 100, "b": 100] })
        await app.close()
    }

    @Test("A page that the user comes back to still has its images, and asks for none")
    func pageBefore() async throws {
        let app = try await ImageApp(files: [Self.logo: imageFile(width: 100)])
        #expect(await waitUntil { app.widths == ["a": 100, "b": 100] })
        app.show(.push)
        #expect(await waitUntil { app.server.requests.count == 2 && app.loader.inFlightRequestCount == 0 })
        app.loader.clearCache()
        app.session.goBack()
        #expect(await waitUntil { app.session.navigation.activeURL?.path() == "/first" && app.session.pageURL?.path() == "/first" })
        app.add("other.png")
        #expect(await waitUntil { app.server.requests.last == Self.other })
        #expect(app.server.requests == [Self.logo, Self.logo, Self.other])
        #expect(app.shownWidths.isSubset(of: [100]))
        await app.close()
    }
}

/// An app whose two pages show the same images. The test is the server.
@MainActor
private final class ImageApp {
    @MainActor
    private final class Record {
        var widths: [String: CGFloat] = [:]
        var shownWidths: Set<CGFloat> = []
    }

    private final class Pages: Sendable {
        let policy = Mutex("")
    }

    let server: FileServer
    let session: FyreTabSession
    var loader: FyreImageLoader { engine.imageLoader }
    private let engine: FyreEngine
    private let host = LocalVMLMockHost()
    private let window: HostedWindow<FyreView>
    private let record = Record()
    private let pages = Pages()

    /// The `Content-Security-Policy` of the pages that open from now on.
    var policy: String {
        get { pages.policy.withLock(\.self) }
        set { pages.policy.withLock { $0 = newValue } }
    }

    /// How wide each image is now, by its name. One that cannot be shown is 300 points wide.
    var widths: [String: CGFloat] { record.widths }

    /// How wide the images of this page have been. While one loads, it is as wide as the control that turns.
    var shownWidths: Set<CGFloat> { record.shownWidths }

    /// `images` are those on each of the two pages, and `maxEntries` is how many of them the loader has room for.
    init(
        files: [String: Data], images: [String] = ["logo.png", "logo.png"], maxEntries: Int = 64, policy: String = ""
    ) async throws {
        let images = zip(["a", "b"], images).map { name, address in
            """
            <AsyncImage name="\(name)" src="\(address)">
                <Text template="phase.failure" style="frame(width: 300)">Gone</Text>
            </AsyncImage>
            """
        }
        let vml = "<NavigationStack><VStack>\(images.joined())</VStack></NavigationStack>"
        for page in ["first", "second"] {
            host.registerDynamicRoute("/\(page)") { [pages] _ in
                FyreRouteResponse(headers: ["Content-Security-Policy": pages.policy.withLock(\.self)], body: Data(vml.utf8))
            }
        }
        let standard = FyreElementRegistry.standard()
        let registry = FyreElementRegistry.standard()
        registry.registerView("AsyncImage", descriptor: standard.elementDescriptor(for: "AsyncImage")) { [record] node in
            standard.renderView(for: node).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                guard let name = node.attributeValue(for: "name") else { return }
                record.widths[name] = width
                record.shownWidths.insert(width)
            }
        }
        server = FileServer(files: files)
        var configuration = FyreImageLoaderConfiguration.default
        configuration.maxEntries = maxEntries
        server.serve(host)
        engine = FyreEngine(host: host, registry: registry, imageLoader: FyreImageLoader(configuration: configuration))
        pages.policy.withLock { $0 = policy }
        session = try await engine.openTab(url: URL(string: "https://app.example/first")!)
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 300))
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    func show(_ change: PageImagesTests.Change) {
        record.shownWidths = []
        switch change {
        case .reload: session.reload()
        case .push: session.navigate(to: URL(string: "https://app.example/second")!, presentationHint: .push)
        case .pageInPlace: session.navigate(to: URL(string: "https://app.example/second")!)
        }
    }

    /// Adds an image to the page. Without a `name`, nobody looks at it.
    func add(_ address: String, name: String? = nil) {
        guard let stack = session.store.navigationContainers.first?.children.first,
              let id = host.allocateNodeID(in: session.id) else { return }
        let attributes = ["src": address, "name": name].compactMapValues(\.self)
        let image = FyreSubtreeNode(id: id, kind: .element, tagName: "AsyncImage", attributes: attributes)
        host.emitOps(tabID: session.id, ops: [.insertSubtree(parentID: stack.id, previousSiblingID: nil, node: image)])
    }

    func cachedImage(_ address: String) -> CGImage? {
        loader.cachedImage(from: URL(string: address)!, for: session.pageURL)?.cgImage
    }
}
#endif
