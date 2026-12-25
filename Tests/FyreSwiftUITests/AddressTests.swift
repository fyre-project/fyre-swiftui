import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// How the client reads the addresses that a page gives. `FyreTCKTests` checks more of them.
@Suite("Addresses in a page", .oneAtATime)
@MainActor
struct AddressTests {
    nonisolated static let page = URL(string: "https://app.example/shop/orders?page=2#top")!

    @Test("An address is read like in a browser", arguments: [
        ("detail", "https://app.example/shop/detail"),
        ("./a/./b/", "https://app.example/shop/a/b/"),
        ("..", "https://app.example/"),
        ("a/%2E.", "https://app.example/shop/"),
        ("//cdn.example", "https://cdn.example/"),
        ("https:help", "https://app.example/shop/help"),
        ("https:/help", "https://app.example/help"),
        ("https:\\/cdn.example/a//b", "https://cdn.example/a//b"),
        ("?page=3", "https://app.example/shop/orders?page=3"),
        ("#end", "https://app.example/shop/orders?page=2#end"),
        ("#a#b", "https://app.example/shop/orders?page=2#a%23b"),
        ("compare/v1...v2?ids[]=5&t=12:30", "https://app.example/shop/compare/v1...v2?ids%5B%5D=5&t=12:30"),
        ("/a b%0Ac%zz", "https://app.example/a%20b%0Ac%25zz"),
        ("1:javascript", "https://app.example/shop/1:javascript"),
        ("https://CDN.example.:8443/", "https://cdn.example.:8443/"),
        ("https://BÜCHER.example/ä", "https://xn--bcher-kva.example/%C3%A4"),
        ("https://%63dn.example/", "https://cdn.example/"),
        ("https://cdn.example?a@b.example", "https://cdn.example/?a@b.example"),
        ("https://[2001:DB8::0:1]:443/", "https://[2001:db8::1]/"),
        ("https://0x5DB8D822/", "https://93.184.216.34/"),
        ("https://0x5D.0270.55330", "https://93.184.216.34/"),
        ("https://@cdn.example/", "https://cdn.example/"),
    ])
    func reads(address: String, expected: String) {
        for context in [FyreNode.FyreURLContext.navigation, .link, .share, .image, .font, .video] {
            let url = FyreNode.sanitizedURL(from: address, relativeTo: Self.page, context: context)
            #expect(url?.absoluteString == expected, "\(context)")
        }
    }

    @Test("An address that a browser refuses, or that hides where it leads, is refused", arguments: [
        "", " \n", "https://", "https:///", "https://:443/", "https://a:b/", "https://a:65536/", "https://a:1:2/",
        "https://a%2Fb/", "https://a%40b/", "https://a%00b/", "https://%FF/", "https://a^b/", "https://1.2.3.256/", "https://1.2.3.4.5/", "https://08.1/", "https://1..2/", "https://4294967296/", "https://a.0x/",
        "https://[::1", "https://[::1]a/", "https://[fe80::1%25en0]/", "https://[1.2.3.4]/",
        "https://app.example@evil.example/", "//app.example%40evil.example/", "https:\\\\a@b/",
    ])
    func refuses(address: String) {
        for context in FyreNode.FyreURLContext.allCases {
            #expect(FyreNode.sanitizedURL(from: address, relativeTo: Self.page, context: context) == nil, "\(context)")
        }
    }

