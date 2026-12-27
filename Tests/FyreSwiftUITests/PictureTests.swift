#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreCraneMock
import FyreSwiftUI
import FyreTestSupport

/// The pictures of the README, and the page that it shows next to them.
@MainActor
@Suite("Pictures of the README", .oneAtATime)
struct PictureTests {
    private nonisolated static let package = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    /// Where the pictures go. `./scripts/screenshots.sh take mac` sets it.
    private nonisolated static let folder = ProcessInfo.processInfo.environment["FYRE_PICTURES"]

    private static func text(of file: String) throws -> String {
        try String(contentsOf: package.appending(path: file), encoding: .utf8)
    }

    private func show(_ body: (HostedWindow<FyreView>) async throws -> Void) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: try Self.text(of: "Example/FyreShowcase/Resources/garden.vml"))
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://garden.example/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 640, height: 340))
        window.window.title = "Garden"
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        try await body(window)
        window.close()
        await engine.shutdown()
    }

    @Test("The README shows the page as it is, and all of its pictures are there")
    func readme() throws {
        let readme = try Self.text(of: "README.md")
        #expect(readme.contains("```vml\n\(try Self.text(of: "Example/FyreShowcase/Resources/garden.vml"))```\n"))
        let pictures = Set(readme.matches(of: /docs\/images\/[\w-]+\.\w+/).map { String($0.0) })
        #expect(!pictures.isEmpty)
        for picture in pictures { #expect(FileManager.default.fileExists(atPath: Self.package.appending(path: picture).path), "\(picture)") }
    }

    @Test("The page has no mistake")
    func mistakes() async throws {
        let events = try await captureDiagnostics {
            try await show { window in _ = await settledDrawing { window.draw() } }
        }
        #expect(events.map(\.message) == [])
    }

    @Test("The list looks as the same views in Swift")
    func looks() async throws {
        let page = try Self.text(of: "Example/FyreShowcase/Resources/garden.vml")
        let list = try #require(page.firstMatch(of: /<List.*<\/List>/.dotMatchesNewlines()))
        try await expectMatch(String(list.0), size: CGSize(width: 640, height: 340)) {
            List {
                Section("Today") {
                    Toggle(isOn: .constant(true)) { Label("Water the tomatoes", systemImage: "drop.fill") }
                    Toggle(isOn: .constant(false)) { Label("Cut the basil", systemImage: "scissors") }
                }
                Section("Beds") {
                    // In a stack, a link looks as a button without a border.
                    Label("Tomatoes", systemImage: "sun.max.fill")
                    Label("Basil", systemImage: "leaf.fill")
                    Label("Carrots", systemImage: "carrot.fill")
                }
                Section("Rain barrel") { ProgressView(value: 0.62) { Text("62 of 100 liters") } }
            }
            .tint(.green)
        }
    }

    @Test("Take the picture of a Mac", .enabled(if: folder != nil))
    func picture() async throws {
        let folder = try #require(Self.folder)
        try await show { window in
            _ = await settledDrawing(patience: .seconds(1)) { window.draw() }
            // The view around the content has the title bar.
            let frame = try #require(window.window.contentView?.superview)
            let bitmap = try #require(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
            frame.cacheDisplay(in: frame.bounds, to: bitmap)
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: folder).appending(path: "garden.png"))
        }
    }
}
#endif
