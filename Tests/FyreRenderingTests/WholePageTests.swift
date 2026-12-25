#if !os(watchOS)
import CoreText
import FyreBridge
import FyreSwiftUI
import SwiftUI
import Synchronization
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

@MainActor
@Suite("Whole pages", .oneAtATime)
struct WholePageTests {
    @Test("The login page of the VML specification looks like the same page in SwiftUI")
    func drawing() async throws {
        #if os(macOS) || os(tvOS)
        // The warning in the next test would cover a part of the page.
        FyreDiagnostics.minimumSeverity = .error
        #endif
        let (engine, session, _) = try await open()
        await expectMatch(FyreView(session: session), size: CGSize(width: 400, height: 600)) {
            NavigationStack {
                VStack(spacing: 20) {
                    Image(systemName: "lock.circle.fill")
                        .resizable()
                        .frame(width: 72, height: 72)
                        .foregroundStyle(.blue)
                    VStack(spacing: 14) {
                        TextField("", text: .constant(""), prompt: Text("Email"))
                            .loginFieldStyle()
                        SecureField("", text: .constant(""), prompt: Text("Password"))
                            .loginFieldStyle()
                        Toggle("Remember me", isOn: .constant(false))
                    }
                    .padding(.horizontal)
                    Button {} label: {
                        Text("Sign In").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.horizontal)
                    HStack {
                        NavigationLink("Forgot Password?", value: 1).font(.footnote)
                        Spacer()
                        NavigationLink("Create Account", value: 2).font(.footnote)
                    }
                    .padding(.horizontal)
                    Spacer()
                }
                .padding(.top, 40)
                .navigationTitle("Sign In")
                .navigationDestination(for: Int.self) { _ in EmptyView() }
            }
        }
        await engine.shutdown()
    }

    /// A window of a Vision Pro is made of glass, so a background alone does not cover a page.
    @Test("Nobody sees the page below a full-screen offline page")
    func offline() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/orders", vml: """
        <vml>
            <head><Text template="disconnected" presentation="replace">You are offline.</Text></head>
            <body><List><Text>Orders</Text></List></body>
        </vml>
        """)
        let engine = FyreEngine(host: host, lifecycleTemplateStore: FyreLifecycleTemplateStore(cacheDirectory: nil))
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/orders"))
        #expect(await waitUntil { session.hasRenderedBody })
        host.simulateConnectionState(tabID: session.id, state: .disconnected(reason: nil))
        #expect(await waitUntil { session.connectionState == .disconnected(reason: nil) })
        await expectMatch(FyreView(session: session)) {
            Text("You are offline.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background)
        }
        await engine.shutdown()
    }

    @Test("Several elements of a full-screen offline page are one below the other")
    func offlineGroup() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/orders", vml: """
        <vml>
            <head><Group template="disconnected" presentation="replace"><Text>You are</Text><Text>offline.</Text></Group></head>
            <body><List><Text>Orders</Text></List></body>
        </vml>
        """)
        let engine = FyreEngine(host: host, lifecycleTemplateStore: FyreLifecycleTemplateStore(cacheDirectory: nil))
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/orders"))
        #expect(await waitUntil { session.hasRenderedBody })
        host.simulateConnectionState(tabID: session.id, state: .disconnected(reason: nil))
        #expect(await waitUntil { session.connectionState == .disconnected(reason: nil) })
        await expectMatch(FyreView(session: session)) {
            VStack {
                Text("You are")
                Text("offline.")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background)
        }
        await engine.shutdown()
    }

    @Test("The login page loads and draws without a warning, and gets its font")
    func warnings() async throws {
        var events: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { events.append($0) }
        defer { FyreDiagnostics.removeObserver(token) }

        let hasFont = Mutex(false)
        let (engine, session, fonts) = try await open { event in
            if case .customEvent(_, "load", _, _) = event { hasFont.withLock { $0 = true } }
        }
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 600))
        defer { window.close() }
        #expect(await settledDrawing { window.hasAppeared ? window.draw() : nil } != nil)
        #expect(await waitUntil { hasFont.withLock(\.self) })
        #expect(fonts.requests == [Self.fontAddress])
        await Task { @MainActor in }.value

        // What SwiftUI does not have on a platform is skipped there, with a warning.
        #if os(macOS)
        let missing = "keyboardType(.emailAddress)"
        #elseif os(tvOS)
        let missing = "textFieldStyle(.roundedBorder)"
        #else
        let missing = "nothing"
        #endif
        let warnings = events.filter { $0.severity != .info && !$0.message.contains(missing) }
        #expect(warnings.isEmpty, "\(warnings.map(\.compactDescription))")
        await engine.shutdown()
    }

    @Test("`bold()` on a stack takes the bold file of a font that the page has loaded")
    func boldFile() async throws {
        func address(_ file: Data) -> String { "data:font/ttf;base64,\(file.base64EncodedString())" }
        let regular = BoxFont.file(width: 1000)
        let bold = BoxFont.file(isBold: true)
        // SwiftUI finds them by the names in the files.
        let registry = FyreFontRegistry()
        try registry.registerFont(data: regular)
        try registry.registerFont(data: bold)
        defer { registry.unregisterAll() }
        try await expectMatch("""
        <vml>
            <head>
                <FontFace family="Brand" src="\(address(regular))"/>
                <FontFace family="Brand" weight="bold" src="\(address(bold))"/>
            </head>
            <body><VStack>
                <HStack style="bold()"><Text style='font(.custom("Brand", size: 40)).background(.blue)'>A</Text></HStack>
                <VStack style='font(.custom("Brand", size: 40))'><Text style="bold().background(.blue)">A</Text></VStack>
                <Text style='font(.custom("Brand", size: 40)).background(.blue)'>A</Text>
            </VStack></body>
        </vml>
        """) {
            VStack {
                HStack { Text("A").font(.custom("Qeorgia", size: 40)).background(.blue) }.bold()
                VStack { Text("A").bold().background(.blue) }.font(.custom("Qeorgia", size: 40))
                Text("A").font(.custom("Qeorgia", size: 40)).background(.blue)
            }
        }
    }

    /// The content of `<style>` and `<script>` is raw text, so nothing in it needs escaping.
    @Test func rawText() async throws {
        try await expectMatch("""
        <vml>
            <head>
                <style>.title { bold(); &:not(.small) { font(.title); } } VStack > Text { padding(8); }</style>
                <script>if (1 < 2 && 3 > 2) { run("</b>"); }</script>
            </head>
            <body><VStack><Text class="title">Hello</Text></VStack></body>
        </vml>
        """) {
            Text("Hello").bold().font(.title).padding(8)
        }
    }

    /// Opens the page, with a font of the system in place of its own.
    private func open(
        onInput: @escaping @Sendable (FyreInputEvent) -> Void = { _ in }
    ) async throws -> (FyreEngine, FyreTabSession, FileServer) {
        let font = CTFontCreateWithName("Courier" as CFString, 16, nil)
        let file = try #require(CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL)
        let fonts = FileServer(files: [Self.fontAddress: try Data(contentsOf: file)])
        let host = LocalVMLMockHost()
        host.onInput { _, _, event in onInput(event) }
        host.registerRoute("/login", vml: Self.page)
        // Saved on disk, the error screen of this page would show up in other tests.
        let engine = FyreEngine(
            host: host,
            fontRegistry: FyreFontRegistry(fetcher: fonts),
            lifecycleTemplateStore: FyreLifecycleTemplateStore(cacheDirectory: nil)
        )
        let session = try await engine.openTab(url: Self.address)
        #expect(await waitUntil { session.hasRenderedBody })
        return (engine, session, fonts)
    }

    private static let address = URL(string: "https://fyre.local/login")
    private static let fontAddress = "https://fyre.local/fonts/BrandSans-Bold.ttf"

    /// The example in section 16.1, word for word.
    private static let page = #"""
    <!doctype swiftui+vml>
    <vml>
      <head>
        <title>Sign In</title>
        <link rel="manifest" href="/manifest.webmanifest"/>
        <FontFace
          family="BrandSans"
          src="/fonts/BrandSans-Bold.ttf"
          weight="bold"
          display="swap"
        />

