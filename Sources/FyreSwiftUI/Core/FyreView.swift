import Foundation
import Observation
import os
import SwiftUI
import Synchronization
import FyreBridge

/// Reports the layout frame (in global hosting coordinates) of the startup Retry button
/// when `FyreView` is presenting its startup error fallback.
struct FyreStartupRetryFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = nextValue() ?? value
    }
}

/// Reference-counted lifecycle owner for a `FyreView(url:engine:)`-managed session.
///
/// Stored in SwiftUI `@State` so transient `.onDisappear` transitions (tab switches,
/// navigation pushes, window miniaturization) keep the session alive while permanent
/// view-identity destruction closes the tab cleanly via an uncancelled `@MainActor` task.
@Observable
@MainActor
private final class OwnedSessionBox {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    private struct Storage: @unchecked Sendable {
        var engine: FyreEngine?
        var session: FyreTabSession?
    }

    @ObservationIgnored
    private let storageLock = Mutex(Storage())

    var session: FyreTabSession?

    init() {}

    func adopt(_ newSession: FyreTabSession?, engine: FyreEngine) -> FyreTabSession? {
        let previous = session
        storageLock.withLock { storage in
            storage.engine = engine
            storage.session = newSession
        }
        session = newSession
        return previous
    }

    deinit {
        let (engine, sessionToClose) = storageLock.withLock { storage -> (FyreEngine?, FyreTabSession?) in
            let pair = (storage.engine, storage.session)
            storage.engine = nil
            storage.session = nil
            return pair
        }
        if let engine, let sessionToClose {
            Task { @MainActor in
                await engine.endTab(sessionToClose, promptUnload: true)
            }
        }
    }
}

/// Shows a page, and all pages that the user opens from there.
///
/// It can be anywhere in an app: in a window, on a sheet, in a tab, or in a `NavigationStack`.
@MainActor
public struct FyreView: View {
    private struct OpenTaskID: Hashable {
        let address: FyreWindowAddress
        let retryNonce: UInt64
    }

    private let engine: FyreEngine
    private let url: URL?
    /// The window of this view, if a page has opened it.
    private var window: FyreWindowOpenRequest?
    private let isScriptClosable: Bool
    private let externalSession: FyreTabSession?
    private let loadingIndicatorDelay: Duration
    private let explicitReachability: FyreReachabilityMonitor?
    private let deepLinkConfiguration: FyreDeepLinkConfiguration?
    private let autoReloadOnReconnect: Bool
    /// The page or the opened view that this view shows in a stack of the app, where each has a `FyreView` of its own. `nil`
    /// stands for the first page.
    private var item: FyreStackItem?
    /// The namespace of the first of these views, so that a photo can grow into the next page.
    private var sharedNamespace: Namespace.ID?

    @State private var ownedSessionBox = OwnedSessionBox()
    @State private var startupError: String?
    @State private var showLoadingIndicator: Bool = false
    @State private var openGeneration: UInt64 = 0
    @State private var activeOpenGeneration: UInt64?
    @State private var retryNonce: UInt64 = 0
    @State private var lastAppliedAddress: FyreWindowAddress?
    @State private var pendingDeepLinkURL: URL?
    @State private var lastViewportSize: CGSize = .zero
    @State private var lastSafeAreaInsets: EdgeInsets = EdgeInsets()
    @State private var keyboardHeight: Double = 0
    @State private var display = FyreDisplay.current
    @State private var windowProfile: FyreClientProfile?
    #if os(macOS)
    /// Whether other windows are in front of all of its window. `scenePhase` does not say that.
    @State private var isCovered = false
    #endif

    @Namespace private var fyreNamespace

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @Environment(\.fyreReachabilityMonitor) private var environmentReachability

    /// Creates a `FyreView` that opens and manages its own ``FyreTabSession`` on `engine`.
    ///
    /// `loadingIndicatorDelay` suppresses transient Frame-0 spinner flashes for fast local,
    /// cached, or preloaded documents while still showing a `ProgressView` if initial loading
    /// takes noticeable time.
    ///
    /// `isScriptClosable` lets the page close its window, or the sheet of the app around it, with `window.close()`. For a window
    /// that a script has opened, use ``init(window:engine:loadingIndicatorDelay:reachability:deepLinkConfiguration:autoReloadOnReconnect:)``.
    public init(
        url: URL?,
        engine: FyreEngine,
        isScriptClosable: Bool = false,
        loadingIndicatorDelay: Duration = .milliseconds(150),
        reachability: FyreReachabilityMonitor? = nil,
        deepLinkConfiguration: FyreDeepLinkConfiguration? = nil,
        autoReloadOnReconnect: Bool = false
    ) {
        self.engine = engine
        self.url = url
        self.isScriptClosable = isScriptClosable
        self.externalSession = nil
        self.loadingIndicatorDelay = loadingIndicatorDelay
        self.explicitReachability = reachability
        self.deepLinkConfiguration = deepLinkConfiguration
        self.autoReloadOnReconnect = autoReloadOnReconnect
    }

    /// Shows the page of a window that a script has opened with `window.open`. The script can also close it, and open further ones.
    ///
    /// ```swift
    /// WindowGroup(id: "page", for: FyreWindowOpenRequest.self) { $request in
    ///     if let request { FyreView(window: request, engine: engine) }
    /// }
    /// ```
    public init(
        window request: FyreWindowOpenRequest,
        engine: FyreEngine,
        loadingIndicatorDelay: Duration = .milliseconds(150),
        reachability: FyreReachabilityMonitor? = nil,
        deepLinkConfiguration: FyreDeepLinkConfiguration? = nil,
        autoReloadOnReconnect: Bool = false
    ) {
        self.init(
            url: request.url, engine: engine, isScriptClosable: true, loadingIndicatorDelay: loadingIndicatorDelay,
            reachability: reachability, deepLinkConfiguration: deepLinkConfiguration, autoReloadOnReconnect: autoReloadOnReconnect
        )
        window = request
    }

    /// Creates a `FyreView` bound to an existing, caller-managed ``FyreTabSession``.
    public init(
        session: FyreTabSession,
        reachability: FyreReachabilityMonitor? = nil,
        deepLinkConfiguration: FyreDeepLinkConfiguration? = nil,
        autoReloadOnReconnect: Bool = false
    ) {
        self.engine = session.engine
        self.url = nil
        self.isScriptClosable = false
        self.externalSession = session
        self.loadingIndicatorDelay = .milliseconds(150)
        self.explicitReachability = reachability
        self.deepLinkConfiguration = deepLinkConfiguration
        self.autoReloadOnReconnect = autoReloadOnReconnect
    }

    private var activeSession: FyreTabSession? {
        externalSession ?? ownedSessionBox.session
    }

    /// What the app or a page wants to see here.
    private var address: FyreWindowAddress { window.map(engine.address) ?? FyreWindowAddress(url: url) }

    private var activeReachability: FyreReachabilityMonitor? {
        explicitReachability ?? environmentReachability
    }

    /// Whether the user sees the page of this view. Only then it speaks for the tab.
    private func isInFront(_ session: FyreTabSession) -> Bool { session.itemInFront == item }

    /// The view for a page further up in a stack of the app.
    private func view(for item: FyreStackItem, in session: FyreTabSession) -> FyreView {
        var view = FyreView(session: session, reachability: activeReachability, autoReloadOnReconnect: autoReloadOnReconnect)
        view.item = item
        view.sharedNamespace = sharedNamespace ?? fyreNamespace
        return view
    }