    #if os(macOS)
    /// In a process of its own, because this one has the engines of other tests.
    @Test("As long as there is no engine, every address is refused")
    func noEngine() async {
        await #expect(processExitsWith: .success) {
            await OneAtATimeTrait.inOwnProcess { await AddressTests.checkWithoutEngine() }
        }
    }

    private static func checkWithoutEngine() async {
        #expect(await accepted() == Array(repeating: false, count: 9))
        let engine = FyreEngine(host: ProgrammaticMockHost())
        #expect(await accepted() == Array(repeating: true, count: 9))
        await engine.shutdown()
    }

    /// Whether each check of an address accepts a good one.
    private static func accepted() async -> [Bool] {
        let address = "https://app.example/logo.png"
        let url = URL(string: address)!
        return FyreNode.FyreURLContext.allCases.map {
            FyreNode.sanitizedURL(from: $0 == .embeddedImage ? "data:image/png;base64,iVBORw0KGgo=" : address, context: $0) != nil
        } + [
            FyreNode.site(of: address) != nil,
            await FyreNode.canLoad(from: url, on: url, names: .system),
            FyreLifecycleTemplateStore.originKey(for: url) != nil,
        ]
    }
    #endif

    @Test("Any thread can read addresses, also while the app makes more engines")
    func threads() async {
        await withTaskGroup(of: Bool.self) { group in
            for index in 0..<100 {
                group.addTask { FyreNode.site(of: "https://\(index).example/") == "https://\(index).example" }
                _ = FyreEngine(host: LocalVMLMockHost())
                await Task.yield()
            }
            for await isRight in group { #expect(isRight) }
        }
    }

    @Test("Without the address of its page, a relative address leads nowhere")
    func needsPage() {
        for page in [nil, URL(string: "about:blank"), URL(string: "data:text/html,Hi")] {
            #expect(FyreNode.sanitizedURL(from: "/help", relativeTo: page, context: .link) == nil)
            #expect(FyreNode.sanitizedURL(from: "//app.example/help", relativeTo: page, context: .link) == nil)
            #expect(FyreNode.sanitizedURL(from: "https:/app.example", relativeTo: page, context: .link)?.absoluteString == "https://app.example/")
        }
    }

    @Test("Anyone in the network can change what comes over http, so a page loads it only from this computer", arguments: [
        ("https://app.example/", false),
        ("https://localhost:4000/", false),
        ("http://localhost:4000/", true),
        ("http://127.0.0.1/", true),
        ("http://[::1]/", true),
        // Such a page is not shown at all.
        ("http://app.example/", false),
        ("http://192.168.0.1/", false),
        ("http://localhost.evil.example/", false),
    ])
    func http(page: String, isAllowed: Bool) {
        for context in [FyreNode.FyreURLContext.image, .font, .video] {
            let url = FyreNode.sanitizedURL(from: "http://cdn.example/a", relativeTo: URL(string: page), context: context)
            #expect((url != nil) == isAllowed, "\(context)")
        }
        #expect(FyreNode.sanitizedURL(from: "http://cdn.example/a", relativeTo: URL(string: page), context: .link) != nil)
    }

    @Test("A mail link can hold a subject and line breaks")
    func mailLink() {
        let url = FyreNode.sanitizedURL(
            from: "MAILTO:help@app.example?subject=Order 5&body=Hi%0D%0AAda",
            relativeTo: Self.page,
            context: .link
        )
        #expect(url?.absoluteString == "mailto:help@app.example?subject=Order%205&body=Hi%0D%0AAda")
    }

    @Test("A host in the network of the user is recognized, however it is written", arguments: [
        "https://LOCALHOST/", "https://localhost./", "https://app.localhost/", "https://127.1/", "https://0177.0.0.1/",
        "https://１２７.0.0.1/", "https://127.0.0.1./", "https://%31%30.0.0.1/", "https://0/", "https://172.31.255.255/",
        "https://[0:0:0:0:0:0:0:1]/", "https://[::ffff:127.0.0.1]/", "https://[::ffff:7f00:1]/", "https://[febf::1]/", "https://[fc00::1]/",
    ])
    func localHosts(address: String) {
        #expect(FyreNode.sanitizedURL(from: address, relativeTo: Self.page, context: .image) == nil)
        #expect(FyreNode.sanitizedURL(from: address, relativeTo: Self.page, context: .font) == nil)
        #expect(FyreNode.sanitizedURL(from: address, relativeTo: Self.page, context: .video) == nil)
        // A page of the same host can load from there.
        #expect(FyreNode.sanitizedURL(from: "/a.png", relativeTo: URL(string: address), context: .image) != nil)
        // Whatever a link leads to, the browser opens it.
        #expect(FyreNode.sanitizedURL(from: address, relativeTo: Self.page, context: .link) != nil)
    }

    #if !os(tvOS)
    @Test("A shared item is an address only if it starts like one", arguments: [
        ("../orders/5", "https://app.example/orders/5"),
        ("/orders/5", "https://app.example/orders/5"),
        ("//cdn.example/5", "https://cdn.example/5"),
        ("https://news.example/today", "https://news.example/today"),
        ("https://bank.example@evil.example/", nil),
        ("file:///etc/passwd", nil),
    ])
    func sharedAddresses(item: String, expected: String?) {
        #expect(ShareLink.isAddress(item))
        #expect(ShareLink.shareURL(from: item, page: Self.page)?.absoluteString == expected)
        #expect(!ShareLink.isAddress("Meeting: 10 am\nat https://app.example/"))
    }
    #endif

    @Test("All elements resolve an address against their page, and report one that is refused")
    func elements() async throws {
        let bytes = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))
        let downloads = Downloads(bytes)
        let host = LocalVMLMockHost()
        host.registerRoute("/shop/orders", vml: """
        <vml>
            <head><style>@font-face { font-family: "Styled"; src: url("../styled.ttf"); }</style></head>
            <body>
                <VStack>
                    <AsyncImage src="../logo.png" />
                    <AsyncImage src="//cdn.example/a.png" />
                    <AsyncImage src="https://192.168.0.1/admin.png" />
                    <FontFace family="Written" src="../written.ttf" />
                    <FontFace family="Hidden" src="https://user@cdn.example/a.ttf" />
                    <Link destination="https://bank.example@evil.example/">Bank</Link>
                    <Text>Read <Link destination="javascript:alert(1)">this</Link></Text>
                    <NavigationLink destination="https://me@app.example/">Me</NavigationLink>
                    <ShareLink item="https://me@app.example/" />
                </VStack>
            </body>
        </vml>
        """)
        let engine = FyreEngine(
            host: host,
            imageLoader: FyreImageLoader(fetcher: downloads),
            fontRegistry: FyreFontRegistry(fetcher: downloads)
        )
        let session = try await engine.openTab(url: Self.page)
        #expect(await waitUntil { session.hasRenderedBody })
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 600))

        let isLoaded = await waitUntil { downloads.addresses.count >= 4 }
        #expect(isLoaded)
        #expect(downloads.addresses == [
            "https://app.example/logo.png", "https://cdn.example/a.png",
            "https://app.example/styled.ttf", "https://app.example/written.ttf",
        ])
        // Its own server may be in the network of the user.
        #expect(downloads.pages == [Self.page])
        // An Apple TV has no <ShareLink>.
        let refused = engine.registry.hasView(for: "ShareLink") ? 6 : 5
        let isReported = await waitUntil { Self.refusals(in: session) == refused }
        #expect(isReported, "\(session.debugDiagnostics.map(\.message))")
        window.close()
        await engine.shutdown()
    }

    private static func refusals(in session: FyreTabSession) -> Int {
        session.debugDiagnostics.count { $0.code == "FYRE-ATTR-001" }
    }

    /// Answers every download with the same bytes, and remembers the addresses and the pages that asked.
    private final class Downloads: FyreImageResourceFetcher, FyreFontResourceFetcher {
        private let bytes: Data
        private let requested = Mutex<Set<String>>([])
        private let asking = Mutex<Set<URL?>>([])

        var addresses: Set<String> { requested.withLock(\.self) }
        var pages: Set<URL?> { asking.withLock(\.self) }

        init(_ bytes: Data) { self.bytes = bytes }

        func fetchImageData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreImageFetchResponse {
            asking.withLock { _ = $0.insert(page) }
            requested.withLock { _ = $0.insert(url.absoluteString) }
            return FyreImageFetchResponse(data: bytes, statusCode: 200)
        }

        func fetchFontData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreFontFetchResponse {
            asking.withLock { _ = $0.insert(page) }
            requested.withLock { _ = $0.insert(url.absoluteString) }
            return FyreFontFetchResponse(data: bytes, statusCode: 200)
        }
    }
}
