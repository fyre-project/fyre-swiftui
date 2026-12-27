#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
import FyreSwiftUI
import FyreTestSupport

/// An engine that knows about the device only what it was told since it started.
private final class ForgetfulHost: FyreEngineHost {
    struct State {
        var isRunning = false
        /// What it was told about open tabs.
        var profiles: [FyreClientProfile] = []
        /// What it was told together with the address, each time a tab opened.
        var requests: [FyreClientProfile?] = []
        var refreshRates: [Double] = []
    }

    private let state = Mutex(State())

    /// Only the engine uses it, on the main actor.
    nonisolated(unsafe) weak var delegate: (any FyreHostDelegate)?

    var profiles: [FyreClientProfile] { state.withLock { $0.profiles } }
    var requests: [FyreClientProfile?] { state.withLock { $0.requests } }
    var refreshRates: [Double] { state.withLock { $0.refreshRates } }

    static func address(_ address: String, relativeTo page: URL?) -> FyreAddress? { LocalVMLMockHost.address(address, relativeTo: page) }
    func parse(_ vml: String, manifest: FyreDialectManifest) -> FyreSubtreeNode { FyreSubtreeNode(id: 1, kind: .document) }

    func start() async throws { state.withLock { $0.isRunning = true } }
    func shutdown() async { state.withLock { $0 = State() } }

    func setClientProfile(_ profile: FyreClientProfile, tabID: FyreTabID) async {
        state.withLock { if $0.isRunning, tabID != 0 { $0.profiles.append(profile) } }
    }

    func createTab(
        initialURL: URL?,
        profile: FyreClientProfile?,
        isScriptClosable: Bool,
        geometry: GeometrySnapshot
    ) async throws -> FyreTabID {
        state.withLock {
            $0.requests.append(profile)
            return FyreTabID($0.requests.count)
        }
    }

    func closeTab(_ tabID: FyreTabID, promptUnload: Bool) async {}
    func navigate(tabID: FyreTabID, url: URL, presentationHint: FyrePresentationHint?) async {}
    func reload(tabID: FyreTabID) async {}
    func retry(tabID: FyreTabID, isFromUser: Bool) async {}
    func stop(tabID: FyreTabID) async {}
    func goHistory(tabID: FyreTabID, delta: Int) async {}
    func returnToEntry(tabID: FyreTabID, entryKey: String, url: URL, left: [String]) async {}
    func forgetEntry(tabID: FyreTabID, entryKey: String) async {}
    func requestResync(tabID: FyreTabID) async {}
    func dispatchInput(tabID: FyreTabID, event: FyreInputEvent) async {}
    func respondToDialog(requestID: UInt64, response: FyreDialogResponse) async {}
    func respondToCall(id: UInt64, response: FyreCallResponse) async {}
    func respondToFile(id: UInt64, destination: URL?) async {}
    func retryFile(id: UInt64) async {}
    func loadResource(tabID: FyreTabID, request: FyreResourceRequest) {}
    func cancelResource(id: UInt64) {}
    func checkResources(
        tabID: FyreTabID, nodeID: FyreNodeID, kind: FyreResourceRequest.Kind, baseURL: URL, urls: [URL]
    ) async -> [Bool] { urls.map { _ in false } }
    func notifyLayoutUpdated(tabID: FyreTabID) async {}
    func setVisibility(tabID: FyreTabID, visible: Bool) async {}
    func setViewport(tabID: FyreTabID, metrics: FyreViewportMetrics) async {
        state.withLock { $0.refreshRates.append(metrics.refreshRateHz) }
    }
    func setSites(_ sites: [String]) async {}
    func setCSSEnv(tabID: FyreTabID, env: FyreCSSEnv) async {}
    func setNetworkReachability(_ reachability: FyreReachabilityState) async {}
    func setDialectCapabilities(_ capabilities: FyreDialectCapabilities) async {}
    func registerDialectManifest(_ manifest: FyreDialectManifest) async {}
    func notifyMemoryPressure(_ level: FyreMemoryPressureLevel) async {}
    func flushStorage() async {}
    func registerCapability(_ provider: any FyreCapabilityProvider) async {}
    func unregisterCapability(id: String) async {}
}

@Observable
@MainActor
private final class TextSize {
    var value: DynamicTypeSize

    init(_ value: DynamicTypeSize) {
        self.value = value
    }
}