    public var body: some View {
        StackOfApp(session: activeSession, item: item, nextView: view, content: tab)
    }

    private func tab(in place: PlaceInApp) -> some View {
        SwiftUI.Group {
            if let session = activeSession {
                sessionContent(for: session, in: place)
                    .id(session.id)
            } else {
                FyreStartupLifecycleContentView(
                    engine: engine,
                    initialURL: address.url,
                    startupError: startupError,
                    showLoadingIndicator: showLoadingIndicator,
                    isOpening: activeOpenGeneration != nil,
                    reachability: activeReachability,
                    autoReloadOnReconnect: autoReloadOnReconnect,
                    onRetry: {
                        retryNonce &+= 1
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onEveryGeometryChange(for: CGSize.self) { proxy in
                    proxy.size
                } action: { newSize in
                    lastViewportSize = newSize
                }
            }
        }
        .modifier(
            FyreWindowProfileModifier(
                session: activeSession.flatMap { isInFront($0) ? $0 : nil }, viewportSize: lastViewportSize, display: $display
            ) { profile in
                windowProfile = profile
            }
        )
        .modifier(
            FyreOptionalDeepLinkModifier(
                configuration: deepLinkConfiguration,
                activeSession: activeSession,
                onDeferredURL: { deferredURL in
                    pendingDeepLinkURL = deferredURL
                }
            )
        )
        .task(every: OpenTaskID(address: address, retryNonce: retryNonce)) {
            guard externalSession == nil else { return }
            let address = address
            if let startupOrigin = FyreLifecycleTemplateStore.originKey(for: address.url) {
                engine.lifecycleTemplates.preloadOrigin(startupOrigin)
            }
            if let existing = ownedSessionBox.session {
                if address != lastAppliedAddress {
                    lastAppliedAddress = address
                    if let url = address.url {
                        existing.navigate(to: url)
                    }
                }
                return
            }
            await openOwnedTab(for: address)
        }
    }

    @ViewBuilder
    private func sessionContent(for session: FyreTabSession, in place: PlaceInApp) -> some View {
        let namespace = sharedNamespace ?? fyreNamespace
        FyreRootDocumentView(
            session: session,
            place: place,
            item: item,
            reachability: activeReachability,
            autoReloadOnReconnect: autoReloadOnReconnect
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onEveryChange(of: place, initial: true) { session.placeInApp = place }
        .modifier(FyreModalPresenter(session: session, item: item))
        .fyreSessionEnvironment(session, namespace: namespace)
        .environment(\.navigationTransitionNamespace, namespace)
        #if os(iOS) || os(visionOS)
        .modifier(FyreFallbackEditModeModifier())
        #endif
        .modifier(FyreVoiceOverFocusModifier(session: session))
        .onEveryGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            lastViewportSize = newSize
            updateViewport(for: session, size: newSize)
        }
        .background {
            ViewTracker(measurement: session.measurement) { event, view in
                guard event == .moved else { return }
                session.originInWindow = view.frame.map { CGPoint(x: $0.x, y: $0.y) } ?? .zero
            }
        }
        .onEveryGeometryChange(for: EdgeInsets.self) { proxy in
            proxy.safeAreaInsets
        } action: { newInsets in
            lastSafeAreaInsets = newInsets
            syncCSSEnv(for: session, safeArea: newInsets)
        }
        .onEveryChange(of: [displayScale, display.refreshRateHz]) { _, _ in
            if lastViewportSize.width > 0 || lastViewportSize.height > 0 {
                updateViewport(for: session, size: lastViewportSize)
            }
        }
        .onEveryChange(of: dynamicTypeSize) { _, _ in
            syncCSSEnv(for: session, safeArea: lastSafeAreaInsets)
        }
        .onEveryChange(of: layoutDirection) { _, _ in
            syncCSSEnv(for: session, safeArea: lastSafeAreaInsets)
        }
        .onAppear {
            syncCSSEnv(for: session, safeArea: lastSafeAreaInsets)
            session.noteFyreViewMounted(true)
            reportVisibility(of: session, in: scenePhase)
        }
        .onDisappear {
            session.noteFyreViewMounted(false)
            reportVisibility(of: session, in: scenePhase)
        }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            guard let window = note.object as? NSWindow, window === session.window else { return }
            isCovered = !window.occlusionState.contains(.visible)
        }
        .onEveryChange(of: isCovered) { reportVisibility(of: session, in: scenePhase) }
        #endif
        .onEveryChange(of: scenePhase) { _, newPhase in
            reportVisibility(of: session, in: newPhase)
            if newPhase == .background {
                engine.flushStorage()
            }
        }
        .onEveryChange(of: isInFront(session)) {
            updateViewport(for: session, size: lastViewportSize)
            syncCSSEnv(for: session, safeArea: lastSafeAreaInsets)
        }
        #if os(iOS)
        .background {
            // The area of the page goes on under the bars, and the insets count from there, too.
            FyreKeyboardReader(height: $keyboardHeight).ignoresSafeArea()
        }
        .onEveryChange(of: keyboardHeight) {
            syncCSSEnv(for: session, safeArea: lastSafeAreaInsets)
        }
        #endif
        .modifier(FyreDialogPresenter(session: session, isPage: true))
        .modifier(FyreSurroundings(session: session, item: item))
        .modifier(FyreOutsideAddressModifier(session: session))
        .opensFurtherWindows(session: session, window: window)
        #if DEBUG
        .overlay {
            FyreNodeHighlightOverlay(session: session)
        }
        .overlay(alignment: .bottom) {
            FyreDiagnosticsOverlay(session: session)
        }
        #endif
    }

    private func openOwnedTab(for address: FyreWindowAddress) async {
        let url = address.url
        if let startupOrigin = FyreLifecycleTemplateStore.originKey(for: url) {
            engine.lifecycleTemplates.preloadOrigin(startupOrigin)
        }
        openGeneration &+= 1
        let generation = openGeneration
        activeOpenGeneration = generation
        startupError = nil
        showLoadingIndicator = false

        let delay = loadingIndicatorDelay
        let spinnerTask: Task<Void, Never>?
        if delay <= .zero {
            showLoadingIndicator = true
            spinnerTask = nil
        } else {
            spinnerTask = Task { @MainActor in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                if activeSession == nil && startupError == nil && openGeneration == generation {
                    showLoadingIndicator = true
                }
            }
        }

        defer {
            spinnerTask?.cancel()
            if openGeneration == generation {
                showLoadingIndicator = false
            }
            if activeOpenGeneration == generation {
                activeOpenGeneration = nil
            }
        }

        do {
            let opened = try await engine.openTab(url: url, isScriptClosable: isScriptClosable) { windowProfile }
            guard !Task.isCancelled, openGeneration == generation else {
                let engineToClose = engine
                Task { @MainActor in
                    await engineToClose.closeTab(opened)
                }
                return
            }
            let previous = ownedSessionBox.adopt(opened, engine: engine)
            if let previous, previous !== opened {
                let engineToClose = engine
                Task { @MainActor in
                    await engineToClose.closeTab(previous)
                }
            }
            lastAppliedAddress = address
            startupError = nil
            if let deferredURL = pendingDeepLinkURL, let deepLinkConfiguration {
                pendingDeepLinkURL = nil
                FyreDeepLinkRouter(configuration: deepLinkConfiguration).handle(deferredURL, session: opened)
            }
        } catch is CancellationError {
            return
        } catch {
            guard openGeneration == generation else { return }
            let description = error.localizedDescription
            FyreLoggers.navigation.error("Failed to open tab at \(url?.schemeAndHost ?? "<none>", privacy: .public): \(description, privacy: .private)")
            startupError = description
        }
    }

    /// Tells the page whether the user can see it.
    private func reportVisibility(of session: FyreTabSession, in phase: ScenePhase) {
        #if os(macOS)
        let isCovered = isCovered
        #else
        let isCovered = false
        #endif
        session.setVisibility(session.isMountedInFyreView && phase == .active && !isCovered)
    }

    private func updateViewport(for session: FyreTabSession, size: CGSize) {
        let rawWidth = Double(size.width)
        let rawHeight = Double(size.height)
        guard rawWidth.isFinite, rawHeight.isFinite, isInFront(session) else { return }

        let rawScale = Double(displayScale)
        let safeScale = (rawScale.isFinite && rawScale > 0) ? rawScale : 1.0
        let metrics = FyreViewportMetrics(
            width: max(0, rawWidth),
            height: max(0, rawHeight),
            scaleFactor: safeScale,
            refreshRateHz: display.refreshRateHz
        )
        session.setViewport(metrics)
    }

    private func syncCSSEnv(for session: FyreTabSession, safeArea: EdgeInsets) {
        guard isInFront(session) else { return }
        func safeNonNegative(_ value: CGFloat) -> Double {
            let d = Double(value)
            return d.isFinite ? max(0, d) : 0
        }
        let leading = safeNonNegative(safeArea.leading)
        let trailing = safeNonNegative(safeArea.trailing)
        let isRTL = (layoutDirection == .rightToLeft)
        let env = FyreCSSEnv(
            safeAreaTop: safeNonNegative(safeArea.top),
            safeAreaRight: isRTL ? leading : trailing,
            safeAreaBottom: safeNonNegative(safeArea.bottom),
            safeAreaLeft: isRTL ? trailing : leading,
            keyboardHeight: keyboardHeight
        )
        session.setCSSEnv(env)
    }
}

// MARK: - Isolated Child Views & Presenters

/// Tells the session what its window looks like: orientation, size classes, color scheme, contrast, Reduce Motion,
/// Dynamic Type, locale and everything else of the ``FyreClientProfile``.
@MainActor
private struct FyreWindowProfileModifier: ViewModifier {
    let session: FyreTabSession?
    let viewportSize: CGSize
    @Binding var display: FyreDisplay
    let onChange: @MainActor (FyreClientProfile) -> Void

