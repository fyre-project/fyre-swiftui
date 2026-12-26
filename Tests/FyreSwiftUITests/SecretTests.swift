#if os(macOS)
import AppKit
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// Every secret in these tests contains the word "swordfish".
@MainActor
@Suite("Passwords and other secrets", .oneAtATime)
struct SecretTests {
    private static let home = URL(string: "https://app.example/")!

    /// The built-in elements and two of an app, whose `pin` is a password, too. One of them is a number.
    private static let registry = {
        let registry = FyreElementRegistry.standard()
        registry.registerView(
            "PinPad",
            descriptor: FyreElementDescriptor(controlStateSchema: .text, valueAttributes: ["pin"], valueIsSecret: true)
        ) { _ in SwiftUI.Text("PIN") }
        registry.registerView(
            "PinNumber",
            descriptor: FyreElementDescriptor(controlStateSchema: .numeric, valueAttributes: ["pin"], valueIsSecret: true)
        ) { _ in SwiftUI.Text("PIN") }
        return registry
    }()

    private let folder = FileManager.default.temporaryDirectory.appending(path: "fyre-secrets-\(UUID().uuidString)")

    @Test("What is typed into a password field is only in the field and in the messages to the engine")
    func password() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let systemLog = SystemLog()
        var reports: [String] = []
        let observer = FyreDiagnostics.addObserver { reports.append($0.formattedConsoleLine) }
        defer { FyreDiagnostics.removeObserver(observer) }

        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <vml>
          <head>
            <meta name="csrf" content="swordfish"/>
            <VStack template="error">
              <SecureField value="swordfish"/>
              <PinPad pin="swordfish"/>
              <TextField hidden="true" value="swordfish"/>
              <Text nonce="swordfish">Failed</Text>
            </VStack>
          </head>
          <body>
            <NavigationStack>
              <VStack>
                <SecureField id="password" style="opacity(attr(value)).unknown(attr(text))"/>
                <PinPad pin="swordfish" style="opacity(attr(pin))"/>
                <TextField hidden="true" value="swordfish" style="hidden()"/>
                <PinNumber pin="swordfish"/>
                <Toggle hidden="true" isOn="swordfish"/>
                <Text nonce="swordfish" style="opacity(attr(nonce))">Sign in</Text>
              </VStack>
            </NavigationStack>
          </body>
        </vml>
        """)
        host.registerRoute("/next", vml: "<NavigationStack><Text>Welcome</Text></NavigationStack>")
        let edits = Mutex<[FyreInputEvent]>([])
        host.onInput { _, _, event in
            if case .editControl = event { edits.withLock { $0.append(event) } }
        }
        let store = FyreLifecycleTemplateStore(cacheDirectory: folder)
        let engine = FyreEngine(host: host, registry: Self.registry, lifecycleTemplateStore: store)
        let session = try await engine.openTab(url: Self.home)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 300))
        #if DEBUG
        let tools = try await engine.startDevTools(FyreDevToolsOptions(enableMCP: true))
        #endif

        /// Everything that the client prints or gives away, by its name.
        func outputs() async throws -> [String: String] {
            var outputs = [
                "diagnostics": reports.joined(separator: "\n"),
                "accessibility": "\(window.accessibilityElements)",
                "events": "\(edits.withLock(\.self))",
                "system log": try await systemLog.entries(with: "[FYRE-CONSOLE-001]").map(\.composedMessage).joined(separator: "\n"),
            ]
            dump(session.debugDiagnostics, to: &outputs["stored diagnostics", default: ""])
            dump(host.currentRoot(for: session.id), to: &outputs["tree of the engine", default: ""])
            dump(session, to: &outputs["tab", default: ""])
            dump(engine, to: &outputs["engine", default: ""])
            #if DEBUG
            dump(tools, to: &outputs["DevTools and MCP server", default: ""])
            #endif
            let state = try #require(FyreRestorableSessionState.capture(from: session))
            outputs["saved state"] = String(decoding: try #require(state.encodedData()), as: UTF8.self)
            outputs["saved history"] = String(decoding: try #require(state.tab).history, as: UTF8.self)
            await store.flushPersistence()
            for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                outputs["saved screens"] = try String(contentsOf: file, encoding: .utf8)
            }
            return outputs
        }

        #expect(await waitUntil { window.passwordField != nil })
        window.window.makeFirstResponder(window.passwordField)
        for key in "swordfish" { window.press(KeyEquivalent(key)) }
        #expect(await waitUntil { edits.withLock(\.count) == 9 })
        #expect(window.passwordField?.stringValue == "swordfish")
        let passwordID = try #require(passwordID(in: session))
        let lastEdit = edits.withLock(\.last)
        #expect(lastEdit == .editControl(nodeID: passwordID, state: .text(value: "swordfish"), editRevision: 9))

        for (name, text) in try await outputs() {
            #expect(!text.contains("swordfish"), "\(name)")
            #expect(!text.isEmpty, "\(name)")
        }
        // The engine cannot read the secrets of these two, and says so.
        #expect(reports.count { $0.contains(#"="•••" is "#) } == 2, "\(reports)")

        // Another page covers this one.
        let key = try #require(session.navigation.activeEntryKey)
        let node = try #require(session.store.node(for: passwordID))
        session.navigate(to: URL(string: "https://app.example/next")!, presentationHint: .push)
        #expect(await waitUntil { session.navigation.path.count == 1 && window.passwordField == nil })
        let covered = try #require(session.navigation.coveredPage(for: key)?.root)
        #expect(!Self.texts(in: covered).contains { $0.contains("swordfish") })
        #expect(node.typedText == "•••••••••")
        for (name, text) in try await outputs() {
            #expect(!text.contains("swordfish"), "\(name)")
        }

        session.goBack()
        #expect(await waitUntil { window.passwordField != nil && session.navigation.path.isEmpty })
        // The engine has kept the page, and sends the text again.
        #expect(await waitUntil { window.passwordField?.stringValue == "swordfish" })

        window.close()
        await engine.shutdown()
    }

    @Test("The password in a form goes to the server, and nowhere else", arguments: ["get", "post"], [200, 503])
    func passwordInForm(method: String, status: Int) async throws {
        let systemLog = SystemLog()
        var reports: [String] = []
        let observer = FyreDiagnostics.addObserver { reports.append($0.formattedConsoleLine) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <NavigationStack>
            <WebForm action="/sign-in" method="\(method)">
                <SecureField id="password" name="password"/><Button id="send" type="submit">Sign in</Button>
            </WebForm>
        </NavigationStack>
        """)
        let received = Mutex<[String]>([])
        host.registerDynamicRoute("/sign-in") { request in
            received.withLock { $0 += request.formData.compactMap(\.value) }
            return status == 200 ? .vml("<NavigationStack><Text>Welcome</Text></NavigationStack>") : FyreRouteResponse(status: status)
        }
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: Self.home)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 300))
        #expect(await waitUntil { window.passwordField != nil })
        window.window.makeFirstResponder(window.passwordField)
        for key in "swordfish" { window.press(KeyEquivalent(key)) }
        window.press(.return)
        #expect(await waitUntil { received.withLock { $0 } == ["swordfish"] })
        #expect(await waitUntil { status == 200 ? session.navigation.activeURL?.path() == "/sign-in" : session.lastNavigationError != nil })

        FyreLoggers.console.error("[FYRE-CONSOLE-001] last")
        var outputs = [
            "address": "\(session.navigation.activeURL?.absoluteString ?? "") \(session.lastFailedNavigationURL?.absoluteString ?? "")",
            "title": window.window.title + (session.navigation.topEntry?.title ?? "") + ".",
            "diagnostics": reports.joined(separator: "\n") + ".",
            "system log": try await systemLog.entries(with: "[FYRE-CONSOLE-001]").map(\.composedMessage).joined(separator: "\n"),
        ]
        dump(session, to: &outputs["tab", default: ""])
        dump(engine, to: &outputs["engine", default: ""])
        let state = try #require(FyreRestorableSessionState.capture(from: session))
        outputs["saved state"] = String(decoding: try #require(state.encodedData()), as: UTF8.self)
        outputs["saved history"] = String(decoding: try #require(state.tab).history, as: UTF8.self)
        for (name, text) in outputs {
            #expect(!text.contains("swordfish"), "\(name): \(text.prefix(300))")
            #expect(!text.isEmpty, "\(name)")
        }
        #expect(outputs["address"]?.contains("/sign-in") == true)

        window.close()
        await engine.shutdown()
    }

    @Test("A covered page shows as many dots as before, but does not hold the password")
    func coveredPage() async throws {
        let field = FyreNode(
            id: 1, kind: .element, tagName: "SecureField", attributes: ["value": "old"],
            controlState: .text(value: "swordfish", selectionStart: 2, selectionEnd: 4), secrets: Self.registry.secrets
        )
        let page = try #require(FyreCoveredPage(entryKey: "home", root: field).root)
        #expect(field.attributes == ["value": "•••"])
        #expect(field.controlState == .text(value: "•••••••••"))

        let engine = FyreEngine(host: ProgrammaticMockHost())
        let session = try await engine.openTab()
        let view = NodeView(node: page)
            .modifier(FrozenPage(isFrozen: true))
            .fyreSessionEnvironment(session, namespace: nil)
        await expectMatch(view) { SwiftUI.SecureField("", text: .constant("swordfish")) }
        await engine.shutdown()
    }

    @Test("For `attr()`, a secret does not exist", arguments: [
        ("SecureField", ["value": "swordfish"]),
        ("SecureField", ["text": "swordfish"]),
        ("PinPad", ["pin": "swordfish"]),
        ("TextField", ["value": "swordfish", "hidden": ""]),
        ("SignInWithAppleButton", ["nonce": "swordfish"]),
        ("meta", ["content": "swordfish"]),
    ])
    func attributes(tag: String, attributes: [String: String]) throws {
        let name = try #require(attributes.first { $0.value == "swordfish" }?.key)
        func parsed(_ style: String, _ attributes: [String: String]) -> ParsedModifierCollection {
            let node = FyreNode(
                id: 1, kind: .element, tagName: tag, attributes: attributes, secrets: Self.registry.secrets
            )
            return ModifierParser(registry: Self.registry).parse(style, resolvingAttributesOf: node)
        }
        // A value of the wrong type, a value, a fallback, and an argument that takes the name of an attribute.
        for style in ["opacity(attr(\(name) type(<number>)))", "help(attr(\(name)))", "searchable(text: attr(\(name)))"] {
            #expect(!"\(parsed(style, attributes))".contains("swordfish"))
            let messages = parsed(style, attributes).issues.map(\.message)
            #expect(messages.contains("Attribute '\(name)' not found on <\(tag)> for attr(\(name))."), "\(messages)")
        }
        #expect(parsed("help(attr(\(name), \"Help\"))", attributes).issues.isEmpty)
        // Every other attribute does.
        #expect(parsed("help(attr(title))", ["title": "Help"]).issues.isEmpty)
        #expect(parsed("searchable(text: attr(title))", ["title": "Help"]).issues.isEmpty)
    }

    private func passwordID(in session: FyreTabSession) -> FyreNodeID? {
        var stack = [session.store.root].compactMap(\.self)
        while let node = stack.popLast() {
            if node.explicitID == "password" { return node.id }
            stack += node.children
        }
        return nil
    }

    /// The texts and values that a frozen page really holds, and not only what `dump` shows.
    private static func texts(in page: FyreNode) -> [String] {
        var texts: [String] = []
        var stack = [page]
        while let node = stack.popLast() {
            texts += node.attributes.values
            if case .text(let text, _, _) = node.controlState { texts.append(text) }
            stack += node.children
        }
        return texts
    }
}

private extension HostedWindow {
    var passwordField: NSSecureTextField? {
        var views = [hosting as NSView]
        while let view = views.popLast() {
            if let field = view as? NSSecureTextField { return field }
            views += view.subviews
        }
        return nil
    }
}
#endif