/// An app that opens its tab itself, and shows it once it is open.
private struct AppWithOwnTab: View {
    let engine: FyreEngine
    let url: URL
    @State private var session: FyreTabSession?

    var body: some View {
        SwiftUI.Group {
            if let session {
                FyreView(session: session)
            } else {
                Color.clear
            }
        }
        .task { session = try? await engine.openTab(url: url) }
    }
}

/// A tab that opens without a view takes the colors and the size of the front window. So these tests need an app without
/// any other window, which the trait takes care of.
@Suite("What the first request for a page says about the device", .oneAtATime)
@MainActor
struct FirstRequestTests {
    private let host = ForgetfulHost()
    private let engine: FyreEngine
    private let url = URL(string: "https://fyre.local/start")!
    /// Higher than wide.
    private let size = CGSize(width: 300, height: 500)

    init() {
        engine = FyreEngine(host: host)
    }

    @Test("A tab that opens before there is a window follows the app", arguments: [FyreColorScheme.light, .dark])
    func appWithoutWindow(colorScheme: FyreColorScheme) async throws {
        NSApplication.shared.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        defer { NSApplication.shared.appearance = nil }

        _ = try await engine.openTab(url: url)

        #expect(host.requests.map(\.?.colorScheme) == [colorScheme])
        await engine.shutdown()
    }

    @Test("A tab that the app opens follows its window, which can be dark while the Mac is light", arguments: [false, true])
    func appOpensTab(engineRunsAlready: Bool) async throws {
        NSApplication.shared.appearance = NSAppearance(named: .aqua)
        defer { NSApplication.shared.appearance = nil }
        if engineRunsAlready { try await engine.start() }
        let textSize = TextSize(.large)
        let window = HostedWindow(
            AppWithOwnTab(engine: engine, url: url).modifier(DarkApp(textSize: textSize)),
            size: size
        )
        defer { window.close() }

        try await expectDarkPortraitRequest(textSize: textSize)
    }