    /// What the page asks for with `preferredColorScheme`. Then the window shows that, and not what the user has chosen.
    @State private var pageScheme: ColorScheme?
    /// What the user has chosen, in the system or in the app. It stays while the page asks for something else.
    @State private var userScheme: ColorScheme?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @Environment(\.displayScale) private var displayScale
    @Environment(\.fyreSpatialMode) private var fyreSpatialMode
    #if !os(macOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    private var computedProfile: FyreClientProfile {
        var profile = FyreClientProfile.currentSystemDefault(
            spatial: fyreSpatialMode,
            locale: locale,
            timeZone: timeZone
        )

        if viewportSize.width.isFinite, viewportSize.height.isFinite,
           viewportSize.width > 0, viewportSize.height > 0 {
            profile.orientation = viewportSize.width >= viewportSize.height ? .landscape : .portrait
        } else if let session {
            profile.orientation = session.clientProfile.orientation
        }

        #if !os(macOS)
        if let horizontalSizeClass {
            profile.horizontalSizeClass = horizontalSizeClass == .compact ? .compact : .regular
        }
        if let verticalSizeClass {
            profile.verticalSizeClass = verticalSizeClass == .compact ? .compact : .regular
        }
        #endif

        let rawScale = Double(displayScale)
        if rawScale.isFinite && rawScale > 0 {
            profile.displayScale = rawScale
        }

        profile.displayGamut = display.gamut
        profile.colorScheme = (userScheme ?? colorScheme) == .dark ? .dark : .light
        profile.contrast = (colorSchemeContrast == .increased) ? .increased : .standard
        profile.reducedMotion = reduceMotion
        profile.reducedTransparency = reduceTransparency
        profile.dynamicType = FyreClientProfile.dynamicTypeName(for: dynamicTypeSize)
        profile.boldText = (legibilityWeight == .bold)
        profile.layoutDirection = (layoutDirection == .rightToLeft) ? .rtl : .ltr
        profile.calendar = FyreClientProfile.canonicalCalendarName(calendar.identifier)

        return profile
    }

    func body(content: Content) -> some View {
        let profile = computedProfile
        content
            .onPreferenceChange(PreferredColorSchemeKey.self) { pageScheme = $0 }
            .onEveryChange(of: colorScheme, initial: true) { old, scheme in
                // The first value counts also if a page asks already, because the window follows the page only later.
                if userScheme == nil || (pageScheme == nil && old != scheme) { userScheme = scheme }
            }
            #if os(macOS)
            .onReceive(NSApplication.shared.publisher(for: \.effectiveAppearance).dropFirst()) { appearance in
                userChoseInSystem(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light)
            }
            #endif
            .onAppear { report(profile) }
            .onEveryChange(of: profile) { report(profile) }
            .onEveryChange(of: session?.id) { report(profile) }
            #if !os(watchOS)
            .background {
                FyreDisplayReader { display = $0 }
            }
            #endif
            #if os(iOS) || os(tvOS)
            .background {
                FyreSystemColorSchemeReader(onChange: userChoseInSystem)
            }
            #endif
    }

    /// SwiftUI does not say what the user chooses while a page asks for something else. It can also still show that
    /// after the page has stopped asking.
    private func userChoseInSystem(_ scheme: ColorScheme) {
        if pageScheme != nil || userScheme != colorScheme { userScheme = scheme }
    }

    private func report(_ profile: FyreClientProfile) {
        onChange(profile)
        session?.setClientProfile(profile)
    }
}

/// Moves VoiceOver to the element that has the focus of the page.
///
/// The page does not hear where VoiceOver goes. In a browser that is no focus either, and a text field would lose the
/// keyboard.
@MainActor
private struct FyreVoiceOverFocusModifier: ViewModifier {
    let session: FyreTabSession

    @AccessibilityFocusState private var accessibilityFocusedNodeID: FyreNodeID?

    private var hasModalOverlay: Bool { !session.shownModals.isEmpty || session.activeDialog != nil }

    func body(content: Content) -> some View {
        content
            .environment(\.fyreAccessibilityFocus, $accessibilityFocusedNodeID)
            .onEveryChange(of: hasModalOverlay ? nil : session.store.focusRequest, initial: true) { _, request in
                // When the user moves the focus, VoiceOver stays where it is.
                if request != nil || hasModalOverlay { accessibilityFocusedNodeID = request?.voiceOverNodeID }
            }
    }
}

/// Conditionally attaches `.onOpenURL` deep-link routing only when a
/// ``FyreDeepLinkConfiguration`` is supplied to ``FyreView``.
@MainActor
private struct FyreOptionalDeepLinkModifier: ViewModifier {
    let configuration: FyreDeepLinkConfiguration?
    let activeSession: FyreTabSession?
    let onDeferredURL: @MainActor (URL) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if let configuration {
            content.onOpenURL { url in
                if let activeSession {
                    FyreDeepLinkRouter(configuration: configuration).handle(url, session: activeSession)
                } else {
                    // The own sites are known once the tab is open.
                    onDeferredURL(url)
                }
            }
        } else {
            content
        }
    }
}