        <VStack template="disconnected" presentation="overlay" spacing="8"
                style="padding(12).background(.regularMaterial, in: .rect(cornerRadius: 12, style: .continuous))">
          <HStack spacing="8">
            <Image systemName="wifi.slash" style="foregroundStyle(.orange)"/>
            <Text style="font(.caption).bold()">Offline — check your connection</Text>
            <Spacer/>
            <Button action="retry" style="buttonStyle(.bordered)">Retry</Button>
          </HStack>
        </VStack>

        <VStack template="error" presentation="replace" spacing="12" style="padding(24)">
          <Image systemName="exclamationmark.triangle.fill" style="font(.largeTitle).foregroundStyle(.red)"/>
          <Text style="font(.headline)">Unable to Load Sign In</Text>
          <Text context="statusCode" style="font(.caption).monospaced().foregroundStyle(.secondary)">Error</Text>
          <Text context="errorMessage" style="font(.subheadline).foregroundStyle(.secondary)">Please try again.</Text>
          <HStack spacing="10">
            <Button action="retry" style="buttonStyle(.borderedProminent)">Try Again</Button>
            <Button action="back" style="buttonStyle(.bordered)">Back</Button>
          </HStack>
        </VStack>

        <script type="module" src="/assets/liveview.js"></script>
      </head>
      <body>
        <NavigationStack>
          <!-- One-way read of showAlert; dismissing dispatches a `dismiss` event -->
          <VStack id="login-root" spacing="20" showAlert="false"
                  style='padding(.top, 40).navigationTitle("Sign In").alert("Error", isPresented: attr(showAlert type(boolean), false), actions: :alertActions, message: :alertMessage)'>
            <Image systemName="lock.circle.fill"
                   style="resizable().frame(width: 72, height: 72).foregroundStyle(.blue)"/>

            <VStack spacing="14" style="padding(.horizontal)">
              <TextField id="email" prompt="Email" value=""
                         style="textFieldStyle(.roundedBorder).keyboardType(.emailAddress).textContentType(.emailAddress)"/>
              <SecureField id="password" prompt="Password" value=""
                           style="textFieldStyle(.roundedBorder).textContentType(.password)"/>
              <Toggle id="remember" isOn="false">Remember me</Toggle>
            </VStack>

            <Button id="sign-in" style="buttonStyle(.borderedProminent).padding(.horizontal)">
              <Text style="frame(maxWidth: .infinity)">Sign In</Text>
            </Button>

            <HStack style="padding(.horizontal)">
              <NavigationLink destination="/forgot-password" style="font(.footnote)">Forgot Password?</NavigationLink>
              <Spacer/>
              <NavigationLink destination="/signup" style="font(.footnote)">Create Account</NavigationLink>
            </HStack>

            <Spacer/>

            <Group template="alertActions">
              <Button id="dismiss-alert">OK</Button>
            </Group>
            <Text template="alertMessage">Invalid email or password.</Text>
          </VStack>
        </NavigationStack>
      </body>
    </vml>
    """#
}

private extension View {
    @ViewBuilder
    func loginFieldStyle() -> some View {
        #if os(tvOS)
        self
        #else
        textFieldStyle(.roundedBorder)
        #endif
    }
}
#endif