    @Test("A tab that FyreView opens follows the view", arguments: [false, true])
    func viewOpensTab(engineRunsAlready: Bool) async throws {
        if engineRunsAlready { try await engine.start() }
        let textSize = TextSize(.accessibility2)
        let window = HostedWindow(
            FyreView(url: url, engine: engine)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "ar_EG"))
                .modifier(DarkApp(textSize: textSize)),
            size: size
        )
        defer { window.close() }

        #expect(await waitUntil { !host.requests.isEmpty })
        let profile = try #require(host.requests.first ?? nil)
        #expect(profile.dynamicType == "accessibility2")
        #expect(profile.layoutDirection == .rtl)
        #expect(profile.locale == "ar-EG")
        try await expectDarkPortraitRequest(textSize: textSize)
    }

    @Test("What a page asks for with preferredColorScheme is not the wish of the user", arguments: [FyreColorScheme.light, .dark])
    func pageAsksForColorScheme(user: FyreColorScheme) async throws {
        let other: FyreColorScheme = user == .dark ? .light : .dark
        func appearance(_ scheme: FyreColorScheme) -> NSAppearance? {
            NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        }
        NSApplication.shared.appearance = appearance(user)
        defer { NSApplication.shared.appearance = nil }
        let tab = try await TestTab(.plain("<Text>Film</Text>"))
        // As the window of an app, it follows the app.
        tab.window.window.appearance = nil
        var heard: FyreColorScheme? { tab.host.clientProfileHistory.last?.profile.colorScheme }
        var shown: NSAppearance.Name? { tab.window.window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) }
        #expect(await waitUntil { heard == user })

        let before = tab.host.clientProfileHistory.count
        let asking = "<Text style='preferredColorScheme(.\(other))'>Film</Text>"
        try tab.show(.plain(asking), key: "home", index: 0)
        #expect(await waitUntil { shown == appearance(other)?.name })
        await tab.settle()
        #expect(tab.host.clientProfileHistory.dropFirst(before).allSatisfy { $0.profile.colorScheme == user })
        // The next tab does not take it from the window either.
        let next = try await tab.engine.openTab()
        #expect(next.clientProfile.colorScheme == user)
        await tab.engine.closeTab(next)

        // The user changes it in the system.
        NSApplication.shared.appearance = appearance(other)
        #expect(await waitUntil { heard == other })
        NSApplication.shared.appearance = appearance(user)
        #expect(await waitUntil { heard == user })

        try tab.show(.plain("<Text>Film</Text>"), key: "home", index: 0)
        #expect(await waitUntil { shown == appearance(user)?.name && heard == user })
        // SwiftUI can still show what the page had asked for. The user's choice counts also if it is the same.
        NSApplication.shared.appearance = appearance(other)
        #expect(await waitUntil { heard == other })
        await tab.close()
    }

    @Test("The profile says which colors the screen of its window shows, also when the window moves to another one")
    func colorsOfTheScreen() async throws {
        let other = WindowOnAnyScreen(size: size, showsP3: true)
        other.orderBack(nil)
        defer { other.close() }
        let window = WindowOnAnyScreen(size: size, showsP3: false)
        window.contentView = NSHostingView(rootView: FyreView(url: url, engine: engine))
        window.orderBack(nil)
        defer { window.close() }
        #expect(await waitUntil { !host.requests.isEmpty })
        #expect(host.requests.first??.displayGamut == .srgb)

        window.showsP3 = true
        NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: window)
        #expect(await waitUntil { host.profiles.last?.displayGamut == .p3 })
        await engine.shutdown()
    }

    @Test("A page hears of the refresh rate when its window moves to another screen")
    func refreshRateOfTheScreen() async throws {
        let window = WindowOnAnyScreen(size: size, showsP3: true)
        window.contentView = NSHostingView(rootView: FyreView(url: url, engine: engine))
        window.orderBack(nil)
        defer { window.close() }
        #expect(await waitUntil { !host.refreshRates.isEmpty })

        for refreshRate in [24, 144] {
            window.moveToScreen(refreshRate: refreshRate)
            #expect(await waitUntil { host.refreshRates.last == Double(refreshRate) })
        }
        await engine.shutdown()
    }

    @Test("What the app said while the engine was not running reaches the first request")
    func restartedEngine() async throws {
        _ = try await engine.openTab(url: url)
        await engine.shutdown()

        var profile = FyreClientProfile.currentSystemDefault()
        profile.colorScheme = .dark
        profile.dynamicType = "accessibility2"
        engine.setClientProfile(profile)

        for _ in 1...2 {
            _ = try await engine.openTab(url: url)
            #expect(host.requests == [profile])
            await engine.shutdown()
        }
    }

    /// Checks the first request, and that the page view did not correct it later.
    private func expectDarkPortraitRequest(textSize: TextSize) async throws {
        #expect(await waitUntil { !host.requests.isEmpty })
        var profile = try #require(host.requests.first ?? nil)
        #expect(profile.colorScheme == .dark)
        #expect(profile.orientation == .portrait)

        textSize.value = .xSmall
        profile.dynamicType = "xSmall"
        #expect(await waitUntil { host.profiles.last?.dynamicType == "xSmall" })
        #expect(host.profiles == [profile])
        await engine.shutdown()
    }
}

private final class WindowOnAnyScreen: NSWindow {
    private final class AnyScreen: NSScreen {
        let refreshRate: Int

        init(refreshRate: Int) {
            self.refreshRate = refreshRate
            super.init()
        }

        override var maximumFramesPerSecond: Int { refreshRate }
        override var deviceDescription: [NSDeviceDescriptionKey: Any] { NSScreen.main?.deviceDescription ?? [:] }
    }

    var showsP3: Bool
    private var newScreen: AnyScreen?

    init(size: CGSize, showsP3: Bool) {
        self.showsP3 = showsP3
        super.init(
            contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        isReleasedWhenClosed = false
    }

    override var screen: NSScreen? { newScreen ?? super.screen }
    override func canRepresent(_ gamut: NSDisplayGamut) -> Bool { gamut == .sRGB || showsP3 }

    func moveToScreen(refreshRate: Int) {
        newScreen = AnyScreen(refreshRate: refreshRate)
        NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: self)
        // To draw, AppKit needs a real one.
        newScreen = nil
    }
}

private struct DarkApp: ViewModifier {
    let textSize: TextSize

    func body(content: Content) -> some View {
        content
            .dynamicTypeSize(textSize.value)
            .preferredColorScheme(.dark)
            // A `HostedWindow` turns Reduce Motion off. But a tab that opens without a view asks this Mac.
            .environment(\._accessibilityReduceMotion, NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}
#endif