/// Isolates cold-start lifecycle template observation (`engine.lifecycleTemplates.revision`)
/// and startup fallback UI while `FyreView` has not yet opened a ``FyreTabSession``.
@MainActor
private struct FyreStartupLifecycleContentView: View {
    let engine: FyreEngine
    let initialURL: URL?
    let startupError: String?
    let showLoadingIndicator: Bool
    let isOpening: Bool
    let reachability: FyreReachabilityMonitor?
    let autoReloadOnReconnect: Bool
    let onRetry: @MainActor () -> Void

    private var startupOrigin: String? {
        FyreLifecycleTemplateStore.originKey(for: initialURL)
    }

    private func resolveStartupTemplate() -> FyreLifecycleTemplate? {
        let _ = engine.lifecycleTemplates.revision
        let origin = startupOrigin
        if startupError != nil {
            let kind: FyreLifecycleTemplateKind = (reachability?.isConnected == false)
                ? .disconnected
                : .error
            return engine.lifecycleTemplates.template(for: kind, origin: origin)
        }
        if isOpening {
            return engine.lifecycleTemplates.template(for: .connecting, origin: origin)
                ?? engine.lifecycleTemplates.template(for: .launch, origin: origin)
        }
        return engine.lifecycleTemplates.template(for: .launch, origin: origin)
    }

    @ViewBuilder
    private var startupFallbackView: some View {
        if let startupError {
            SwiftUI.ContentUnavailableView {
                SwiftUI.Label(.ofClient("Unable to Load Page"), systemImage: "exclamationmark.triangle")
            } description: {
                SwiftUI.Text(startupError)
            } actions: {
                SwiftUI.Button(.ofClient("Retry")) {
                    onRetry()
                }
                .accessibilityIdentifier("fyre.startup.retry")
                .disabled(isOpening)
                .background {
                    SwiftUI.GeometryReader { proxy in
                        SwiftUI.Color.clear.preference(
                            key: FyreStartupRetryFramePreferenceKey.self,
                            value: proxy.frame(in: .global)
                        )
                    }
                }
            }
        } else if showLoadingIndicator {
            SwiftUI.ProgressView()
        } else {
            SwiftUI.Color.clear
        }
    }

    var body: some View {
        let startupTemplate = resolveStartupTemplate()
        let suppressOfflinePill = startupTemplate?.kind == .disconnected

        SwiftUI.Group {
            if let startupTemplate {
                FyreLifecycleTemplateView(
                    template: startupTemplate,
                    engine: engine,
                    session: nil,
                    hasRenderedBody: false,
                    context: FyreLifecycleRenderContext(
                        errorMessage: startupError,
                        statusCode: nil,
                        url: initialURL
                    ),
                    onAction: { action in
                        switch action {
                        case .retry, .reload:
                            onRetry()
                        case .back:
                            break
                        }
                    }
                )
            } else if engine.lifecycleTemplates.isUnread(startupOrigin) {
                SwiftUI.Color.clear
            } else {
                startupFallbackView
            }
        }
        .overlay(alignment: .top) {
            if let reachability {
                FyreStartupOfflineBannerView(
                    engine: engine,
                    reachability: reachability,
                    hasStartupError: startupError != nil,
                    autoReloadOnReconnect: autoReloadOnReconnect,
                    suppressBanner: suppressOfflinePill,
                    onRetry: onRetry
                )
            }
        }
    }
}

/// Renders the live document root (or empty-root lifecycle / navigation error view) without
/// forcing `FyreView.body` to re-evaluate when the DOM root, lifecycle templates, or
/// connection/navigation errors update.
@MainActor
private struct FyreRootDocumentView: View {
    let session: FyreTabSession
    let place: PlaceInApp
    let item: FyreStackItem?
    let reachability: FyreReachabilityMonitor?
    let autoReloadOnReconnect: Bool

    private var lifecycleContext: FyreLifecycleRenderContext {
        let errorMessage: String?
        if let failureMessage = session.lastNavigationFailure?.message {
            errorMessage = failureMessage
        } else if let navError = session.lastNavigationError {
            errorMessage = navError
        } else if case let .disconnected(reason) = session.connectionState {
            errorMessage = reason
        } else {
            errorMessage = nil
        }
        return FyreLifecycleRenderContext(
            errorMessage: errorMessage,
            statusCode: session.lastNavigationFailure?.statusCode,
            url: session.lastNavigationFailure?.url ?? session.lastFailedNavigationURL
        )
    }

    private func handleLifecycleAction(_ action: FyreLifecycleLocalAction) {
        switch action {
        case .retry:
            session.retry()
        case .reload:
            session.reload()
        case .back:
            if session.hasRenderedBody,
               session.lastNavigationFailure != nil
                || session.lastNavigationError != nil
                || session.connectionState != .connected
            {
                session.clearNavigationError()
            } else {
                session.goBack()
            }
        }
    }

    private func resolveActiveBodyLifecycleTemplate() -> FyreLifecycleTemplate? {
        let _ = session.engine.lifecycleTemplates.revision
        guard let lifecycleKind = session.connectionState.lifecycleTemplateKind else {
            return nil
        }
        return session.engine.lifecycleTemplates.template(
            for: lifecycleKind,
            origin: session.activeOrigin
        )
    }

    private func resolveColdStartLifecycleTemplate() -> FyreLifecycleTemplate? {
        let _ = session.engine.lifecycleTemplates.revision
        let kind = session.connectionState.lifecycleTemplateKind ?? .connecting
        if kind == .connecting {
            return session.engine.lifecycleTemplates.template(
                for: .connecting,
                origin: session.activeOrigin
            ) ?? session.engine.lifecycleTemplates.template(
                for: .launch,
                origin: session.activeOrigin
            )
        }
        return session.engine.lifecycleTemplates.template(
            for: kind,
            origin: session.activeOrigin
        )
    }

    @ViewBuilder
    private var documentBody: some View {
        if session.hasRenderedBody {
            if place == .outside {
                ClientNavigationStack(session: session).modifier(ChangesInPlace(session: session))
            } else {
                PageInStackOfApp(session: session, item: item)
            }
        } else if let template = resolveColdStartLifecycleTemplate() {
            FyreLifecycleTemplateView(
                template: template,
                engine: session.engine,
                session: session,
                hasRenderedBody: false,
                context: lifecycleContext,
                onAction: handleLifecycleAction
            )
        } else if session.engine.lifecycleTemplates.isUnread(session.activeOrigin) {
            SwiftUI.Color.clear
        } else if let error = session.lastNavigationError {
            FailedPageView(
                message: error, appLocale: session.appLocale, retry: { session.retry() },
                goBack: session.navigation.path.isEmpty ? nil : { session.goBack() }
            )
        } else if session.connectionState == .connecting {
            SwiftUI.ProgressView()
        } else {
            SwiftUI.Color.clear
        }
    }

