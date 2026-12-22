#if os(macOS)
import Foundation
import OSLog
import SwiftUI
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// Everything that a page, a script or a server says in these tests contains the word "secret".
@Suite("System log", .oneAtATime)
@MainActor
struct SystemLogTests {
    private struct SecretError: LocalizedError {
        var errorDescription: String? { "secret" }
    }

    private let start: String
    private let address = URL(string: "https://ada:secret@app.example/secret?token=secret#secret")!

    init() {
        let start = "Start of test \(UUID())"
        self.start = start
        Logger(subsystem: "dev.fyre.tests", category: "tests").notice("\(start, privacy: .public)")
    }

    /// What Fyre has logged in this test, as anyone who gets the log can read it, once all of `expected` is there.
    /// Debug messages are only in it if the tests run with `OS_ACTIVITY_MODE=debug`.
    private func log(with expected: String...) async throws -> [OSLogEntryLog] {
        var log: Result<[OSLogEntryLog], any Error> = .success([])
        // Reading the log takes a second or more.
        let isComplete = await waitUntil(minimumChecks: 3) {
            log = Result { try readLog() }
            let messages = (try? log.get())?.map(\.composedMessage) ?? []
            return expected.allSatisfy { text in messages.contains { $0.contains(text) } }
        }
        let entries = try log.get()
        #expect(isComplete, "\(entries.map(\.composedMessage))")
        return entries
    }

    private func readLog() throws -> [OSLogEntryLog] {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let isFromFyre = NSPredicate(format: "subsystem CONTAINS[c] 'fyre'")
        let entries = try store.getEntries(matching: isFromFyre).compactMap { $0 as? OSLogEntryLog }
        // The clock of the log is a little behind, so a date would not tell which test an entry is from.
        guard let start = entries.lastIndex(where: { $0.composedMessage == start }) else { return [] }
        return Array(entries[(start + 1)...])
    }

    private func expectNoSecrets(in log: [OSLogEntryLog]) {
        #expect(log.map(\.composedMessage).filter { $0.contains("secret") } == [])
    }

    @Test("Of an address, the log shows the scheme and host")
    func addresses() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        FyreWindowCoordinator().dispatch(url: address)
        FyreDeepLinkRouter(configuration: FyreDeepLinkConfiguration(allowedHosts: ["app.example"]))
            .handle(address, session: session)
        FyreRenderContext.detached.navigate(to: address)
        host.emitNavigationFailure(tabID: session.id, url: address, errorDescription: "secret")
        #expect(await waitUntil { session.lastFailedNavigationURL != nil })
        FyreReconnectPolicy.retry(session)

        expectNoSecrets(in: try await log(
            with: "[FYRE-ENV-001][environment] https://app.example",
            "[FYRE-NAV-003][navigation] https://app.example",
            "Retrying failed navigation to https://app.example"
        ))

