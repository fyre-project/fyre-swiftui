import Foundation
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Fonts

    @Test("Each <FontFace> has the font that the engine has named last, and hears of it once")
    @MainActor
    func fonts() async throws {
        let scenarios = try Fixture(contentsOf: Self.fixtures("events/fonts.json")).objects("scenarios")
        #expect(scenarios.count == 13)
        for scenario in scenarios {
            let tab = try await FontTab()
            for (index, step) in try scenario.objects("steps").enumerated() {
                try await tab.run(step, place: "\(scenario.string("id")), step \(index + 1)")
            }
            await tab.close()
        }
    }
}

/// A tab whose page uses fonts. The test is the engine and the server.
@MainActor
private final class FontTab {
    /// How wide the letter in each file is.
    private static let widths: [String: UInt16] = [
        "https://app.example/brand.ttf": 2000, "https://app.example/light.ttf": 500,
    ]

    private let server = FontServer()
    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private var families: Set<String> = []
    private var checks: UInt16 = 0

    init() async throws {
        let registry = FyreFontRegistry(fetcher: server, cacheConfiguration: FyreFontCacheConfiguration(maxDiskBytes: 0))
        engine = FyreEngine(host: host, fontRegistry: registry)
        session = try await engine.openTab()
    }

    func close() async {
        await engine.shutdown()
    }

    func run(_ step: Fixture, place: Comment) async throws {
        let eventsBefore = host.fontEvents.count
        for event in try step.objects("receives") {
            if event.has("ops") {
                session.receiveCommit(RenderCommit(
                    tabID: session.id,
                    sequence: session.store.lastSequence + 1,
                    ops: try event.objects("ops").map { try $0.renderOp() }
                ))
            } else {
                let font = try event.fontFace(tabID: session.id)
                families.insert(font.descriptor.family)
                session.receiveFontFace(font)
            }
        }
        for file in try step.objects("arrives") {
            let address = try file.string("url")
            let font = BoxFont.file(width: Self.widths[address] ?? 0)
            server.deliver(try file.bool("is_font") ? font : Data("no font".utf8), at: address)
        }

        let expected = try step.object("expected")
        let events = try expected.fontEvents()
        let files = try expected.get("fonts", as: [String: String].self)
        // Nobody hears of the font of a stylesheet, so this also looks for the files.
        let isDone = await waitUntil {
            host.fontEvents.count >= eventsBefore + events.count && families.allSatisfy { file(for: $0) == files[$0] }
        }
        #expect(isDone, place)
        await loadOneMore()
        #expect(Array(host.fontEvents.dropFirst(eventsBefore).dropLast()) == events, place)
        for family in families {
            #expect(file(for: family) == files[family], "\(place): \(family)")
        }
    }

    /// A font that begins to load after everything else in this step. What the client has said before comes before its event.
    private func loadOneMore() async {
        checks += 1
        let id = FyreNodeID(1000 + checks)
        session.receiveFontFace(FyreFontFacePayload(
            tabID: session.id,
            nodeID: id,
            descriptor: FyreFontFaceDescriptor(family: "Check"),
            data: BoxFont.file(width: 1000 + checks)
        ))
        #expect(await waitUntil { self.host.fontEvents.last == "load \(id)" })
    }

    /// The address of the file that a text with this font gets.
    private func file(for family: String) -> String? {
        guard let font = session.pageFiles.fonts?.resolveCustomFont(family: family), font.matchedAlias else { return nil }
        let width = BoxFont.width(ofFontNamed: font.coreTextName)
        return Self.widths.first { Double($0.value) == width }?.key
    }
}

extension Fixture {
    /// The events that a client sends for fonts, such as `load 2`.
    func fontEvents() throws -> [String] {
        try objects("sends").map { try "\($0.string("event_name")) \($0.number("node_id"))" }
    }
}