    var body: some View {
        let next = session.navigation.nextScreen
        // If the page of the next screen has failed, that says so itself.
        let activeBodyTemplate = session.hasRenderedBody && next?.failure == nil ? resolveActiveBodyLifecycleTemplate() : nil
        let isCovered = !session.hasRenderedBody || activeBodyTemplate?.presentation == .replace
            || session.pageBelowSheets.isFrozen || next?.coversPage == true || session.itemInFront != item

        documentBody
            // VoiceOver does not find it then, and on visionOS, it would shine through the screen above.
            .opacity(activeBodyTemplate?.presentation == .replace ? 0 : 1)
            // The screens below cover all the space that the page could use, however little it shows.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(PageKeyboardModifier(session: session, isPage: true, isCovered: isCovered))
            .modifier(PagePointerModifier(session: session, isCovered: isCovered))
            .overlay {
                if let template = activeBodyTemplate, template.presentation == .replace {
                    FyreLifecycleTemplateView(
                        template: template,
                        engine: session.engine,
                        session: session,
                        hasRenderedBody: true,
                        context: lifecycleContext,
                        onAction: handleLifecycleAction
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
                    .contentShape(SwiftUI.Rectangle())
                }
            }
            .overlay(alignment: .top) {
                SwiftUI.VStack(spacing: 0) {
                    if let reachability {
                        FyreOfflineBannerView(
                            session: session,
                            reachability: reachability,
                            autoReloadOnReconnect: autoReloadOnReconnect
                        )
                    }
                    if session.hasRenderedBody {
                        if let template = activeBodyTemplate, template.presentation != .replace {
                            FyreLifecycleTemplateView(
                                template: template,
                                engine: session.engine,
                                session: session,
                                hasRenderedBody: true,
                                context: lifecycleContext,
                                onAction: handleLifecycleAction
                            )
                        } else if activeBodyTemplate == nil, next?.failure == nil {
                            FyreNavigationErrorOverlay(session: session)
                        }
                    }
                }
            }
    }
}

/// Non-blocking inline navigation error banner that isolates `lastNavigationError` observation.
@MainActor
private struct FyreNavigationErrorOverlay: View {
    let session: FyreTabSession