        await engine.shutdown()
    }

    @Test("The log shows no console message of a script")
    func console() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        try await engine.start()
        for level in [FyreConsoleLevel.debug, .log, .info, .warning, .error] {
            host.emitConsole(level: level, message: "secret")
        }
        expectNoSecrets(in: try await log(with: "[FYRE-CONSOLE-001]"))

        await engine.shutdown()
    }

    @Test("The log shows no text of a page")
    func pages() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <vml>
          <head>
            <link rel="stylesheet" type="text/swiftui+vss" href="/main.vss?token=secret"/>
            <FontFace family="secret" src="data:text/plain,secret"/>
            <FontFace family="secret" src="data:font/ttf;base64,-"/>
            <FontFace family="secret" src="https://ada:secret@fonts.invalid/secret.ttf?token=secret"/>
          </head>
          <body><Failing id="secret"/></body>
        </vml>
        """)
        let engine = FyreEngine(host: host, registry: .standard())
        engine.registry.registerThrowingView("Failing") { _ -> SwiftUI.EmptyView in throw SecretError() }
        let url = try #require(URL(string: "https://fyre.local/"))
        let session = try await engine.openTab(url: url)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 200, height: 100))
        defer { window.close() }
        session.recordDiagnostic("secret", category: "attached")
        FyreRenderContext.detached.recordDiagnostic("secret", category: "detached")

        let log = try await log(
            with: #"<link rel="stylesheet">"#, "[FYRE-FONT-001][media] https://fonts.invalid", "[FYRE-VIEW-001]",
            "[attached]", "[detached]"
        )
        expectNoSecrets(in: log)
        #expect(log.count { $0.category == "media" } == 3)
        #expect(log.count { $0.composedMessage.contains("FYRE-VIEW-001") || $0.category == "Registry" } == 1)

        await engine.shutdown()
    }

    @Test("A modifier that does not work is logged once, without its text")
    func modifiers() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <VStack>
          <Text style="secret(1)">Hello</Text>
          <Button style="opacity(secret: 1)"/>
          <Text kind="secret" style="opacity(attr(kind))">Hello</Text>
          <Button style="padding($secret)"/>
        </VStack>
        """)
        let engine = FyreEngine(host: host, registry: .standard())
        let url = try #require(URL(string: "https://fyre.local/"))
        let session = try await engine.openTab(url: url)
        var events: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { events.append($0) }
        defer { FyreDiagnostics.removeObserver(token) }
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 200, height: 100))
        defer { window.close() }
        #expect(await waitUntil { Set(events.map(\.nodeSummary)).count == 4 })

        let log = try await log(with: "[FYRE-MOD-001]", "[FYRE-MOD-002]", "[FYRE-MOD-004]")
        #expect(log.count { $0.category == "modifiers" } == events.count)
        expectNoSecrets(in: log)

        await engine.shutdown()
    }

    @Test("A font that cannot be loaded is logged once, without its address", arguments: [
        (nil, .missingSourceURL),
        ("data:text/plain,secret", .unsupportedScheme("data")),
        ("data:font/ttf;base64,-", .invalidFontData),
    ] as [(String?, FyreFontRegistrationError)])
    func fonts(address: String?, error: FyreFontRegistrationError) async throws {
        let font = FyreFontFaceDescriptor(family: "secret", sourceURL: address.flatMap(URL.init(string:)))
        await #expect(throws: error) { try await FyreFontRegistry().loadFont(font) }
        let log = try await log(with: "[FYRE-FONT-001][media]")
        #expect(log.count { $0.category == "media" } == 1)
        expectNoSecrets(in: log)
    }

    @Test("When only errors count, a wrong modifier and a wrong font are not logged")
    func minimumSeverity() async throws {
        FyreDiagnostics.minimumSeverity = .error
        _ = ModifierParser(registry: .standard()).parse("unknown(1).padding($unknown)")
        #expect(throws: FyreFontRegistrationError.emptyData) {
            try FyreFontRegistry().registerFont(data: Data())
        }
        // The report about the font arrives in a task of its own. This one starts later, so it ends later.
        await Task { @MainActor in }.value

        FyreDiagnostics.emit(severity: .error, category: .general, code: "TEST-001", message: "The last message")
        #expect(try await log(with: "[TEST-001]").count == 1)
    }

    @Test("A diagnostic leaves out the middle of a long attribute")
    func longAttributes() async throws {
        let value = "javascript:" + String(repeating: "x", count: 100_000)
        let node = FyreNode(id: 1, kind: .element, tagName: "AsyncImage", attributes: ["url": value])
        let events = await captureDiagnostics {
            _ = node.safeURL(for: "url")
            _ = node.finiteDouble(for: "url")
        }
        #expect(events.count == 2)
        #expect(events.allSatisfy { $0.formattedConsoleLine.count < 2_500 })
        let message = try #require(events.first?.message)
        #expect(message.contains(#"url="javascript:xxx"#))
        #expect(message.hasSuffix("(allowed schemes: http, https)."))
    }

    @Test("The scheme and host of an address", arguments: [
        ("https://ada:secret@app.example:8080/secret?secret#secret", "https://app.example"),
        ("https://app.example?secret", "https://app.example"),
        ("data:text/plain,secret", "data:"),
        ("mailto:secret@app.example", "mailto:"),
        ("file:///secret", "file:"),
        ("/secret?secret", ""),
    ])
    func schemeAndHost(address: String, expected: String) throws {
        #expect(try #require(URL(string: address)).schemeAndHost == expected)
    }
}
#endif
