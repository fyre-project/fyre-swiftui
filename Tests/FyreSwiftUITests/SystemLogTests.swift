#if os(macOS)
import Foundation
import OSLog
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// Everything that a page, a script or a server says in these tests contains the word "secret".
@Suite("System log", .oneAtATime)
@MainActor
struct SystemLogTests {
    private struct SecretError: LocalizedError {
        var errorDescription: String? { "secret" }
    }

    private let systemLog = SystemLog()
    private let address = URL(string: "https://ada:secret@app.example/secret?token=secret#secret")!

    private func expectNoSecrets(in log: [OSLogEntryLog]) {
        #expect(log.map(\.composedMessage).filter { $0.contains("secret") } == [])
    }

    @Test("Of an address, the log shows the scheme and host")
    func addresses() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        FyreWindowCoordinator().dispatch(FyreWindowOpenRequest(url: address, targetName: "secret"))
        FyreDeepLinkRouter().handle(address, session: session)
        FyreRenderContext.detached.navigate(to: address)
        host.emitNavigationFailure(tabID: session.id, url: address, errorDescription: "secret")
        #expect(await waitUntil { session.lastFailedNavigationURL != nil })
        session.retry()

        expectNoSecrets(in: try await systemLog.entries(
            with: "[FYRE-ENV-001][environment] https://app.example",
            "[FYRE-NAV-003][navigation] https://app.example",
            "Trying https://app.example again"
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
        expectNoSecrets(in: try await systemLog.entries(with: "[FYRE-CONSOLE-001]"))

        await engine.shutdown()
    }

    #if DEBUG
    @Test("The log does not show with which token an agent can use the app")
    func tokenForAgents() async throws {
        let host = ProgrammaticMockHost()
        host.setStubDevToolsInfo(FyreDevToolsInfo(
            mcpURL: URL(string: "http://127.0.0.1:9223/mcp"), bearerToken: "secret", port: 9222
        ))
        let engine = FyreEngine(host: host)
        let info = try #require(try await engine.startDevTools(FyreDevToolsOptions(enableMCP: true)))
        #expect(info.bearerToken == "secret")
        expectNoSecrets(in: try await systemLog.entries(with: "MCP"))

        await engine.shutdown()
    }
    #endif

    @Test("The log shows no text of a page")
    func pages() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <vml>
          <head>
            <link rel="stylesheet" type="text/swiftui+vss" href="/main.vss?token=secret"/>
            <FontFace family="secret" src="data:text/plain,secret"/>
            <FontFace family="secret" src="data:font/ttf;base64,c2VjcmV0"/>
            <FontFace family="secret" src="https://fonts.invalid/secret.ttf?token=secret"/>
          </head>
          <body><Failing id="secret"/></body>
        </vml>
        """)
        let engine = FyreEngine(host: host, registry: .standard())
        engine.registry.registerView("Failing") { _ -> SwiftUI.EmptyView in throw SecretError() }
        let url = try #require(URL(string: "https://fyre.local/"))
        let session = try await engine.openTab(url: url)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 200, height: 100))
        defer { window.close() }
        session.recordDiagnostic("secret", category: "attached")
        FyreRenderContext.detached.recordDiagnostic("secret", category: "detached")

        let log = try await systemLog.entries(
            with: "[FYRE-FONT-001][media] https://fonts.invalid", "[FYRE-VIEW-001]", "[FYRE-ATTR-001]",
            "[attached]", "[detached]"
        )
        expectNoSecrets(in: log)
        #expect(log.count { $0.category == "media" } == 2)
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

        let log = try await systemLog.entries(with: "[FYRE-MOD-001]", "[FYRE-MOD-002]", "[FYRE-MOD-004]")
        let logged = log.filter { $0.category == "modifiers" }
        #expect(logged.count == events.count, "\(logged.map { "\($0.date.timeIntervalSince1970) \($0.composedMessage)" })")
        expectNoSecrets(in: log)

        await engine.shutdown()
    }

    @Test("A font that cannot be loaded is logged once, without its address", arguments: [
        (nil, "missingSourceURL"), ("https://app.example/secret.ttf", "noAnswer"), ("https://app.example/secret.txt", "invalidFontData"),
    ] as [(String?, String)])
    func fonts(address: String?, error: String) async throws {
        let server = FileServer(files: ["https://app.example/secret.txt": Data("secret".utf8)])
        server.answer(nil, at: "https://app.example/secret.ttf")
        let host = ProgrammaticMockHost()
        server.serve(host)
        let engine = FyreEngine(host: host)
        let font = FyreFontFacePayload(
            tabID: 1, descriptor: FyreFontFaceDescriptor(family: "secret", sourceURL: address.flatMap(URL.init(string:)))
        )
        let thrown = await #expect(throws: (any Error).self) {
            try await engine.fontRegistry.loadFile(for: font, on: .page(of: engine))
        }
        #expect(thrown.map { "\($0)" } == error)
        let log = try await systemLog.entries(with: "[FYRE-FONT-001][media]")
        #expect(log.count { $0.category == "media" } == 1)
        expectNoSecrets(in: log)
    }

    @Test("When only errors count, a wrong modifier and a wrong font are not logged")
    func minimumSeverity() async throws {
        FyreDiagnostics.minimumSeverity = .error
        _ = ModifierParser(registry: .standard()).parse("unknown(1).padding($unknown)")
        let font = FyreFontFacePayload(tabID: 1, descriptor: FyreFontFaceDescriptor(family: "Brand"), data: Data())
        await #expect(throws: FyreFontRegistrationError.emptyData) {
            try await FyreFontRegistry().loadFile(for: font, on: .page())
        }
        // The report about the font arrives in a task of its own. This one starts later, so it ends later.
        await Task { @MainActor in }.value

        FyreDiagnostics.emit(code: .reg001, message: "The last message")
        #expect(try await systemLog.entries(with: "[FYRE-REG-001]").count == 1)
    }

    @Test("A diagnostic leaves out the middle of a long attribute")
    func longAttributes() async throws {
        let value = "javascript:" + String(repeating: "x", count: 100_000)
        let node = FyreNode(id: 1, kind: .element, tagName: "AsyncImage", attributes: ["url": value])
        let events = await captureDiagnostics {
            _ = node.safeURL(for: "url", context: .image)
            _ = node.finiteDouble(for: "url")
        }
        #expect(events.count == 2)
        #expect(events.allSatisfy { $0.formattedConsoleLine.count < 2_500 })
        let message = try #require(events.first?.message)
        #expect(message.contains(#"url="javascript:xxx"#))
        #expect(message.hasSuffix("\"."))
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