    var body: some View {
        if let error = session.lastNavigationError {
            SwiftUI.HStack(spacing: 10) {
                SwiftUI.Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                SwiftUI.Text(error)
                    .font(.caption)
                    .lineLimit(2)
                    .foregroundStyle(.primary)
                SwiftUI.Spacer(minLength: 8)
                SwiftUI.Button(.ofClient("Retry")) {
                    session.retry()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                SwiftUI.Button {
                    session.clearNavigationError()
                } label: {
                    SwiftUI.Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(SwiftUI.Text(.ofClient("Dismiss navigation error")))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: SwiftUI.RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(radius: 4)
            .padding(.top, 10)
            .padding(.horizontal, 14)
        }
    }
}

extension EnvironmentValues {
    /// Whether the system can open a website.
    @Entry var fyreHasBrowser = {
        #if os(tvOS) || os(watchOS)
        false
        #else
        true
        #endif
    }()
}

/// Opens what does not belong into the app: with the `openURL` of the app around it, which is the system unless the app
/// has set another one, or in an alert if the system has no browser.
@MainActor
private struct FyreOutsideAddressModifier: ViewModifier {
    let session: FyreTabSession

    @Environment(\.openURL) private var openURL
    @Environment(\.fyreHasBrowser) private var hasBrowser

    func body(content: Content) -> some View {
        let action = hasBrowser ? openURL : OpenURLAction { url in
            #if os(watchOS)
            if url.scheme == "tel" { return .systemAction }
            #endif
            session.showAddress(url)
            return .handled
        }
        content
            .environment(\.openURL, action)
            .onEveryChange(of: session.outsideAddress, initial: true) {
                if let url = session.takeOutsideAddress() { action(url) }
            }
    }
}

/// A place where the dialogs of scripts can appear: the page, or a sheet, cover or popover above it.
@MainActor
@Observable
final class FyreDialogHost {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    /// Whether the page still wants the content open.
    @ObservationIgnored var isOpen: () -> Bool = { true }
    #if canImport(UIKit) && !os(watchOS)
    /// A view in the content. SwiftUI also runs content that never gets onto the screen.
    @ObservationIgnored weak var view: UIView?
    #endif

    /// The alerts of styles that are open here. The system shows no second alert above them.
    var openAlerts: Set<UUID> = []
}

extension EnvironmentValues {
    @Entry var fyreDialogHost: FyreDialogHost?
}

/// Presents native alert/confirm/prompt dialogs for `session.activeDialog` in an isolated
/// modifier scope so dialog changes do not invalidate `FyreView.body`. Files and the dialogs for them come here, too.
///
/// The page and everything that opens above it has one, and the topmost shows the dialog.
/// Keying every response by `request.id` guarantees that a late button of a previous dialog
/// can never answer a newly promoted dialog.
@MainActor
struct FyreDialogPresenter: ViewModifier {
    let session: FyreTabSession
    /// Whether this is the page, and not something above it.
    var isPage = false
    /// Whether nobody can use the content, because another sheet or cover of a navigation is in front of it.
    var isCovered = false
    /// The element whose style has opened the content. The content closes when the page removes it.
    var openedBy: FyreNode?
    /// Whether the page still wants the content open. Some content only goes once the dialog in it has gone.
    ///
    /// This must not read a `Binding`: while SwiftUI builds a view, that still has the value of when it was made. The dialog
    /// would then open in a popover that is closing, and bring its window back for good.
    var isOpen: () -> Bool = { true }

    @State private var host = FyreDialogHost()
    @State private var opening = FyreAlerts.Opening()
    @State private var promptInputText: String = ""

    /// Whether nothing is open above the content.
    private var isInFront: Bool { session.dialogHosts.last === host && host.openAlerts.isEmpty && host.isOpen() }

    /// If the page opens something in the same step, the dialog shows on that.
    private var presentedDialog: FyreDialogRequest? {
        guard isInFront, !session.isDialogAway, let dialog = session.activeDialog else {
            opening.end()
            return nil
        }
        return session.alerts.allows(opening, as: .alert, isSecond: true) ? dialog : nil
    }

    func body(content: Content) -> some View {
        withInput(content)
            #if os(iOS) || os(visionOS)
            .modifier(FyreWrongValueLayer(session: session))
            #endif
            .environment(\.fyreDialogHost, host)
            .onAppear {
                host.isOpen = { [session, openedBy, isOpen] in
                    if let openedBy, session.store.node(for: openedBy.id) !== openedBy { return false }
                    return isOpen()
                }
                session.dialogHosts.append(host)
            }
            .onDisappear {
                if session.dialogHosts.contains(where: { $0 === host }) {
                    session.dialogHosts.removeAll { $0 === host }
                }
            }
            #if os(macOS)
            .onReceive(NotificationCenter.default.publisher(for: NSPopover.didCloseNotification)) { _ in
                session.removeClosedDialogHosts()
            }
            #endif
            .onEveryChange(of: presentedDialog, initial: true) { _, newDialog in
                if case .prompt(_, let defaultText) = newDialog?.kind {
                    promptInputText = defaultText
                } else {
                    promptInputText = ""
                }
            }
            .alert(
                dialogTitle(for: presentedDialog),
                isPresented: dialogPresentedBinding,
                presenting: presentedDialog
            ) { request in
                dialogActions(for: request)
            } message: { request in
                dialogMessage(for: request)
            }
            .background {
                SwiftUI.Color.clear.modifier(FyreFilePickerPresenter(
                    coordinator: session.engine.filePickerCoordinator, tabID: isInFront ? session.id : nil
                ))
            }
            .modifier(FyreFilePresenter(session: session, isInFront: isInFront))
            #if canImport(UIKit) && !os(watchOS)
            .modifier(FindsLostDialogs(session: session, host: host, isPage: isPage))
            #endif
    }

    /// The page has these two further inside, where no offline screen is.
    @ViewBuilder
    private func withInput(_ content: Content) -> some View {
        if isPage {
            content
        } else {
            content
                .modifier(PageKeyboardModifier(session: session, isCovered: isCovered))
                .modifier(PagePointerModifier(session: session, isCovered: isCovered))
        }
    }

    /// Only the buttons answer. SwiftUI also sets this when the sheet around the dialog closes, and then the dialog
    /// appears in what is left.
    private var dialogPresentedBinding: Binding<Bool> {
        Binding(get: { presentedDialog != nil }, set: { _ in })
    }

    /// With several own sites, the user has to know which one asks. Of a guest on the page, such as a website inside of it, the user always has to know.
    private func site(of request: FyreDialogRequest) -> String? {
        session.engine.sites.count > 1 || session.isFromGuest(request) ? URL(string: request.origin)?.host() : nil
    }

    private func dialogTitle(for request: FyreDialogRequest?) -> SwiftUI.Text {
        guard let request else { return SwiftUI.Text(verbatim: "") }
        // What is wrong with a control is all that there is to say.
        if request.id == FyreWrongValues.dialogID, case .alert(let message) = request.kind {
            return SwiftUI.Text(verbatim: message)
        }
        // The page has not chosen the words of this question, so its site does not matter.
        if request.kind != .leavePage, let site = site(of: request) { return SwiftUI.Text(verbatim: site) }
        return switch request.kind {
        case .alert: SwiftUI.Text(verbatim: word(.ofClient("Alert")))
        case .confirm: SwiftUI.Text(verbatim: word(.ofClient("Confirm")))
        case .prompt: SwiftUI.Text(verbatim: word(.ofClient("Prompt")))
        case .leavePage: SwiftUI.Text(verbatim: word(.ofClient("Leave this page?")))
        case .sendAgain: SwiftUI.Text(verbatim: word(.ofClient("Send the form again?")))
        }
    }

    /// A sheet of the page has the language of the page, and the client speaks that of the app.
    private func word(_ resource: LocalizedStringResource) -> String { String(resource, in: session.appLocale) }

    private func dialogMessage(for request: FyreDialogRequest) -> SwiftUI.Text {
        guard request.id != FyreWrongValues.dialogID else { return SwiftUI.Text(verbatim: "") }
        switch request.kind {
        case .alert(let message), .confirm(let message), .prompt(let message, _):
            return SwiftUI.Text(verbatim: message)
        case .leavePage:
            return SwiftUI.Text(verbatim: word(.ofClient("Changes may be lost, and uploads may stop.")))
        case .sendAgain:
            let reason = word(.ofClient("""
            To show this page again, the form has to be sent a second time. \
            This could repeat a purchase, a comment or another action.
            """))
            // The question is the title if no site has to stand there.
            let question = word(.ofClient("Send the form again?"))
            return SwiftUI.Text(verbatim: site(of: request) == nil ? reason : "\(question)\n\n\(reason)")
        }
    }

    @ViewBuilder
    private func dialogActions(for request: FyreDialogRequest) -> some View {
        let offersToBlock = session.offersToBlockDialogs(with: request)
        switch request.kind {
        case .alert:
            SwiftUI.Button(word(.ofClient("OK")), role: .cancel) {
                session.respondToDialog(requestID: request.id, response: .accepted(text: nil))
            }
            .takingReturn(offersToBlock)

        case .confirm:
            SwiftUI.Button(word(.ofClient("Cancel")), role: .cancel) {
                session.respondToDialog(requestID: request.id, response: .dismissed)
            }
            SwiftUI.Button(word(.ofClient("OK"))) {
                session.respondToDialog(requestID: request.id, response: .accepted(text: nil))
            }
            .takingReturn(offersToBlock)

        case .prompt:
            SwiftUI.TextField("", text: $promptInputText)
            SwiftUI.Button(word(.ofClient("Cancel")), role: .cancel) {
                session.respondToDialog(requestID: request.id, response: .dismissed)
            }
            SwiftUI.Button(word(.ofClient("OK"))) {
                session.respondToDialog(requestID: request.id, response: .accepted(text: promptInputText))
            }
            .takingReturn(offersToBlock)

        case .leavePage:
            SwiftUI.Button(word(.ofClient("Stay")), role: .cancel) {
                session.respondToDialog(requestID: request.id, response: .dismissed)
            }
            SwiftUI.Button(word(.ofClient("Leave")), role: .destructive) {
                session.respondToDialog(requestID: request.id, response: .accepted(text: nil))
            }

        case .sendAgain:
            SwiftUI.Button(word(.ofClient("Cancel")), role: .cancel) {
                session.respondToDialog(requestID: request.id, response: .dismissed)
            }
            SwiftUI.Button(word(.ofClient("Send"))) {
                session.respondToDialog(requestID: request.id, response: .accepted(text: nil))
            }
        }
        // Not `dialogSuppressionToggle`: a Mac does not look at its checkbox when the user cancels.
        if offersToBlock {
            SwiftUI.Button(word(.ofClient("Block Dialogs"))) {
                session.blockDialogs(like: request)
                session.respondToDialog(requestID: request.id, response: .dismissed)
            }
        }
    }
}

private extension View {
    /// Next to "Block Dialogs", a Mac gives Return to that button or to none, unless OK asks for it.
    @ViewBuilder
    func takingReturn(_ takesReturn: Bool) -> some View {
        #if os(macOS)
        keyboardShortcut(takesReturn ? .defaultAction : nil)
        #else
        self
        #endif
    }
}

/// The content that a style opens in front of the page, for the forms in it.
struct FyreStyleContent {
    let opener: FyreNode
    let session: FyreTabSession
    let isPresented: NodeAttributeReference<Bool>
    let slots: [ViewReference]
    /// Whether it is a sheet or a cover, which hides all that it does not contain.
    var isSheet = false
}

/// What the user has done with the content that a style has opened. Being an object, it also tells views inside the content
/// at once.
@MainActor
@Observable
final class FyreStyleContentState {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    fileprivate(set) var isClosedByUser = false
    @ObservationIgnored let opening = FyreAlerts.Opening()
    @ObservationIgnored fileprivate(set) var isAlert = false
    /// Whether its view has not appeared yet. The page can then bring an alert in the same step.
    @ObservationIgnored var isNew = true
    /// What the style shows, for the forms in it.
    @ObservationIgnored var content: FyreStyleContent?

    var isSheet: Bool { content?.isSheet == true }

    /// Whether the page wants it open and the user has not closed it.
    var isOpen: Bool {
        guard let content, content.session.store.node(for: content.opener.id) === content.opener else { return false }
        return content.isPresented.value(on: content.opener) && !isClosedByUser
    }

    /// Whether `node` is in what the style shows.
    func contains(_ node: FyreNode) -> Bool {
        sequence(first: node, next: \.parent).contains(where: shows)
    }

    /// Whether `node` is what the style shows.
    func shows(_ node: FyreNode) -> Bool {
        guard let content, let slot = node.templateName else { return false }
        return node.parent === content.opener && content.slots.contains { $0.reference == slot }
    }

    /// Closes it as the user would, because a form in it says so. The page also hears the `value` of the submit button.
    func close(returning value: String?) {
        guard let content, content.isPresented.value(on: content.opener), !isClosedByUser else { return }
        closeUntilReopened { content.isPresented.value(on: content.opener) }
        content.isPresented.reportDismissal(returning: value, by: content.opener, in: content.session)
    }

    fileprivate func closeUntilReopened(_ isPresented: @escaping @MainActor () -> Bool) {
        isClosedByUser = true
        // A find bar closes while SwiftUI builds views. A binding then has an old value, and nobody sees it change.
        Task { whenReopened(isPresented) { self.isClosedByUser = false } }
    }

    /// What SwiftUI hears of what a style opens. Something in front of the page waits while something else opens, see
    /// ``FyreAlerts``. A part of the page waits for nothing, so it has no `kind`.
    private func isShown(_ isPresented: Binding<Bool>, as kind: FyreAlerts.Kind?, in alerts: FyreAlerts?) -> Bool {
        guard isPresented.wrappedValue, !isClosedByUser else {
            opening.end()
            return false
        }
        guard let kind, let alerts else { return true }
        return alerts.allows(opening, as: kind, isSecond: kind == .modal && (isNew || alerts.isOneWanted))
    }

    /// The binding that SwiftUI gets for what a style opens. Call it in a `body`, which then hears when that changes.
    func binding(to isPresented: Binding<Bool>, as kind: FyreAlerts.Kind?, in alerts: FyreAlerts?) -> Binding<Bool> {
        // SwiftUI follows only what a `body` reads itself.
        _ = isShown(isPresented, as: kind, in: alerts)
        return Binding(
            get: { self.isShown(isPresented, as: kind, in: alerts) },
            set: { newValue in
                // A find bar says twice that it has closed.
                guard newValue != (isPresented.wrappedValue && !self.isClosedByUser) else { return }
                if !newValue, isPresented.wrappedValue {
                    self.closeUntilReopened { isPresented.wrappedValue }
                }
                isPresented.wrappedValue = newValue
            }
        )
    }
}

/// Shows what a style opens. As with a binding in SwiftUI, what the user has closed stays closed until the page opens
/// it again. Otherwise SwiftUI would bring it back when a script asks something before the page takes back the attribute.
struct FyreStylePresentation<Content: View>: View {
    /// What a style can open: an alert, something else in front of the page, or a part of the page.
    enum Kind { case alert, modal, partOfPage }

    let isPresented: Binding<Bool>
    var kind = Kind.modal
    /// What a form with `method="dialog"` closes, if it is in there.
    var formsInside: FyreStyleContent?
    @ViewBuilder let content: (Binding<Bool>, FyreStyleContentState) -> Content

    @Environment(\.fyreDialogHost) private var host
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @State private var id = UUID()
    @State private var state = FyreStyleContentState()

    private var isOpen: Bool { isPresented.wrappedValue && !state.isClosedByUser }
    private var alertKind: FyreAlerts.Kind? {
        switch kind {
        case .alert: .alert
        case .modal: .modal
        case .partOfPage: nil
        }
    }

    var body: some View {
        let _ = state.isAlert = kind == .alert
        let binding = state.binding(to: isPresented, as: alertKind, in: session?.alerts)
        let _ = state.content = formsInside
        content(binding, state)
            .onAppear {
                state.isNew = false
                formsInside?.session.contentsOfStyles.add(state)
            }
            .onEveryChange(of: kind == .alert && isOpen, initial: true) { _, isBlocking in
                if isBlocking {
                    host?.openAlerts.insert(id)
                } else {
                    host?.openAlerts.remove(id)
                }
            }
            .onDisappear { host?.openAlerts.remove(id) }
    }
}

/// Runs `action` once, when the page opens something again that the user has closed.
///
/// SwiftUI may never see that the attribute was away, so this looks at the old value before each change.
@MainActor
func whenReopened(_ isPresented: @escaping @MainActor () -> Bool, perform action: @escaping @MainActor () -> Void) {
    withObservationTracking {
        _ = isPresented()
    } onChange: {
        MainActor.assumeIsolated {
            if isPresented() { whenReopened(isPresented, perform: action) } else { action() }
        }
    }
}

#if DEBUG
/// Renders a non-hit-testing Chrome DevTools-style bounding box and dimension callout
/// for `session.highlightedNodeID` using the live `GeometrySnapshot`.
@MainActor
private struct FyreNodeHighlightOverlay: View {
    let session: FyreTabSession

    var body: some View {
        // Observe revision so geometry changes while highlighted redraw the box immediately.
        let _ = session.geometryRevision
        if let nodeID = session.highlightedNodeID,
           let frame = session.geometry.layoutBox(for: nodeID),
           frame.width > 0 || frame.height > 0
        {
            let rect = CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
            let labelText = resolvedLabel(for: nodeID, rect: rect)
            let viewport = session.geometry.viewport()
            let calloutY = rect.minY >= 28 ? rect.minY - 14 : rect.maxY + 14
            let calloutX = clampedCalloutX(for: rect, viewportWidth: viewport.width)

            SwiftUI.ZStack(alignment: .topLeading) {
                SwiftUI.Rectangle()
                    .fill(SwiftUI.Color.blue.opacity(0.20))
                    .overlay(
                        SwiftUI.Rectangle()
                            .strokeBorder(
                                SwiftUI.Color.blue.opacity(0.90),
                                style: StrokeStyle(lineWidth: 1.5, dash: [4, 2])
                            )
                    )
                    .frame(width: max(2, rect.width), height: max(2, rect.height))
                    .offset(x: rect.minX, y: rect.minY)

                SwiftUI.Text(labelText)
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(SwiftUI.Color.blue.opacity(0.92), in: SwiftUI.RoundedRectangle(cornerRadius: 4))
                    .position(x: calloutX, y: max(12, calloutY))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func resolvedLabel(for nodeID: FyreNodeID, rect: CGRect) -> String {
        // A page can make an element larger than an `Int` can hold.
        let dims = String(format: "%.0f×%.0f", rect.width.rounded(), rect.height.rounded())
        if let custom = session.highlightLabel, !custom.isEmpty {
            return "\(custom) \(dims)"
        }
        if let node = session.store.node(for: nodeID) {
            return "\(FyreDiagnostics.describe(node)) \(dims)"
        }
        return "#\(nodeID) \(dims)"
    }

    private func clampedCalloutX(for rect: CGRect, viewportWidth: Double) -> CGFloat {
        let mid = rect.midX
        guard viewportWidth > 120 else { return max(60, mid) }
        return min(max(60, mid), CGFloat(viewportWidth) - 60)
    }
}

// Developers read the diagnostics, so they are in English.
// swiftlint:disable client_text

/// Isolated debug diagnostics pill and filterable detail drawer so diagnostic emissions
/// never re-evaluate `FyreView.body`. Compiled out completely in Release builds.
@MainActor
private struct FyreDiagnosticsOverlay: View {
    private enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case errors = "Errors"
        case markup = "VML"
        case navigation = "Nav"
        case runtime = "Console"

        var id: String { rawValue }

        func matches(_ diag: FyreDebugDiagnostic) -> Bool {
            switch self {
            case .all:
                return true
            case .errors:
                return diag.severity == .error
            case .markup:
                return ["view", "tag", "modifier", "attribute"].contains(diag.category)
            case .navigation:
                return ["navigation", "presentation"].contains(diag.category)
            case .runtime:
                return ["console", "network", "bridge", "commit", "event", "media"].contains(diag.category)
            }
        }
    }

    let session: FyreTabSession

    @State private var showDiagnosticsDrawer: Bool = false
    @State private var selectedFilter: Filter = .all
    @State private var dismissedSessionRevision: UInt64?
    @State private var dismissedConsoleRevision: UInt64?

    private var combinedDiagnostics: [FyreDebugDiagnostic] {
        let sessionDiags = session.debugDiagnostics
        let consoleDiags = session.engine.consoleDiagnostics
        if consoleDiags.isEmpty {
            return sessionDiags
        }
        if sessionDiags.isEmpty {
            return consoleDiags
        }
        return (sessionDiags + consoleDiags).sorted { $0.timestamp < $1.timestamp }
    }

    private var filteredDiagnostics: [FyreDebugDiagnostic] {
        combinedDiagnostics.filter { selectedFilter.matches($0) }
    }

    private var isDismissedForCurrentRevision: Bool {
        dismissedSessionRevision == session.diagnosticsRevision
            && dismissedConsoleRevision == session.engine.consoleDiagnosticsRevision
    }

    var body: some View {
        let items = combinedDiagnostics
        if !items.isEmpty, !isDismissedForCurrentRevision {
            diagnosticPill(items: items)
                .padding(.bottom, 12)
                .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private func diagnosticPill(items: [FyreDebugDiagnostic]) -> some View {
        let latest = items.last
        let errorCount = items.reduce(into: 0) { count, item in
            if item.severity == .error { count += 1 }
        }
        let warningCount = items.count - errorCount
        let hasError = errorCount > 0

        SwiftUI.HStack(spacing: 8) {
            SwiftUI.Button {
                showDiagnosticsDrawer.toggle()
            } label: {
                SwiftUI.HStack(spacing: 8) {
                    SwiftUI.Image(
                        systemName: hasError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(hasError ? .red : .yellow)
                    SwiftUI.Text(
                        latest.map { "[\($0.code ?? $0.category)] \($0.message)" }
                            ?? "\(items.count) diagnostics"
                    )
                    .font(.caption)
                    .lineLimit(2)
                    .foregroundStyle(.primary)
                    SwiftUI.HStack(spacing: 4) {
                        if errorCount > 0 {
                            SwiftUI.Text("\(errorCount)E")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.red)
                        }
                        if warningCount > 0 {
                            SwiftUI.Text("\(warningCount)W")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            #if os(tvOS) || os(watchOS)
            .sheet(isPresented: $showDiagnosticsDrawer) {
                diagnosticListDrawer(items: items)
            }
            #else
            .popover(isPresented: $showDiagnosticsDrawer) {
                diagnosticListDrawer(items: items)
            }
            #endif

            SwiftUI.Button {
                showDiagnosticsDrawer = false
                dismissedSessionRevision = session.diagnosticsRevision
                dismissedConsoleRevision = session.engine.consoleDiagnosticsRevision
            } label: {
                SwiftUI.Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss diagnostics")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: SwiftUI.Capsule())
        .shadow(radius: 4)
    }

    @ViewBuilder
    private func diagnosticListDrawer(items: [FyreDebugDiagnostic]) -> some View {
        let filtered = filteredDiagnostics
        SwiftUI.VStack(alignment: .leading, spacing: 0) {
            SwiftUI.HStack {
                SwiftUI.Text("Fyre Diagnostics (\(items.count))")
                    .font(.headline)
                SwiftUI.Spacer()
                SwiftUI.Button("Clear") {
                    showDiagnosticsDrawer = false
                    dismissedSessionRevision = nil
                    dismissedConsoleRevision = nil
                    session.clearDiagnostics()
                    session.engine.clearConsoleDiagnostics()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(12)

            if let devTools = session.engine.activeDevToolsInfo {
                FyreDevToolsStatusRow(info: devTools)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }

            SwiftUI.ScrollView(.horizontal, showsIndicators: false) {
                SwiftUI.HStack(spacing: 6) {
                    ForEach(Filter.allCases) { filter in
                        let isSelected = selectedFilter == filter
                        SwiftUI.Button(filter.rawValue) {
                            selectedFilter = filter
                        }
                        .font(.caption2.weight(isSelected ? .semibold : .regular))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            isSelected ? SwiftUI.Color.accentColor.opacity(0.22) : SwiftUI.Color.secondary.opacity(0.12),
                            in: SwiftUI.Capsule()
                        )
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }

            SwiftUI.Divider()

            SwiftUI.ScrollView {
                if filtered.isEmpty {
                    SwiftUI.Text("No diagnostics in '\(selectedFilter.rawValue)'.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(20)
                } else {
                    SwiftUI.VStack(alignment: .leading, spacing: 10) {
                        ForEach(filtered.reversed()) { diag in
                            SwiftUI.VStack(alignment: .leading, spacing: 4) {
                                SwiftUI.HStack(spacing: 6) {
                                    SwiftUI.Image(
                                        systemName: diag.severity == .error
                                            ? "xmark.octagon.fill"
                                            : "exclamationmark.triangle.fill"
                                    )
                                    .foregroundStyle(diag.severity == .error ? .red : .orange)
                                    SwiftUI.Text(diag.code ?? diag.category.uppercased())
                                        .font(.caption.monospaced().bold())
                                    SwiftUI.Text(diag.category)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                SwiftUI.Text(diag.message)
                                    .font(.caption)
                                    #if os(iOS) || os(macOS) || os(visionOS)
                                    .textSelection(.enabled)
                                    #endif
                                if let hint = diag.hint, !hint.isEmpty {
                                    SwiftUI.Text("Hint: \(hint)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        #if os(iOS) || os(macOS) || os(visionOS)
                                        .textSelection(.enabled)
                                        #endif
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(.quinary, in: SwiftUI.RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(12)
                }
            }
        }
        #if !os(watchOS)
        .frame(minWidth: 400, maxWidth: 500, minHeight: 240, maxHeight: 420)
        #endif
    }
}

/// Where the developer and an agent find the servers of the app.
@MainActor
struct FyreDevToolsStatusRow: View {
    let info: FyreDevToolsInfo

    var body: some View {
        SwiftUI.HStack(spacing: 6) {
            SwiftUI.Circle()
                .fill(SwiftUI.Color.green)
                .frame(width: 7, height: 7)
            SwiftUI.VStack(alignment: .leading, spacing: 2) {
                SwiftUI.Text(
                    info.inspectorURL?.absoluteString ?? "DevTools port \(info.port)"
                )
                .lineLimit(1)
                .truncationMode(.middle)
                if let mcpURL = info.mcpURL {
                    SwiftUI.Text(mcpURL.absoluteString)
                    SwiftUI.Text(verbatim: "Authorization: Bearer \(info.bearerToken)")
                }
            }
            .font(.caption2.monospaced())
            .foregroundStyle(.secondary)
            #if os(iOS) || os(macOS) || os(visionOS)
            .textSelection(.enabled)
            #endif
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quinary, in: SwiftUI.RoundedRectangle(cornerRadius: 6))
    }
}
// swiftlint:enable client_text
#endif

#if os(iOS) || os(visionOS)
/// Supplies a live mutable `Binding<EditMode>` on iOS, iPadOS and visionOS whenever `FyreView` is hosted
/// outside a `NavigationStack` so `<EditButton>` and editable `<List>` sections work out of the box.
@MainActor
private struct FyreFallbackEditModeModifier: ViewModifier {
    @Environment(\.editMode) private var externalEditMode
    @State private var fallbackEditMode: EditMode = .inactive

    func body(content: Content) -> some View {
        if externalEditMode != nil {
            content
        } else {
            content.environment(\.editMode, $fallbackEditMode)
        }
    }
}
#endif
