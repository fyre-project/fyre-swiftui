import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
@testable import FyreShowcaseKit
#if os(iOS) || os(tvOS) || os(visionOS)
import UIKit
#elseif os(watchOS)
@testable import FyreShowcaseWatch
#endif

#if os(macOS)
@MainActor
@Suite("The app that runs the tests", .oneAtATime)
struct TestHostTests {
    @Test("The app opens no window of its own, which could come in the middle of a test")
    func opensNoWindow() async {
        #expect(await waitUntil { NSRunningApplication.current.isFinishedLaunching })
        #expect(!NSApplication.shared.windows.contains { $0.title == "Slate — Fyre Showcase" })
    }
}
#endif

// MARK: - Multiplatform Simulator Test Helpers

@MainActor
private enum SimulatorTestSupport {
    static let shapeTags: Set<String> = [
        "Rectangle", "RoundedRectangle", "Circle", "Ellipse", "Capsule", "UnevenRoundedRectangle",
        "ContainerRelativeShape", "Path", "ButtonBorderShape", "TextInputBorderShape", "ConcentricRectangle",
    ]

    static let containerChildTags: Set<String> = [
        "Tab", "ToolbarItem", "ToolbarItemGroup", "ToolbarTitleMenu", "SharePreview",
        "vml", "head", "body", "link", "meta", "title", "style", "script",
    ]

    static func findNode(id explicitID: String, in root: FyreNode?) -> FyreNode? {
        guard let root else { return nil }
        var stack: [FyreNode] = [root]
        while let current = stack.popLast() {
            if current.kind == .element && current.explicitID == explicitID {
                return current
            }
            for child in current.children.reversed() {
                stack.append(child)
            }
        }
        return nil
    }

    /// Shows `view` in a real window and runs `verify` while it is on screen. On watchOS the
    /// showcase app itself shows it.
    static func withMountedView<V: View>(
        _ view: V,
        size: CGSize,
        verify: @MainActor () async throws -> Void
    ) async throws {
        #if os(watchOS)
        // An alert of the last test can still be closing. A sheet that opens in this moment never comes, and no later one either.
        #expect(await waitUntil { viewInFront == nil })
        let root = HostedRoot(content: view)
        FyreWatchTestHostSlot.shared.mount(root)
        defer { FyreWatchTestHostSlot.shared.unmount() }
        #expect(await waitUntil { root.hasAppeared })
        try await verify()
        #else
        #if os(macOS)
        let window = HostedWindow(view.frame(width: size.width, height: size.height), size: size)
        #else
        let window = HostedWindow(view, size: size)
        #endif
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared })
        try await verify()
        #endif
    }

    #if os(watchOS)
    /// The class of the alert or the sheet in front of the app. The SDK for a watch has nothing that says so.
    static var viewInFront: String? {
        let app = (NSClassFromString("UIApplication") as? NSObject.Type)?
            .perform(NSSelectorFromString("sharedApplication"))?.takeUnretainedValue() as? NSObject
        let controller = app?.value(forKeyPath: "keyWindow.rootViewController.presentedViewController") as? NSObject
        return controller.map { NSStringFromClass(type(of: $0)) }
    }
    #endif

    /// Waits until `session` is on screen and has settled, so everything it reported is recorded.
    static func settle(_ session: FyreTabSession) async {
        session.receiveMeasurementRequest(.untilStopped)
        let nodesOnScreen = await waitUntilStill {
            session.geometry.trackedNodeCount > 0 ? session.geometry.trackedNodeCount : nil
        }
        #expect(nodesOnScreen != nil)
        await Task.yield()
    }

    /// Expects that nothing on the page of `session` was reported.
    static func expectNoDiagnostics(_ session: FyreTabSession, sourceLocation: SourceLocation = #_sourceLocation) {
        let messages = session.debugDiagnostics.map(\.message)
        #expect(messages.isEmpty, sourceLocation: sourceLocation)
    }

    static func hasNonEmptyRenderedBox(in session: FyreTabSession) -> Bool {
        guard let root = session.store.root else { return false }
        var stack: [FyreNode] = [root]
        while let node = stack.popLast() {
            if let box = session.geometry.layoutBox(for: node.id),
               box.width > 0, box.height > 0 {
                return true
            }
            stack.append(contentsOf: node.children)
        }
        return false
    }

    static var defaultHostSize: CGSize {
        #if os(tvOS)
        CGSize(width: 1920, height: 1080)
        #elseif os(visionOS)
        CGSize(width: 1280, height: 800)
        #elseif os(watchOS)
        CGSize(width: 205, height: 251)
        #elseif os(iOS)
        CGSize(width: 402, height: 874)
        #else
        CGSize(width: 1024, height: 720)
        #endif
    }
}

#if os(iOS)
@Observable
@MainActor
private final class SizeClassHarnessState {
    var sizeClass: UserInterfaceSizeClass = .regular
    @ObservationIgnored var shownSizeClass: UserInterfaceSizeClass?
}

private struct SizeClassTransitionHarness: View {
    let controller: ShowcaseController
    let state: SizeClassHarnessState

    var body: some View {
        ShowcaseRootView(controller: controller)
            .environment(\.horizontalSizeClass, state.sizeClass)
            .onChange(of: state.sizeClass, initial: true) { state.shownSizeClass = state.sizeClass }
    }
}
#endif

#if os(macOS)
@Observable
@MainActor
private final class SplitViewSidePanelState {
    var showSidePanel = false
}

private struct SplitViewSidePanelHarness: View {
    let session: FyreTabSession
    let state: SplitViewSidePanelState

    var body: some View {
        SwiftUI.HStack(spacing: 0) {
            SwiftUI.NavigationSplitView {
                SwiftUI.List {
                    SwiftUI.Text("Sidebar")
                }
            } detail: {
                FyreView(session: session)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if state.showSidePanel {
                SwiftUI.Divider()
                SwiftUI.Text("Side Panel")
                    .frame(width: 380)
            }
        }
    }
}
#endif

// MARK: - Multiplatform Simulator Test Suite

@Suite("Fyre Multiplatform Simulator Verification", .oneAtATime)
@MainActor
struct FyreShowcaseSimulatorTests {

    // MARK: 1. Platform VML Fixtures & Context-Specific Modifiers

    @Test("All platform Slate showcase VML pages and themes parse cleanly with registered tags and zero FYRE-MOD-003 warnings")
    func platformShowcaseFixturesParseAndApplyWithoutDiagnostics() async throws {
        let registry = FyreElementRegistry.standard()
        let parser = ModifierParser(registry: registry)

        var mod003Events: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { event in
            if event.code == "FYRE-MOD-003" {
                mod003Events.append(event)
            }
        }
        defer { FyreDiagnostics.removeObserver(token) }

        let targets: [FyreTargetPlatform] = {
            #if os(watchOS)
            return [.watchos]
            #elseif os(tvOS)
            return [.tvos]
            #elseif os(visionOS)
            return [.visionos]
            #elseif os(macOS)
            return [.macos]
            #else
            return [.ios, .ipados]
            #endif
        }()

        var documents: [(name: String, vml: String)] = []
        for target in targets {
            let profile = FyreClientProfile.currentSystemDefault(target: target)
            let accept = FyreAcceptHeader(profile)
            func makeRequest(_ path: String) -> FyreRouteRequest {
                FyreRouteRequest(url: SlateCatalog.url(path: path), accept: accept)
            }

            for theme in SlateTheme.allCases {
                var state = SlateAppState()
                state.theme = theme
                let prefix = "\(target.rawValue):\(theme.rawValue)"

                documents.append(("\(prefix):root", SlateDocumentShell.rootAppDocument(request: makeRequest("/"), state: state)))
                documents.append(("\(prefix):screening", ScreeningPages.screeningPage(request: makeRequest("/screening"), state: state)))
                documents.append(("\(prefix):film-detail", ScreeningPages.filmDetailPage(slug: "salt-and-static", request: makeRequest("/films/salt-and-static"), state: state)))
                documents.append(("\(prefix):production", ProductionPages.productionPage(request: makeRequest("/production"), state: state)))
                documents.append(("\(prefix):archive", ProductionPages.archivePage(request: makeRequest("/archive"), state: state)))
                documents.append(("\(prefix):composer", ComposerAndOnSetPages.composerPage(request: makeRequest("/composer"), state: state)))
                documents.append(("\(prefix):composer-notes", ComposerAndOnSetPages.scriptNotesPage(request: makeRequest("/composer/notes"), state: state)))
                documents.append(("\(prefix):on-set", ComposerAndOnSetPages.onSetPage(request: makeRequest("/on-set"), state: state)))
                documents.append(("\(prefix):call-sheet", ComposerAndOnSetPages.cachedCallSheetPage(request: makeRequest("/on-set/call-sheet"), state: state)))
                documents.append(("\(prefix):stage", ComposerAndOnSetPages.stageBlockingPage(request: makeRequest("/stage"), state: state)))
                #if os(visionOS)
                documents.append(("\(prefix):vision-volume", ComposerAndOnSetPages.visionVolumePage(request: makeRequest("/vision/volume"), state: state.stage)))
                documents.append(("\(prefix):vision-immersive", ComposerAndOnSetPages.visionImmersivePage(request: makeRequest("/vision/immersive"), state: state.stage)))
                #endif
            }
        }

        var exercisedText = 0
        var exercisedImage = 0
        var exercisedShape = 0

        for (name, vml) in documents {
            var nextID: FyreNodeID = 1
            let root = try LocalVMLParser.parse(vml, startingNodeID: &nextID)
            var stack: [FyreSubtreeNode] = [root]
            var elementCount = 0

            while let node = stack.popLast() {
                if node.kind == .element {
                    elementCount += 1
                    if !SimulatorTestSupport.containerChildTags.contains(node.tagName) {
                        #expect(
                            registry.hasView(for: node.tagName),
                            "Slate document '\(name)' uses unregistered tag <\(node.tagName)>"
                        )
                    }
                    if let style = node.attributes["style"], !style.isEmpty {
                        let parsed = parser.parse(style)
                        #expect(
                            parsed.issues.isEmpty,
                            "Slate document '\(name)' <\(node.tagName)> has modifier issues for '\(style)': \(parsed.issues)"
                        )
                        switch node.tagName {
                        case "Text":
                            exercisedText += 1
                            _ = parsed.applyToText(SwiftUI.Text(""))
                        case "Image", "AsyncImage":
                            exercisedImage += 1
                            _ = parsed.applyToImage(SwiftUI.Image(systemName: "star"))
                        case let tag where SimulatorTestSupport.shapeTags.contains(tag):
                            exercisedShape += 1
                            _ = parsed.applyToShape(SwiftUI.Rectangle())
                        default:
                            #expect(
                                parsed.viewContextDropIssues.isEmpty,
                                "Slate document '\(name)' <\(node.tagName)> dropped context-only modifiers: \(parsed.viewContextDropIssues)"
                            )
                            _ = parsed.allAsViewModifiers
                        }
                    }
                }
                for child in node.children.reversed() {
                    stack.append(child)
                }
            }
            #expect(elementCount > 0, "Slate document '\(name)' produced zero elements")
        }

        // Also validate engine-resolved external VSS stylesheets (tokens.vss + System/Editorial/Cinema)
        // across Slate's routes on the active platform.
        let controller = ShowcaseController(
            initialURL: SlateCatalog.url(path: "/"),
            initialTheme: .system
        )
        await controller.ensureStartedAndOpenActive()
        let session = try #require(controller.activeSession)
        let initialLoaded = await waitUntil {
            session.store.root != nil && session.url?.path == "/"
        }
        #expect(initialLoaded == true)

        #if os(visionOS)
        let resolvedPaths = [
            "/", "/screening", "/films/salt-and-static", "/production", "/archive",
            "/composer", "/composer/notes", "/on-set", "/on-set/call-sheet", "/stage",
        ]
        #else
        let resolvedPaths = [
            "/", "/screening", "/films/salt-and-static", "/production", "/archive",
            "/composer", "/composer/notes", "/on-set", "/on-set/call-sheet",
        ]
        #endif

        var resolvedStyleNodes = 0
        for theme in SlateTheme.allCases {
            if controller.selectedTheme != theme {
                let seqBefore = session.store.lastSequence
                controller.selectTheme(theme)
                let themed = await waitUntil {
                    session.store.lastSequence > seqBefore
                        && controller.selectedTheme == theme
                        && controller.displayedVMLSource.contains(theme.stylesheetPath)
                        && session.store.root != nil
                }
                #expect(themed == true, "Failed to switch Slate theme to \(theme.rawValue)")
            }

            for path in resolvedPaths {
                if session.url?.path != path {
                    let seqBefore = session.store.lastSequence
                    await controller.open(url: SlateCatalog.url(path: path))
                    let loaded = await waitUntil {
                        session.store.lastSequence > seqBefore
                            && session.url?.path == path
                            && session.store.root != nil
                    }
                    #expect(loaded == true, "Failed to load Slate route \(path) under theme \(theme.rawValue)")
                }

                let root = try #require(session.store.root)
                var stack: [FyreNode] = [root]
                while let node = stack.popLast() {
                    if node.kind == .element {
                        if !SimulatorTestSupport.containerChildTags.contains(node.tagName) {
                            #expect(
                                registry.hasView(for: node.tagName),
                                "Resolved Slate route '\(path)' (\(theme.rawValue)) uses unregistered tag <\(node.tagName)>"
                            )
                        }
                        if node.hasEffectiveStyle {
                            resolvedStyleNodes += 1
                            let parsed = parser.parse(for: node)
                            #expect(
                                parsed.issues.isEmpty,
                                "Resolved Slate route '\(path)' (\(theme.rawValue)) <\(node.tagName)> has modifier issues for '\(node.effectiveStyleDescription)': \(parsed.issues)"
                            )
                            switch node.tagName {
                            case "Text":
                                _ = parsed.applyToText(SwiftUI.Text(""))
                            case "Image", "AsyncImage":
                                _ = parsed.applyToImage(SwiftUI.Image(systemName: "star"))
                            case let tag where SimulatorTestSupport.shapeTags.contains(tag):
                                _ = parsed.applyToShape(SwiftUI.Rectangle())
                            default:
                                #expect(
                                    parsed.viewContextDropIssues.isEmpty,
                                    "Resolved Slate route '\(path)' (\(theme.rawValue)) <\(node.tagName)> dropped context-only modifiers: \(parsed.viewContextDropIssues)"
                                )
                                _ = parsed.allAsViewModifiers
                            }
                        }
                    }
                    for child in node.children.reversed() {
                        stack.append(child)
                    }
                }
                #expect(
                    session.debugDiagnostics.isEmpty,
                    "Resolved Slate route '\(path)' (\(theme.rawValue)) emitted diagnostics: \(session.debugDiagnostics.map(\.message))"
                )
            }
        }
        await controller.shutdown()

        await Task.yield()
        await Task.yield()
        #expect(exercisedText > 0)
        #expect(exercisedImage > 0)
        #expect(exercisedShape > 0)
        #expect(resolvedStyleNodes > 0)
        #expect(mod003Events.isEmpty, "Unexpected FYRE-MOD-003 warnings: \(mod003Events.map(\.message))")
    }

    // MARK: 2. Platform SDK Modifiers, Text Styling, and Parser Safety

    @Test("Platform SDK modifier availability, multi-arg foregroundStyle on Text, and adversarial parser bounds hold")
    func platformModifiersAndParserSafety() async throws {
        let registry = FyreElementRegistry.standard()
        let parser = ModifierParser(registry: registry)

        // Multi-arg foregroundStyle falls through cleanly to View.foregroundStyle on every OS
        let twoTone = parser.parse("bold().foregroundStyle(.red, .blue).padding(4)")
        #expect(!twoTone.hasIssues)
        let (_, twoToneRemaining) = twoTone.applyToText(SwiftUI.Text("Two-Tone"))
        #expect(twoToneRemaining.modifiers.count == 2)
        #expect(twoToneRemaining.modifiers[0].modifier is ForegroundStyleModifier)

        // Valid negative padding preserved, non-finite rejected
        #expect(!parser.parse("padding(-8)").hasIssues)
        #expect(parser.parse("padding(.infinity)").modifiers.first?.viewModifier == nil)
        #expect(parser.parse("zIndex(.infinity)").modifiers.first?.viewModifier == nil)
        #expect(parser.parse("position(x: .infinity, y: 0)").modifiers.first?.viewModifier == nil)
        #expect(!parser.parse("frame(maxWidth: .infinity)").hasIssues)
        #expect(!parser.parse("frame()").hasIssues)

        // Deprecated pre-floor APIs remain excluded
        #expect(!registry.hasAnyModifier(named: "actionSheet"))
        #expect(!registry.hasAnyModifier(named: "menuButtonStyle"))
        #if os(watchOS)
        #expect(!registry.hasAnyModifier(named: "contextMenu"))
        #else
        #expect(registry.hasAnyModifier(named: "contextMenu"))
        #endif

        // Platform-specific SDK availability verified on actual target runtime
        #if os(iOS) || os(watchOS) || os(visionOS)
        #expect(!parser.parse("pickerStyle(.wheel)").hasIssues)
        #endif
        #if os(iOS) || os(macOS) || os(visionOS)
        #expect(!parser.parse("controlGroupStyle(.palette)").hasIssues)
        #endif
        #if os(tvOS)
        #expect(!registry.hasAnyModifier(named: "photosPicker"))
        #expect(registry.makeDialectManifest().fileModifiers.isEmpty)
        #else
        #expect(!parser.parse("photosPicker(isPresented: attr(open), selection: attr(photo), matching: .images)").hasIssues)
        let videos = parser.parse("photosPicker(isPresented: attr(open), selection: attr(film), matching: .videos)")
        #if os(watchOS)
        #expect(videos.hasIssues)
        #expect(registry.makeDialectManifest().fileModifiers == ["photosPicker"])
        #else
        #expect(!videos.hasIssues)
        #expect(registry.makeDialectManifest().fileModifiers == ["fileImporter", "photosPicker"])
        #endif
        #endif
        #if os(watchOS)
        #expect(!parser.parse("digitalCrownRotation(attr(crown), from: 0, through: 10, sensitivity: .low)").hasIssues)
        #expect(!parser.parse("digitalCrownRotation(detent: attr(crown), from: 0, through: 10, by: 1, isContinuous: true)").hasIssues)
        #expect(parser.parse("digitalCrownRotation(attr(crown), from: 10, through: 0)").hasIssues)
        #endif
        #if os(visionOS)
        #expect(!parser.parse("glassBackgroundEffect(.plate, displayMode: .implicit)").hasIssues)
        #expect(!parser.parse("glassBackgroundEffect(.feathered(padding: 20), in: .capsule)").hasIssues)
        #expect(!parser.parse("manipulable(coordinateSpace: .global, onChanged: moved)").hasIssues)
        #expect(!parser.parse("safeAreaPadding(8)").hasIssues)
        #expect(!parser.parse("scrollBounceBehavior(.basedOnSize)").hasIssues)
        #expect(!parser.parse("rotation3DEffect(.degrees(15), axis: (1, 0, 0))").hasIssues)
        #endif

        // Adversarial lexer/parser inputs terminate quickly without hanging or polluting LRU
        let keycap = parser.parse("padding(1️⃣)")
        #expect(keycap.hasIssues)

        let hashes = String(repeating: "#", count: 32_768)
        #expect(processorTime { _ = parser.parse(hashes) } < .seconds(2))
        #expect(parser.parse(hashes).hasIssues)

        let oversized = String(repeating: "a", count: ModifierParser.maxInputBytes + 64)
        let countBefore = parser.cacheCount
        #expect(parser.parse(oversized).hasIssues)
        #expect(parser.cacheCount == countBefore)

        // Unsafe URL schemes rejected across all platforms
        let badURL = try #require(ModifierSyntaxParser.parseExpression(#""file:///etc/passwd""#))
        #expect(URL(syntax: badURL) == nil)
    }

    // MARK: 3. 32-bit CGFloat (watchOS) & FyreBridge Core Safety on Target Architecture

    @Test("FyreCSSColor, LazyHGrid, DTD protection, DAG rejection, and deep iterative teardown work on target architecture")
    func architectureAndBridgeCoreSafety() async throws {
        // 32-bit CGFloat overflow/underflow checks (critical on watchOS arm64_32)
        let hugeRGB = try #require(FyreCSSColor.parseRGBA(from: "rgb(1e308, 0, 0)"))
        let maxRed = try #require(FyreCSSColor.parseRGBA(from: "rgb(255, 0, 0)"))
        #expect(hugeRGB.r == maxRed.r && hugeRGB.g == maxRed.g && hugeRGB.b == maxRed.b && hugeRGB.a == maxRed.a)
        let hslGreen = try #require(FyreCSSColor.parseRGBA(from: "hsl(120, 100%, 50%)"))
        #expect(hslGreen.g > 0.99 && hslGreen.r < 0.01 && hslGreen.b < 0.01)
        let hslaBlue = try #require(FyreCSSColor.parseRGBA(from: "hsla(240, 100%, 50%, 0.5)"))
        #expect(hslaBlue.b > 0.99 && abs(hslaBlue.a - 0.5) < 0.01)

        let grid = FyreNode(id: 1, kind: .element, tagName: "LazyHGrid", attributes: ["rows": #"[{"size":{"fixed":1e-300}}]"#])
        let tinyFixed = grid.gridItems(for: "rows", session: nil)
        #expect(tinyFixed.count == 1)
        let firstItem = try #require(tinyFixed.first)
        if case .fixed(let size) = firstItem.size {
            #expect(size >= 0 && size < 1)
        } else {
            Issue.record("Expected a fixed GridItem")
        }

        // Processing instruction DTD/XXE bypass rejected
        var nextID: FyreNodeID = 1
        #expect(throws: Error.self) {
            _ = try LocalVMLParser.parse(
                #"<?pi <!-- ?><!DOCTYPE root [<!ATTLIST VStack evil CDATA "injected">]><VStack/>"#,
                startingNodeID: &nextID
            )
        }

        // 32-level shared-child DAG rejected without Mutex deadlock or exponential blowup
        let host = LocalVMLMockHost()
        try await host.start()
        let geom = GeometrySnapshot()
        let tabID = try await host.createTab(initialURL: nil, geometry: geom)
        var dagNode = FyreSubtreeNode(id: 500, kind: .text, textValue: "leaf")
        for level in 1...32 {
            dagNode = FyreSubtreeNode(
                id: FyreNodeID(500 + level),
                kind: .element,
                tagName: "VStack",
                children: [dagNode, dagNode]
            )
        }
        _ = host.emitOps(tabID: tabID, ops: [.resetDocument(root: dagNode)])
        #expect(host.currentRoot(for: tabID) == nil)
        await host.shutdown()

        // GeometrySnapshot zOrder hitTest + bounds
        geom.updateNode(1, frame: FyreRect(x: 0, y: 0, width: 100, height: 100), isRendered: true, zOrder: 1)
        geom.updateNode(2, frame: FyreRect(x: 0, y: 0, width: 100, height: 100), isRendered: true, zOrder: 5)
        #expect(geom.hitTest(x: 50, y: 50) == 2)

        // A page of 1,500 levels is copied and goes away without a stack overflow
        var leaf = FyreNode(id: 1, kind: .text, textValue: "deep")
        for i in 2...1_500 {
            leaf = FyreNode(id: FyreNodeID(i), kind: .element, tagName: "VStack", children: [leaf])
        }
        #expect(leaf.copy().id == 1_500)
    }

    // MARK: 4. Live ShowcaseRootView Mounting, Geometry & Route Navigation

    @Test("ShowcaseRootView mounts Slate, renders live frames, switches themes and routes with zero unexpected diagnostics")
    func showcaseRootViewMountsAndSwitchesRoutesCleanly() async throws {
        let controller = ShowcaseController(
            initialURL: SlateCatalog.url(path: "/"),
            initialTheme: .system
        )

        try await SimulatorTestSupport.withMountedView(
            ShowcaseRootView(controller: controller),
            size: SimulatorTestSupport.defaultHostSize
        ) {
            let initialReady = await waitUntil {
                controller.activeSession?.store.root != nil
                    && controller.activeSession?.url?.path == "/"
            }
            #expect(initialReady == true)
            #expect(controller.startupError == nil)

            let session = try #require(controller.activeSession)
            await SimulatorTestSupport.settle(session)
            SimulatorTestSupport.expectNoDiagnostics(session)

            let hasRenderedBox = await waitUntil {
                SimulatorTestSupport.hasNonEmptyRenderedBox(in: session)
            }
            #expect(hasRenderedBox == true)

            // Switch live Slate themes: System -> Editorial -> Cinema
            for theme in [SlateTheme.editorial, SlateTheme.cinema] {
                let seqBefore = session.store.lastSequence
                controller.selectTheme(theme)
                let switched = await waitUntil {
                    session.store.lastSequence > seqBefore
                        && controller.selectedTheme == theme
                        && controller.displayedVMLSource.contains(theme.stylesheetPath)
                        && session.store.root != nil
                }
                #expect(switched == true, "Failed to switch Slate theme to \(theme.rawValue)")
                await SimulatorTestSupport.settle(session)
                #expect(SimulatorTestSupport.hasNonEmptyRenderedBox(in: session) == true)
                SimulatorTestSupport.expectNoDiagnostics(session)
            }

            // Navigate across Slate's core routes on this platform
            #if os(visionOS)
            let routesToVisit: [String] = ["/production", "/composer", "/on-set", "/stage", "/"]
            #else
            let routesToVisit: [String] = ["/production", "/composer", "/on-set", "/"]
            #endif

            for path in routesToVisit {
                let seqBefore = session.store.lastSequence
                await controller.open(url: SlateCatalog.url(path: path))
                let loaded = await waitUntil {
                    session.store.lastSequence > seqBefore
                        && session.url?.path == path
                        && session.store.root != nil
                }
                #expect(loaded == true, "Failed to open Slate route \(path)")
                await SimulatorTestSupport.settle(session)
                let routeHasBox = await waitUntil {
                    SimulatorTestSupport.hasNonEmptyRenderedBox(in: session)
                }
                #expect(routeHasBox == true, "FyreView reported no live layout geometry on \(path)")
                SimulatorTestSupport.expectNoDiagnostics(session)
            }
        }

        await controller.shutdown()
    }

    // MARK: 5. End-to-End Interactions, Navigation, Dialogs & Shutdown Restart Recovery

    @Test("Interactive VML inputs, navigation/sheet/popToRoot stack flow, dialogs, and engine shutdown -> restart recovery work on simulator")
    func interactiveClientFlowsAndEngineRestartRecovery() async throws {
        let base = try #require(URL(string: "https://app.example/"))
        let counterVML = """
        <VStack>
            <Text id="counter-value">0</Text>
            <Button id="btn-increment">Increment</Button>
        </VStack>
        """
        let navRootVML = """
        <NavigationStack>
            <VStack>
                <Button id="btn-detail-1">Detail 1</Button>
                <Button id="btn-alert">Alert</Button>
            </VStack>
        </NavigationStack>
        """
        let detail1VML = """
        <NavigationStack>
            <VStack>
                <Button id="btn-sheet">Sheet</Button>
                <Button id="btn-detail-2">Detail 2</Button>
            </VStack>
        </NavigationStack>
        """
        let detail2VML = """
        <NavigationStack>
            <VStack>
                <Button id="btn-pop-root">Pop to Root</Button>
            </VStack>
        </NavigationStack>
        """
        let sheetVML = """
        <VStack>
            <Button id="btn-dismiss-sheet">Dismiss</Button>
        </VStack>
        """

        let host = LocalVMLMockHost()
        host.registerRoute("/counter", vml: counterVML)
        host.registerRoute("/nav", vml: navRootVML)
        host.registerRoute("/nav/detail/1", vml: detail1VML)
        host.registerRoute("/nav/detail/2", vml: detail2VML)
        host.registerRoute("/nav/sheet", vml: sheetVML)

        let engine = FyreEngine(host: host)
        let counter = Mutex(0)
        let dialogID: UInt64 = 42

        func registerInputHandlers() {
            host.onInput { [weak engine] host, tabID, event in
                guard case .activate(let nodeID) = event else { return }
                Task { @MainActor [weak engine] in
                    guard let session = engine?.session(for: tabID),
                          let elementID = session.store.node(for: nodeID)?.explicitID
                    else { return }

                    switch elementID {
                    case "btn-increment":
                        let next = counter.withLock { value in
                            value += 1
                            return value
                        }
                        if let counterNode = SimulatorTestSupport.findNode(id: "counter-value", in: session.store.root),
                           let textNode = counterNode.children.first(where: { $0.kind == .text })
                        {
                            host.emitOps(tabID: tabID, ops: [.setText(nodeID: textNode.id, text: "\(next)")])
                        }
                    case "btn-detail-1":
                        host.loadVML(detail1VML, into: tabID, url: base.appending(path: "nav/detail/1"), presentationHint: .push)
                    case "btn-sheet":
                        host.loadVML(sheetVML, into: tabID, url: base.appending(path: "nav/sheet"), presentationHint: .sheet)
                    case "btn-dismiss-sheet":
                        session.goBack()
                    case "btn-detail-2":
                        host.loadVML(detail2VML, into: tabID, url: base.appending(path: "nav/detail/2"), presentationHint: .push)
                    case "btn-pop-root":
                        host.loadVML(navRootVML, into: tabID, url: base.appending(path: "nav"), presentationHint: .popToRoot)
                    case "btn-alert":
                        host.emitDialog(FyreDialogRequest(id: dialogID, tabID: tabID, kind: .alert(message: "Hello from test host")))
                    default:
                        break
                    }
                }
            }
        }
        registerInputHandlers()

        // 1. Counter tap interaction and incremental text mutation
        let counterSession = try await engine.openTab(url: base.appending(path: "counter"))
        #expect(await waitUntil { SimulatorTestSupport.findNode(id: "btn-increment", in: counterSession.store.root) != nil })
        let incNode = try #require(SimulatorTestSupport.findNode(id: "btn-increment", in: counterSession.store.root))
        counterSession.activate(incNode.id)
        let incremented = await waitUntil {
            SimulatorTestSupport.findNode(id: "counter-value", in: counterSession.store.root)?.textContent == "1"
        }
        #expect(incremented == true)

        // 2. Navigation stack push (Root -> Detail #1 -> Sheet -> Dismiss -> Detail #2 -> Pop to Root)
        let navSession = try await engine.openTab(url: base.appending(path: "nav"))
        #expect(await waitUntil { SimulatorTestSupport.findNode(id: "btn-detail-1", in: navSession.store.root) != nil })
        let detail1Btn = try #require(SimulatorTestSupport.findNode(id: "btn-detail-1", in: navSession.store.root))
        navSession.activate(detail1Btn.id)
        #expect(await waitUntil {
            navSession.navigation.path.count == 1
                && SimulatorTestSupport.findNode(id: "btn-sheet", in: navSession.store.root) != nil
        } == true)

        let sheetBtn = try #require(SimulatorTestSupport.findNode(id: "btn-sheet", in: navSession.store.root))
        navSession.activate(sheetBtn.id)
        #expect(await waitUntil {
            !navSession.navigation.modals.isEmpty
                && SimulatorTestSupport.findNode(id: "btn-dismiss-sheet", in: navSession.store.root) != nil
        } == true)

        let dismissBtn = try #require(SimulatorTestSupport.findNode(id: "btn-dismiss-sheet", in: navSession.store.root))
        navSession.activate(dismissBtn.id)
        #expect(await waitUntil {
            navSession.navigation.modals.isEmpty
                && SimulatorTestSupport.findNode(id: "btn-detail-2", in: navSession.store.root) != nil
        } == true)

        let detail2Btn = try #require(SimulatorTestSupport.findNode(id: "btn-detail-2", in: navSession.store.root))
        navSession.activate(detail2Btn.id)
        #expect(await waitUntil {
            navSession.navigation.path.count == 2
                && SimulatorTestSupport.findNode(id: "btn-pop-root", in: navSession.store.root) != nil
        } == true)

        let popRootBtn = try #require(SimulatorTestSupport.findNode(id: "btn-pop-root", in: navSession.store.root))
        navSession.activate(popRootBtn.id)
        #expect(await waitUntil {
            navSession.navigation.path.isEmpty
                && SimulatorTestSupport.findNode(id: "btn-alert", in: navSession.store.root) != nil
        } == true)

        // 3. Real dialog alert flow
        let alertBtn = try #require(SimulatorTestSupport.findNode(id: "btn-alert", in: navSession.store.root))
        navSession.activate(alertBtn.id)
        #expect(await waitUntil { navSession.activeDialog != nil } == true)
        let dialog = try #require(navSession.activeDialog)
        #expect(dialog.id == dialogID)
        navSession.respondToDialog(requestID: dialog.id, response: .accepted(text: nil))
        #expect(await waitUntil { navSession.activeDialog == nil } == true)
        #expect(await waitUntil { host.dialogResponse(for: dialogID) == .accepted(text: nil) } == true)

        // 4. Engine shutdown -> restart recovery cleanly re-opens tabs and delivers inputs
        await engine.shutdown()
        #expect(!engine.isStarted)

        let restartedSession = try await engine.openTab(url: base.appending(path: "counter"))
        registerInputHandlers()
        #expect(engine.isStarted)
        #expect(await waitUntil { SimulatorTestSupport.findNode(id: "btn-increment", in: restartedSession.store.root) != nil })
        let incAfterRestart = try #require(SimulatorTestSupport.findNode(id: "btn-increment", in: restartedSession.store.root))
        let beforeText = SimulatorTestSupport.findNode(id: "counter-value", in: restartedSession.store.root)?.textContent
        restartedSession.activate(incAfterRestart.id)
        let changedAfterRestart = await waitUntil {
            SimulatorTestSupport.findNode(id: "counter-value", in: restartedSession.store.root)?.textContent != beforeText
        }
        #expect(changedAfterRestart == true, "Engine input delivery must remain active after shutdown -> restart")

        await engine.shutdown()
    }

    @Test("ShowcaseController shutdown -> restart recovery re-registers Slate input handlers cleanly")
    func interactiveFlowsAndShutdownRestartRecovery() async throws {
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/on-set"))
        await controller.ensureStartedAndOpenActive()

        let initialReady = await waitUntil {
            guard let root = controller.activeSession?.store.root else { return false }
            return SimulatorTestSupport.findNode(id: "btn-cue-clap", in: root) != nil
                && SimulatorTestSupport.findNode(id: "onset-take-readout", in: root) != nil
        }
        #expect(initialReady == true)

        let session = try #require(controller.activeSession)
        let beforeText = SimulatorTestSupport.findNode(id: "onset-take-readout", in: session.store.root)?.textContent
        let clapBtn = try #require(SimulatorTestSupport.findNode(id: "btn-cue-clap", in: session.store.root))
        session.activate(clapBtn.id)
        let clappedBeforeShutdown = await waitUntil {
            let current = SimulatorTestSupport.findNode(id: "onset-take-readout", in: session.store.root)?.textContent
            return current != nil && current != beforeText && current?.contains("Take 04") == true
        }
        #expect(clappedBeforeShutdown == true)

        // Shutdown -> restart recovery re-registers Slate input & dialog handlers cleanly
        await controller.shutdown()
        #expect(controller.activeSession == nil)
        #expect(!controller.engine.isStarted)

        await controller.ensureStartedAndOpenActive()
        let restartedReady = await waitUntil {
            guard let root = controller.activeSession?.store.root else { return false }
            return SimulatorTestSupport.findNode(id: "btn-cue-clap", in: root) != nil
                && SimulatorTestSupport.findNode(id: "onset-take-readout", in: root) != nil
        }
        #expect(restartedReady == true)

        let restartedSession = try #require(controller.activeSession)
        #expect(restartedSession !== session)
        let textBeforeRestartClap = SimulatorTestSupport.findNode(id: "onset-take-readout", in: restartedSession.store.root)?.textContent
        let clapAfterRestart = try #require(SimulatorTestSupport.findNode(id: "btn-cue-clap", in: restartedSession.store.root))
        restartedSession.activate(clapAfterRestart.id)
        let changedAfterRestart = await waitUntil {
            let current = SimulatorTestSupport.findNode(id: "onset-take-readout", in: restartedSession.store.root)?.textContent
            return current != nil && current != textBeforeRestartClap && current?.contains("Take 05") == true
        }
        #expect(changedAfterRestart == true, "Slate input handlers must remain active after shutdown -> restart")
        #expect(restartedSession.debugDiagnostics.isEmpty)

        await controller.shutdown()
    }

    // MARK: 6. Platform-Specific Shell & UX Regressions

    #if os(macOS)
    @Test("macOS ShowcaseRootView toggles Source Inspector cleanly on Slate Production Desk without layout instability")
    func macOSShowcaseInspectorTogglesCleanly() async throws {
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/production"))

        // Regression test: toggling the trailing Source Inspector while Slate's Production Desk
        // (HSplitView + VSplitView + Table) is mounted inside ShowcaseRootView must never trigger
        // AppKit's SplitViewChildController infinite constraint-update crash.
        let shell = ShowcaseRootView(controller: controller)
        try await SimulatorTestSupport.withMountedView(shell, size: CGSize(width: 1200, height: 800)) {
            let ready = await waitUntil {
                guard let root = controller.activeSession?.store.root else { return false }
                return controller.activeSession?.url?.path == "/production"
                    && SimulatorTestSupport.findNode(id: "prod-hsplit", in: root) != nil
                    && SimulatorTestSupport.findNode(id: "prod-vsplit", in: root) != nil
                    && SimulatorTestSupport.findNode(id: "schedule-table", in: root) != nil
            }
            #expect(ready == true)
            let session = try #require(controller.activeSession)

            @MainActor
            func pageWidth() -> Double? {
                let target = SimulatorTestSupport.findNode(id: "prod-hsplit", in: session.store.root)
                    ?? SimulatorTestSupport.findNode(id: "production-inspector-host", in: session.store.root)
                return target.flatMap { session.geometry.layoutBox(for: $0.id)?.width }
            }

            session.receiveMeasurementRequest(.untilStopped)
            let settledWidth = await waitUntilStill { pageWidth() }
            let fullWidth = try #require(settledWidth)
            #expect(fullWidth > 0)

            for isShown in [true, false, true] {
                controller.showVMLInspector = isShown
                // The trailing Source Inspector takes its space cleanly from the page.
                let hasMadeRoom = await waitUntil {
                    pageWidth().map { ($0 < fullWidth - 1.0) == isShown } ?? false
                }
                #expect(hasMadeRoom == true)
                _ = await waitUntilStill { pageWidth() }
            }
            #expect(session.debugDiagnostics.isEmpty)
        }

        await controller.shutdown()
    }
    #endif

    #if os(iOS) || os(visionOS)
    @Test("No test reaches the pasteboard that all apps share, so what the user has copied stays there")
    func pasteboardOfTheUserStaysAsItIs() {
        #expect(UIPasteboard.general.name != .general)
        #expect(UIPasteboard(name: .general, create: false)?.name != .general)
    }
    #endif

    #if os(iOS)
    @Test("iOS ShowcaseRootView preserves activeSession identity across .compact <-> .regular horizontalSizeClass transitions")
    func iosSizeClassTransitionPreservesSessionIdentity() async throws {
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/"))
        let state = SizeClassHarnessState()
        let harness = SizeClassTransitionHarness(controller: controller, state: state)

        try await SimulatorTestSupport.withMountedView(harness, size: CGSize(width: 820, height: 1180)) {
            let ready = await waitUntil {
                controller.activeSession?.store.root != nil
                    && controller.activeSession?.url?.path == "/"
            }
            #expect(ready == true)
            let initialSession = try #require(controller.activeSession)
            await SimulatorTestSupport.settle(initialSession)
            #expect(controller.activeSession === initialSession)

            state.sizeClass = .compact
            let isCompact = await waitUntil { state.shownSizeClass == .compact }
            #expect(isCompact)
            await SimulatorTestSupport.settle(initialSession)
            #expect(controller.activeSession === initialSession)

            state.sizeClass = .regular
            let isRegular = await waitUntil { state.shownSizeClass == .regular }
            #expect(isRegular)
            await SimulatorTestSupport.settle(initialSession)
            #expect(controller.activeSession === initialSession)
            #expect(initialSession.debugDiagnostics.isEmpty)
        }

        await controller.shutdown()
    }
    #endif

    #if os(tvOS)
    @Test("tvOS Slate pages parse and mount with focusSection containers and zero diagnostics")
    func tvOSSlatePagesMountWithFocusSectionsAndZeroDiagnostics() async throws {
        let tvProfile = FyreClientProfile.currentSystemDefault(target: .tvos)
        let tvAccept = FyreAcceptHeader(tvProfile)
        let state = SlateAppState()

        let tvPages: [(path: String, vml: String)] = [
            ("/", SlateDocumentShell.rootAppDocument(request: FyreRouteRequest(url: SlateCatalog.url(path: "/"), accept: tvAccept), state: state)),
            ("/production", ProductionPages.productionPage(request: FyreRouteRequest(url: SlateCatalog.url(path: "/production"), accept: tvAccept), state: state)),
            ("/on-set", ComposerAndOnSetPages.onSetPage(request: FyreRouteRequest(url: SlateCatalog.url(path: "/on-set"), accept: tvAccept), state: state)),
        ]

        for (path, vml) in tvPages {
            var nextID: FyreNodeID = 1
            let root = try LocalVMLParser.parse(vml, startingNodeID: &nextID)
            var focusSectionCount = 0
            var stack: [FyreSubtreeNode] = [root]
            while let node = stack.popLast() {
                if let style = node.attributes["style"], style.contains("focusSection()") {
                    focusSectionCount += 1
                }
                stack.append(contentsOf: node.children)
            }
            #expect(focusSectionCount > 0, "tvOS Slate page '\(path)' must declare at least one focusSection()")
        }

        func countLiveFocusSections(in root: FyreNode?) -> Int {
            guard let root else { return 0 }
            var count = 0
            var stack: [FyreNode] = [root]
            while let node = stack.popLast() {
                if node.effectiveStyleDescription.contains("focusSection()") {
                    count += 1
                }
                stack.append(contentsOf: node.children)
            }
            return count
        }

        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/"))
        try await SimulatorTestSupport.withMountedView(
            ShowcaseRootView(controller: controller),
            size: SimulatorTestSupport.defaultHostSize
        ) {
            let rootReady = await waitUntil {
                controller.activeSession?.store.root != nil
                    && controller.activeSession?.url?.path == "/"
            }
            #expect(rootReady == true)
            let session = try #require(controller.activeSession)
            await SimulatorTestSupport.settle(session)
            #expect(SimulatorTestSupport.findNode(id: "slate-tv-tabs", in: session.store.root) != nil)
            #expect(countLiveFocusSections(in: session.store.root) > 0)
            #expect(SimulatorTestSupport.hasNonEmptyRenderedBox(in: session) == true)
            SimulatorTestSupport.expectNoDiagnostics(session)

            // Mount /production and verify focusSection + interactive schedule selection
            let prodSeq = session.store.lastSequence
            await controller.open(url: SlateCatalog.url(path: "/production"))
            let prodReady = await waitUntil {
                session.store.lastSequence > prodSeq
                    && session.url?.path == "/production"
                    && SimulatorTestSupport.findNode(id: "btn-schedule-SC-14B", in: session.store.root) != nil
            }
            #expect(prodReady == true)
            await SimulatorTestSupport.settle(session)
            #expect(countLiveFocusSections(in: session.store.root) > 0)
            let scheduleBtn = try #require(SimulatorTestSupport.findNode(id: "btn-schedule-SC-14B", in: session.store.root))
            session.activate(scheduleBtn.id)
            let selectionUpdated = await waitUntil {
                SimulatorTestSupport.findNode(id: "schedule-selection-readout", in: session.store.root)?
                    .textContent.contains("SC-14B") == true
            }
            #expect(selectionUpdated == true)
            SimulatorTestSupport.expectNoDiagnostics(session)

            // Mount /on-set and verify focusSection + zero diagnostics
            let onsetSeq = session.store.lastSequence
            await controller.open(url: SlateCatalog.url(path: "/on-set"))
            let onsetReady = await waitUntil {
                session.store.lastSequence > onsetSeq
                    && session.url?.path == "/on-set"
                    && SimulatorTestSupport.findNode(id: "btn-cue-clap", in: session.store.root) != nil
            }
            #expect(onsetReady == true)
            await SimulatorTestSupport.settle(session)
            #expect(countLiveFocusSections(in: session.store.root) > 0)
            #expect(SimulatorTestSupport.hasNonEmptyRenderedBox(in: session) == true)
            SimulatorTestSupport.expectNoDiagnostics(session)
        }

        await controller.shutdown()
    }
    #endif

    #if os(watchOS)
    @Test("watchOS ShowcaseRootView wrist companion mounts cleanly inside FyreWatchTestHostSlot, claps cue, navigates, and tears down cleanly")
    func watchOSWristCompanionMountsAndClapsCleanly() async throws {
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/"))

        try await SimulatorTestSupport.withMountedView(
            ShowcaseRootView(controller: controller),
            size: SimulatorTestSupport.defaultHostSize
        ) {
            let homeReady = await waitUntil {
                guard let root = controller.activeSession?.store.root else { return false }
                return controller.activeSession?.url?.path == "/"
                    && SimulatorTestSupport.findNode(id: "watch-home-list", in: root) != nil
                    && SimulatorTestSupport.findNode(id: "btn-cue-clap", in: root) != nil
                    && SimulatorTestSupport.findNode(id: "watch-take-readout", in: root) != nil
            }
            #expect(homeReady == true)
            let session = try #require(controller.activeSession)
            await SimulatorTestSupport.settle(session)
            #expect(SimulatorTestSupport.findNode(id: "watch-focus-dial", in: session.store.root) != nil)
            #expect(SimulatorTestSupport.findNode(id: "watch-nav-onset", in: session.store.root) != nil)
            #expect(SimulatorTestSupport.findNode(id: "watch-nav-composer", in: session.store.root) != nil)
            SimulatorTestSupport.expectNoDiagnostics(session)

            // Exercise cue clap on the wrist companion
            let beforeTake = SimulatorTestSupport.findNode(id: "watch-take-readout", in: session.store.root)?.textContent
            let clapBtn = try #require(SimulatorTestSupport.findNode(id: "btn-cue-clap", in: session.store.root))
            session.activate(clapBtn.id)
            let clapped = await waitUntil {
                let current = SimulatorTestSupport.findNode(id: "watch-take-readout", in: session.store.root)?.textContent
                return current != nil && current != beforeTake && current?.contains("Take 04") == true
            }
            #expect(clapped == true)
            SimulatorTestSupport.expectNoDiagnostics(session)

            // Navigate to /on-set and verify cue take persisted cleanly
            let onsetSeq = session.store.lastSequence
            await controller.open(url: SlateCatalog.url(path: "/on-set"))
            let onsetReady = await waitUntil {
                session.store.lastSequence > onsetSeq
                    && session.url?.path == "/on-set"
                    && SimulatorTestSupport.findNode(id: "onset-take-readout", in: session.store.root)?
                        .textContent.contains("Take 04") == true
            }
            #expect(onsetReady == true)
            await SimulatorTestSupport.settle(session)
            SimulatorTestSupport.expectNoDiagnostics(session)

            // Navigate to /composer and verify watchOS scene breakdown mounts cleanly
            let composerSeq = session.store.lastSequence
            await controller.open(url: SlateCatalog.url(path: "/composer"))
            let composerReady = await waitUntil {
                session.store.lastSequence > composerSeq
                    && session.url?.path == "/composer"
                    && SimulatorTestSupport.findNode(id: "scene-form", in: session.store.root) != nil
            }
            #expect(composerReady == true)
            await SimulatorTestSupport.settle(session)
            SimulatorTestSupport.expectNoDiagnostics(session)
        }

        await controller.shutdown()
        #expect(controller.activeSession == nil)
        #expect(!controller.engine.isStarted)
        #expect(FyreWatchTestHostSlot.shared.hostedView == nil)
    }
    #endif

    #if os(visionOS)
    @Test("visionOS ShowcaseRootView mounts /stage and /screening and toggles trailing Source Inspector without colliding with VML presentations")
    func visionOSNonCollidingSheetAndInspector() async throws {
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/stage"))

        try await SimulatorTestSupport.withMountedView(
            ShowcaseRootView(controller: controller),
            size: SimulatorTestSupport.defaultHostSize
        ) {
            let stageReady = await waitUntil {
                guard let root = controller.activeSession?.store.root else { return false }
                return controller.activeSession?.url?.path == "/stage"
                    && SimulatorTestSupport.findNode(id: "stage-vision-root", in: root) != nil
                    && SimulatorTestSupport.findNode(id: "stage-reality-view", in: root) != nil
                    && SimulatorTestSupport.findNode(id: "btn-stage-rotate", in: root) != nil
            }
            #expect(stageReady == true)
            let session = try #require(controller.activeSession)
            await SimulatorTestSupport.settle(session)
            SimulatorTestSupport.expectNoDiagnostics(session)

            // Toggle trailing Source Inspector on /stage while ornament + RealityView are mounted
            controller.showVMLInspector = true
            await SimulatorTestSupport.settle(session)
            let rotateBtn = try #require(SimulatorTestSupport.findNode(id: "btn-stage-rotate", in: session.store.root))
            session.activate(rotateBtn.id)
            let rotated = await waitUntil {
                SimulatorTestSupport.findNode(id: "stage-rig-readout", in: session.store.root)?
                    .textContent.contains("Orbit 70°") == true
            }
            #expect(rotated == true)
            #expect(controller.showVMLInspector == true)
            SimulatorTestSupport.expectNoDiagnostics(session)

            controller.showVMLInspector = false
            await SimulatorTestSupport.settle(session)

            // Navigate to /screening and present a VML sheet while trailing Source Inspector is open
            let screeningSeq = session.store.lastSequence
            await controller.open(url: SlateCatalog.url(path: "/screening"))
            let screeningReady = await waitUntil {
                session.store.lastSequence > screeningSeq
                    && session.url?.path == "/screening"
                    && SimulatorTestSupport.findNode(id: "screening-hero", in: session.store.root) != nil
            }
            #expect(screeningReady == true)
            await SimulatorTestSupport.settle(session)

            controller.showVMLInspector = true
            await SimulatorTestSupport.settle(session)
            session.navigate(to: SlateCatalog.url(path: "/films/salt-and-static"), presentationHint: .sheet)
            let hasSheet = await waitUntil {
                !session.navigation.modals.isEmpty
                    && session.url?.path == "/films/salt-and-static"
            }
            #expect(hasSheet == true)
            #expect(controller.showVMLInspector == true)
            await SimulatorTestSupport.settle(session)
            SimulatorTestSupport.expectNoDiagnostics(session)

            session.goBack()
            let sheetDismissed = await waitUntil { session.navigation.modals.isEmpty }
            #expect(sheetDismissed == true)
            controller.showVMLInspector = false
            await SimulatorTestSupport.settle(session)
            SimulatorTestSupport.expectNoDiagnostics(session)
        }

        await controller.shutdown()
    }
    #endif

    @Test("FyreImageLoader, FyreFontRegistry, and DX hooks operate cleanly on every Apple platform")
    func phase2MediaAndDXCrossPlatformSmoke() async throws {
        // Platform-adaptive cache ceiling (16 entries on watchOS, 64 elsewhere).
        let config = FyreImageLoaderConfiguration.default
        #if os(watchOS)
        #expect(config.maxEntries == 16)
        #expect(config.maxMemoryBytes == 16 * 1024 * 1024)
        #else
        #expect(config.maxEntries == 64)
        #expect(config.maxMemoryBytes == 64 * 1024 * 1024)
        #endif

        // Synthesize and decode an in-memory PNG via ImageIO on the target simulator OS.
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        let ctx = try #require(CGContext(
            data: nil,
            width: 16,
            height: 16,
            bitsPerComponent: 8,
            bytesPerRow: 16 * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ))
        ctx.setFillColor(red: 0.2, green: 0.6, blue: 1.0, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let cgImage = try #require(ctx.makeImage())
        let pngData = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(pngData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cgImage, nil)
        #expect(CGImageDestinationFinalize(dest))

        let decoded = try FyreImageFile.decode(pngData as Data, maxPixels: 128 * 128)
        #expect(decoded.pixelWidth == 16)
        #expect(decoded.pixelHeight == 16)

        // CoreText font registry rejects invalid payloads cleanly without crashing.
        let font = FyreFontFacePayload(tabID: 1, descriptor: FyreFontFaceDescriptor(family: "Bad"), data: Data("bad-font".utf8))
        let page = FyreFileUser(
            tabID: 1, nodeID: 0, page: URL(string: "https://app.example/"), pageStart: .now, files: FyreResourceLoader(ProgrammaticMockHost())
        )
        await #expect(throws: FyreFontRegistrationError.invalidFontData) { try await FyreFontRegistry().loadFile(for: font, on: page) }

        // DevTools safe teardown & highlight overlay state.
        #expect(FyreLoggers.subsystem == "dev.fyre.crane")
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        #if DEBUG
        engine.devToolsOptions = FyreDevToolsOptions(enabled: true, host: "127.0.0.1", port: 9555)
        #endif
        let session = try await engine.openTab()
        #if DEBUG
        #expect(engine.activeDevToolsInfo?.port == 9555)
        session.setHighlightedNode(7, label: "<Text#7>")
        #expect(session.highlightedNodeID == 7)
        #endif
        await engine.shutdown()
        #if DEBUG
        #expect(host.devToolsStopCount == 1)
        #expect(host.lifecycleTrace.last == .hostShutdown)
        #endif

        // Cross-platform checks: ARIA spec, Dynamic Type scale, display refresh,
        // file-picker UTType parsing, and programmatic scroll command validation.
        let spec = FyreAccessibilitySpec.parse(from: [
            "role": "heading",
            "aria-level": "2",
            "aria-label": "Dashboard",
            "aria-live": "polite",
        ])
        #expect(spec.resolvedTraits.contains(.isHeader))
        #expect(spec.resolvedHeadingLevel == .h2)
        #expect(spec.livePoliteness == .polite)
        #expect(FyreDynamicTypeScale.scaleFactor(for: .large) == 1.0)
        #expect(FyreDisplay.current.refreshRateHz >= 60.0)
        #expect(FyreFilePickerCoordinator.resolveContentTypes(from: ["image/*", ".pdf"]).contains(.pdf))
    }

    @Test("A page can use the clipboard, files, the share sheet and haptics where the device has them")
    func standardCapabilities() {
        #if os(tvOS)
        let expected: Set<String> = []
        #elseif os(watchOS)
        let expected: Set = [FyreCapabilityID.filePicker, FyreCapabilityID.files, FyreCapabilityID.haptics]
        #else
        var expected: Set = [
            FyreCapabilityID.clipboard, FyreCapabilityID.filePicker, FyreCapabilityID.files, FyreCapabilityID.share,
        ]
        #if os(macOS)
        expected.insert(FyreCapabilityID.haptics)
        #else
        if UIDevice.current.userInterfaceIdiom == .phone { expected.insert(FyreCapabilityID.haptics) }
        #endif
        #endif
        #expect(FyreElementRegistry.standard().registeredCapabilityIDs == expected)
    }

    #if !os(macOS) && !os(watchOS)
    @Test("The engine hears of a memory warning, and that it is not critical yet")
    func memoryWarning() async throws {
        FyreMemoryPressureMonitor.listensToSystem = true
        defer { FyreMemoryPressureMonitor.listensToSystem = false }
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        _ = try await engine.openTab()
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        #expect(await waitUntil { !host.memoryPressureEvents.isEmpty })
        #expect(host.memoryPressureEvents == [.warning])
        await engine.shutdown()
    }
    #endif

    #if os(watchOS)
    /// An `ImageRenderer` draws nothing of this view, so `WindowlessDrawingTests` cannot compare a picture of it.
    @Test("The texts of a <ContentUnavailableView> are as large and as far apart on a watch as in SwiftUI")
    func contentUnavailable() async throws {
        @MainActor final class Frames { var values: [String: CGRect] = [:] }
        let frames = Frames()
        func measured(_ text: String) -> some View {
            SwiftUI.Text(text).onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.values[text] = $0 }
        }
        let texts = ["Offline", "Try again when the watch is near its phone"]
        try await SimulatorTestSupport.withMountedView(
            SwiftUI.ContentUnavailableView { measured(texts[0]) } description: { measured(texts[1]) } actions: { SwiftUI.EmptyView() },
            size: SimulatorTestSupport.defaultHostSize
        ) {
            let settled = await waitUntilStill {
                frames.values.count == 2 && frames.values.values.allSatisfy { $0.width > 0 && $0.height > 0 } ? frames.values : nil
            }
            #expect(settled != nil)
        }
        let expected = try texts.map { try #require(frames.values[$0]) }

        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <ContentUnavailableView><Text id="label">\(texts[0])</Text><Text id="description" template="description">\(texts[1])</Text></ContentUnavailableView>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        try await SimulatorTestSupport.withMountedView(
            FyreView(session: session), size: SimulatorTestSupport.defaultHostSize
        ) {
            let hasBody = await waitUntil { session.hasRenderedBody }
            #expect(hasBody)
            await SimulatorTestSupport.settle(session)
            let boxes = try ["label", "description"].map { id in
                let node = try #require(session.store.root?.descendant(withID: id))
                return try #require(session.geometry.layoutBox(for: node.id))
            }
            for (box, frame) in zip(boxes, expected) {
                #expect(abs(box.width - frame.width) < 0.5 && abs(box.height - frame.height) < 0.5, "\(box) and \(frame)")
            }
            #expect(abs(boxes[1].y - boxes[0].y - (expected[1].minY - expected[0].minY)) < 0.5, "\(boxes) and \(expected)")
        }
        SimulatorTestSupport.expectNoDiagnostics(session)
        await engine.shutdown()
    }

    @Test("A page can ask SwiftUI for a picker with seconds, and its value and its range have them, too")
    func timeWithSeconds() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <VStack>
            <DatePicker id="split" displayedComponents="hourMinuteAndSecond" value="18:30:15" max="18:30:20">Split</DatePicker>
            <DatePicker id="start" displayedComponents="hourMinuteAndSecond" value="18:30">Start</DatePicker>
            <DatePicker id="alarm" displayedComponents="hourAndMinute" value="18:30:15">Alarm</DatePicker>
        </VStack>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        try await SimulatorTestSupport.withMountedView(
            FyreView(session: session), size: SimulatorTestSupport.defaultHostSize
        ) {
            #expect(await waitUntil { session.hasRenderedBody })
            let pickers = ["split", "start", "alarm"].compactMap { session.store.root?.descendant(withID: $0) }
            #expect(pickers.map(\.controlState) == ["18:30:15", "18:30:00", "18:30"].map { .date(iso8601: $0) })
            #expect(pickers.map { FyreSwiftUI.DatePicker(node: $0).components } == [.hourMinuteAndSecond, .hourMinuteAndSecond, .hourAndMinute])

            // The engine knows the range to the second, too.
            let picker = try #require(pickers.first)
            session.editControl(picker.id, state: .date(iso8601: "18:30:40"))
            #expect(await waitUntil { picker.controlState == .date(iso8601: "18:30:20") })
        }
        await engine.shutdown()
    }

    @Test("A page on a watch can pick photos, but no files, and cannot save any")
    func filesOnAWatch() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Text>Hello</Text>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let page = CallingPage(host: host, tabID: session.id)
        for (target, method, argument) in [
            ("fyre.filePicker", "pick", "{}"), ("fyre.filePicker", "pick", #"{"source":"files"}"#),
            ("fyre.files", "save", #"{"name":"a.txt","text":"a"}"#),
        ] {
            guard case .error(let error) = await page.call(target, method, argument) else {
                Issue.record("\(target) \(method) \(argument)")
                continue
            }
            #expect(error.name == .notFound)
        }

        // No view shows this page, so the picker does not open.
        let pick = page.startCall("fyre.filePicker", "pick", #"{"source":"photos"}"#)
        #expect(await waitUntil { engine.filePickerCoordinator.activeRequest != nil })
        engine.filePickerCoordinator.cancelRequest(id: try #require(engine.filePickerCoordinator.activeRequest).id)
        #expect(await waitUntil { page.answer(to: pick) != nil })
        #expect(page.answer(to: pick) == .value(json: #"{"cancelled":true,"files":[]}"#))
        await engine.shutdown()
    }

    /// `FormDataTests` uses the controls of the other systems themselves. Nothing can do that on a watch.
    @Test("The controls that a watch has are part of a form, and the server gets their values")
    func formOnAWatch() async throws {
        let received = Mutex<[URLQueryItem]?>(nil)
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <ScrollView><WebForm action="/send" method="post">
            <TextField id="text" name="text" value="Ada">Text</TextField>
            <TextField id="number" name="number" type="number" value="1.5">Number</TextField>
            <SecureField id="password" name="password">Password</SecureField>
            <TextFieldLink id="link" name="link">Link</TextFieldLink>
            <Toggle id="news" name="news">News</Toggle>
            <Picker id="plan" name="plan"><Text template="label">Plan</Text><Text>Free</Text><Text>Team</Text></Picker>
            <Slider id="size" name="size" min="0" max="10" step="1">Size</Slider>
            <Stepper id="guests" name="guests" value="3">Guests</Stepper>
            <DatePicker id="party" name="party" value="2026-12-24T17:30:00Z">Party</DatePicker>
            <DatePicker name="birthday" displayedComponents="date" value="2026-12-24">Birthday</DatePicker>
            <Button id="send" type="submit">Send</Button>
        </WebForm></ScrollView>
        """)
        host.registerDynamicRoute("/send") { request in
            received.withLock { $0 = request.formData }
            return .vml("<Text>Thanks</Text>")
        }
        let engine = FyreEngine(host: host)
        engine.setClientProfile(.currentSystemDefault(timeZone: try #require(TimeZone(identifier: "Europe/Berlin"))))
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        try await SimulatorTestSupport.withMountedView(FyreView(session: session), size: SimulatorTestSupport.defaultHostSize) {
            #expect(await waitUntil { session.hasRenderedBody })
            let edits: [(String, FyreControlState)] = [
                ("text", .text(value: "Grace")), ("number", .text(value: "2.5")), ("password", .text(value: "swordfish")),
                ("link", .text(value: "Hello")), ("news", .checked(true)), ("plan", .selection(values: ["Team"])),
                ("size", .numeric(value: 7, min: 0, max: 10, step: 1)),
                ("guests", .numeric(value: 4, min: nil, max: nil, step: nil)),
                ("party", .date(iso8601: "2026-12-25T07:45")),
            ]
            for (id, state) in edits {
                let control = try #require(SimulatorTestSupport.findNode(id: id, in: session.store.root))
                session.editControl(control.id, state: state, isFinal: true)
            }
            session.activate(try #require(SimulatorTestSupport.findNode(id: "send", in: session.store.root)).id)
            #expect(await waitUntil { received.withLock { $0 != nil } })
        }
        #expect(received.withLock { $0 ?? [] }.map(\.description) == [
            "text=Grace", "number=2.5", "password=swordfish", "link=Hello", "news=true", "plan=Team", "size=7", "guests=4",
            "party=2026-12-25T07:45", "birthday=2026-12-24",
        ])
        await engine.shutdown()
    }

    /// Nothing can tap on a watch from a test, so this asks which view stands there.
    @Test("A `readonly` <TextFieldLink> is a button with the same label that opens no input")
    func readOnlyTextFieldLink() throws {
        func shownView(_ attributes: [String: String]) throws -> String {
            let node = FyreNode(
                id: FyreNodeID(1), kind: .element, tagName: "TextFieldLink", attributes: attributes, controlState: .text(value: "A-17"))
            let control = FyreFormControl<String>(
                node: node, type: .text, page: FyreRenderContext.detached.withNode(node), timeZone: .gmt, stateAttributes: [])
            let body = FyreSwiftUI.TextFieldLink(control: control).body
            let shown = try #require(Mirror(reflecting: body).descendant("storage").flatMap { Mirror(reflecting: $0).children.first })
            return String(describing: type(of: shown.value))
        }
        #expect(try shownView([:]).hasPrefix("TextFieldLink<"))
        #expect(try shownView(["readonly": ""]).hasPrefix("Button<"))
    }

    /// The rows of a list as it stands on the screen now. Nothing can tap on a watch from a test, so this says whether the user can select one.
    private static func rows(of list: FyreNode) -> FyreRowContainer? {
        func rows(in value: Any, depth: Int = 0) -> FyreRowContainer? {
            if let rows = value as? FyreRowContainer { return rows }
            let mirror = Mirror(reflecting: value)
            guard depth < 20, mirror.displayStyle != .class else { return nil }
            return mirror.children.lazy.compactMap { rows(in: $0.value, depth: depth + 1) }.first
        }
        return rows(in: FyreSwiftUI.List(node: list).body)
    }

    @Test("A list for several rows has no selection on a watch. Its form sends what the page says, and the author reads why")
    func listForSeveralRows() async throws {
        let received = Mutex<[URLQueryItem]?>(nil)
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <WebForm action="/send" method="post">
            <List id="days" name="days" selection='["mon","tue"]'>
                <Text tag="mon">Monday</Text><Text tag="tue">Tuesday</Text><Text tag="wed">Wednesday</Text>
            </List>
            <Button id="send" type="submit">Send</Button>
        </WebForm>
        """)
        host.registerDynamicRoute("/send") { request in
            received.withLock { $0 = request.formData }
            return .vml("<Text>Thanks</Text>")
        }
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        func messages() -> [String] {
            session.debugDiagnostics.map(\.message).filter { $0.contains("no list with several selected rows") }
        }
        try await SimulatorTestSupport.withMountedView(FyreView(session: session), size: SimulatorTestSupport.defaultHostSize) {
            #expect(await waitUntil { session.hasRenderedBody && !messages().isEmpty })
            let list = try #require(SimulatorTestSupport.findNode(id: "days", in: session.store.root))
            #expect(Self.rows(of: list)?.isSelectable == false)

            // The page can change its mind while it is open.
            for (selection, isSelectable) in [("wed", true), ("[]", false), ("", true), (#"["wed","mon"]"#, false)] {
                host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: list.id, name: "selection", value: selection)])
                #expect(await waitUntil { list.attributes["selection"] == selection })
                #expect(Self.rows(of: list)?.isSelectable == isSelectable, "\(selection)")
            }
            _ = await waitUntilStill { session.debugDiagnostics.count }
            #expect(messages().count == 1, "\(messages())")

            session.activate(try #require(SimulatorTestSupport.findNode(id: "send", in: session.store.root)).id)
            #expect(await waitUntil { received.withLock { $0 != nil } })
        }
        #expect(received.withLock { $0 ?? [] }.map(\.description).sorted() == ["days=mon", "days=wed"])
        await engine.shutdown()
    }

    /// A watch has no room for a message at the control.
    @Test("A form with a wrong value shows an alert, until the user corrects the value")
    func wrongValueOnAWatch() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <ScrollView><WebForm action="/send" method="post">
            <TextField id="mail" name="mail" required="true">Mail</TextField>
            <Button id="send" type="submit">Send</Button>
        </WebForm></ScrollView>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        try await SimulatorTestSupport.withMountedView(FyreView(session: session), size: SimulatorTestSupport.defaultHostSize) {
            #expect(await waitUntil { session.hasRenderedBody })
            let mail = try #require(SimulatorTestSupport.findNode(id: "mail", in: session.store.root))
            session.activate(try #require(SimulatorTestSupport.findNode(id: "send", in: session.store.root)).id)
            let text = try #require(FyreValidationMessage.texts(in: .current).first { $0.key == "valueMissing" }?.text)
            #expect(await waitUntil { session.activeDialog?.kind == .alert(message: text) })
            #expect(mail.wrongValue?.message == text)

            session.respondToDialog(.accepted(text: nil))
            session.editControl(mail.id, state: .text(value: "ada@example.com"), isFinal: true)
            #expect(await waitUntil { mail.wrongValue == nil && session.activeDialog == nil })
            // No check of the focus: on a watch, a `TextField` takes none from `@FocusState`.
        }
        await engine.shutdown()
    }

    /// SwiftUI loses such a sheet, and every later one. `AfterAlertTests` says more about it, but does not run on a watch.
    @Test("A sheet that a page opens together with an alert comes after it, and the next one comes, too")
    func sheetAndAlertOnAWatch() async throws {
        try await withAlertAndSheet { change in
            for asks in [true, false] {
                change(asks, true)
                // SwiftUI closes the open alert to show the sheet.
                #expect(await waitUntil { SimulatorTestSupport.viewInFront?.contains("Presentation") == true })
                change(false, false)
                #expect(await waitUntil { SimulatorTestSupport.viewInFront == nil })
            }
        }
    }

    /// SwiftUI loses such an alert, and closes the sheet as well.
    @Test("An alert that a page opens while a sheet still opens comes after it, and the next ones come, too")
    func alertDuringASheetOnAWatch() async throws {
        try await withAlertAndSheet { change in
            change(false, true)
            #expect(await waitUntil { SimulatorTestSupport.viewInFront != nil })
            change(true, true)
            // SwiftUI closes the open sheet to show the alert of the page behind it.
            #expect(await waitUntil { SimulatorTestSupport.viewInFront?.contains("Alert") == true })
            change(false, false)
            #expect(await waitUntil { SimulatorTestSupport.viewInFront == nil })
            for asks in [false, true] {
                change(asks, !asks)
                #expect(await waitUntil { SimulatorTestSupport.viewInFront?.contains(asks ? "Alert" : "Presentation") == true })
                change(false, false)
                #expect(await waitUntil { SimulatorTestSupport.viewInFront == nil })
            }
        }
    }

    /// Shows a page that can open an alert and a sheet, and gives `verify` a way to do that.
    private func withAlertAndSheet(
        _ verify: @MainActor (_ change: @MainActor (_ asks: Bool, _ open: Bool) -> Void) async throws -> Void
    ) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <VStack id="page" asks="false" open="false"
            style="alert('Question', isPresented: attr(asks), actions: :answers).sheet(isPresented: attr(open), content: :content)">
            <Text>Page</Text><Button template="answers">OK</Button><Text template="content">Sheet</Text>
        </VStack>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        try await SimulatorTestSupport.withMountedView(FyreView(session: session), size: SimulatorTestSupport.defaultHostSize) {
            #expect(await waitUntil { session.hasRenderedBody })
            let page = try #require(SimulatorTestSupport.findNode(id: "page", in: session.store.root))
            try await verify { asks, open in
                host.emitOps(tabID: session.id, ops: [
                    .setAttribute(nodeID: page.id, name: "asks", value: "\(asks)"),
                    .setAttribute(nodeID: page.id, name: "open", value: "\(open)"),
                ])
            }
        }
        await engine.shutdown()
    }
    #endif

    /// On a watch, SwiftUI only shows the first of several views on a sheet.
    @Test("A sheet shows all elements at its top", arguments: [false, true])
    func severalElementsOnASheet(isOpenedByStyle: Bool) async throws {
        func texts(_ attributes: String) -> String {
            "<Text id='one' \(attributes)>One</Text><Text id='two' \(attributes)>Two</Text>"
        }
        let address = try #require(URL(string: "https://fyre.local/"))
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: isOpenedByStyle ? """
        <VStack open="true" style="sheet(isPresented: attr(open), content: :form)">\(texts("template='form'"))</VStack>
        """ : "<Text>Behind</Text>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: address)
        try await SimulatorTestSupport.withMountedView(FyreView(session: session), size: SimulatorTestSupport.defaultHostSize) {
            if !isOpenedByStyle {
                host.loadVML(texts(""), into: session.id, url: address.appending(path: "form"), presentationHint: .sheet)
            }
            session.receiveMeasurementRequest(.untilStopped)
            let areShown = await waitUntil {
                ["one", "two"].allSatisfy { id in
                    SimulatorTestSupport.findNode(id: id, in: session.store.root).map { session.geometry.isRendered($0.id) } == true
                }
            }
            #expect(areShown)
        }
        await engine.shutdown()
    }

    #if os(visionOS)
    /// SwiftUI ends the app a moment after a window has lost its content while a sheet still opened in it (#496).
    @Test("A window of a test can close while its sheet still opens")
    func closesWhileSheetOpens() async throws {
        let page = SwiftUI.Text("Page").sheet(isPresented: .constant(true)) { SwiftUI.Text("Sheet") }
        let window = HostedWindow(page, size: SimulatorTestSupport.defaultHostSize)
        #expect(window.isMoving)
        window.close()
        #expect(await waitUntil { window.window.rootViewController == nil })
        #expect(await staysTrue { window.window.isHidden })
    }
    #endif

    // `CollectionTests` compares such lists with SwiftUI, but does not run on a watch.
    @Test("A long list shows an element of the app that styles its row")
    func styledRowInALongList() async throws {
        var isShown = false
        let registry = FyreElementRegistry.standard()
        registry.registerView("Red") { _ in
            SwiftUI.Text("Red").listRowBackground(SwiftUI.Color.red).onAppear { isShown = true }
        }
        let host = LocalVMLMockHost()
        host.registerRoute("/list", vml: "<List><Red />\(String(repeating: "<Text>Row</Text>", count: 500))</List>")
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/list"))
        try await SimulatorTestSupport.withMountedView(
            FyreView(session: session),
            size: SimulatorTestSupport.defaultHostSize
        ) {
            #expect(await waitUntil { isShown })
        }
        await engine.shutdown()
    }

    // MARK: 7. Device-Native RFC 9110 Accept Negotiation & Platform-Exclusive Views

    @Test("Dynamic route negotiates live RFC 9110 Accept header and renders platform-exclusive views cleanly")
    func deviceNativeNegotiatesAndRendersPlatformViews() async throws {
        let host = LocalVMLMockHost()
        let negotiatedHeader = Mutex<String?>(nil)
        host.registerDynamicRoute("/device-native") { request in
            negotiatedHeader.withLock { $0 = request.accept.rawHeader }
            let profile = request.accept.profile
            switch profile.target {
            case .visionos:
                return .vml("""
                <VStack id="platform-root" spacing="12" style="padding(16).ornament(attachmentAnchor: .scene(.bottom), ornament: :controls)">
                    <HStack id="platform-ornament" template="controls" spacing="8" style="padding(10).glassBackgroundEffect(in: .capsule)">
                        <Text>Spatial Controls</Text>
                    </HStack>
                    <Text>Target: \(profile.target.rawValue)</Text>
                    <RealityView id="platform-reality" style="frame(maxWidth: .infinity, minHeight: 200, maxHeight: 240)">
                        <Box id="platform-cube" width="0.12" height="0.12" depth="0.12" color="#38BDF8" />
                    </RealityView>
                </VStack>
                """)
            case .macos:
                return .vml("""
                <HSplitView id="platform-hsplit">
                    <ScrollView style="frame(minWidth: 180, idealWidth: 230, maxWidth: 300)">
                        <VStack alignment="leading" spacing="12" style="padding(16).frame(maxWidth: .infinity, alignment: .leading)">
                            <Button id="platform-shortcut" style='buttonStyle(.bordered).keyboardShortcut("1", modifiers: .command)'>
                                <Text>Workspace</Text>
                            </Button>
                            <PasteButton id="platform-paste" />
                        </VStack>
                    </ScrollView>
                    <VSplitView id="platform-vsplit">
                        <ScrollView style="frame(minHeight: 160, idealHeight: 240)">
                            <VStack alignment="leading" spacing="8" style="padding(16).frame(maxWidth: .infinity, alignment: .leading)">
                                <Text>Target: \(profile.target.rawValue)</Text>
                            </VStack>
                        </ScrollView>
                        <VStack alignment="leading" spacing="8" style="padding(14).frame(minHeight: 160, maxHeight: .infinity)">
                            <Table id="platform-table" selection="target" style="frame(maxWidth: .infinity, maxHeight: .infinity)">
                                <TableColumn title="Parameter" />
                                <TableColumn title="Value" />
                                <TableRow id="target">
                                    <Text>target</Text>
                                    <Text>\(profile.target.rawValue)</Text>
                                </TableRow>
                                <TableRow id="scheme">
                                    <Text>color-scheme</Text>
                                    <Text>\(profile.colorScheme.rawValue)</Text>
                                </TableRow>
                            </Table>
                        </VStack>
                    </VSplitView>
                </HSplitView>
                """)
            case .tvos:
                return .vml("""
                <ScrollView id="platform-scroll">
                    <VStack id="platform-section" alignment="leading" spacing="24" style="padding(40).focusSection()">
                        <Text>Target: \(profile.target.rawValue)</Text>
                        <Button id="platform-card" style="buttonStyle(.card)">
                            <VStack style="padding(24)">
                                <Text>Featured</Text>
                            </VStack>
                        </Button>
                    </VStack>
                </ScrollView>
                """)
            case .watchos:
                return .vml("""
                <TabView id="platform-tabs" style="tabViewStyle(.verticalPage)">
                    <VStack id="platform-crown" crownValue="64" spacing="8" style="padding(8).frame(maxWidth: .infinity, maxHeight: .infinity).focusable(true).digitalCrownRotation(attr(crownValue))">
                        <Text>Target: \(profile.target.rawValue)</Text>
                        <Gauge id="platform-gauge" value="64" min="0" max="100" style="gaugeStyle(.accessoryCircular)">
                            <Text template="label">Dial</Text>
                        </Gauge>
                    </VStack>
                    <VStack spacing="8" style="padding(8)">
                        <TextFieldLink id="platform-textlink" prompt="Quick Note">
                            <Text>Dictate</Text>
                        </TextFieldLink>
                    </VStack>
                </TabView>
                """)
            case .ios, .ipados:
                return .vml("""
                <ScrollView id="platform-scroll">
                    <VStack alignment="leading" spacing="12" style="padding(16)">
                        <HStack>
                            <Text>Target: \(profile.target.rawValue)</Text>
                            <Spacer />
                            <EditButton id="platform-edit" />
                        </HStack>
                        <List id="platform-list" style="listStyle(.insetGrouped).frame(height: 160)">
                            <Section style="onDelete(perform: delete)">
                                <Text>Capability</Text>
                            </Section>
                        </List>
                        <MultiDatePicker id="platform-multidate" selection="2026-12-10">
                            <Text>Schedule</Text>
                        </MultiDatePicker>
                        <ColorPicker id="platform-color" selection="#007AFF">
                            <Text>Accent</Text>
                        </ColorPicker>
                    </VStack>
                </ScrollView>
                """)
            }
        }

        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/device-native"))

        try await SimulatorTestSupport.withMountedView(FyreView(session: session), size: SimulatorTestSupport.defaultHostSize) {
            await SimulatorTestSupport.settle(session)

            let header = try #require(host.lastRequestAcceptHeader(for: session.id))
            let parsed = try #require(FyreAcceptHeader.parse(header))
            let routeHeader = try #require(negotiatedHeader.withLock { $0 })
            #expect(FyreAcceptHeader.parse(routeHeader)?.profile.target == parsed.profile.target)
            let root = try #require(session.store.root)

            #if os(visionOS)
            #expect(parsed.profile.target == .visionos)
            #expect(SimulatorTestSupport.findNode(id: "platform-reality", in: root)?.tagName == "RealityView")
            #expect(SimulatorTestSupport.findNode(id: "platform-root", in: root)?.style?.contains("ornament(") == true)
            #expect(SimulatorTestSupport.findNode(id: "platform-ornament", in: root)?.style?.contains("glassBackgroundEffect(") == true)
            #elseif os(macOS)
            #expect(parsed.profile.target == .macos)
            #expect(SimulatorTestSupport.findNode(id: "platform-hsplit", in: root)?.tagName == "HSplitView")
            #expect(SimulatorTestSupport.findNode(id: "platform-vsplit", in: root)?.tagName == "VSplitView")
            #expect(SimulatorTestSupport.findNode(id: "platform-paste", in: root)?.tagName == "PasteButton")
            #expect(SimulatorTestSupport.findNode(id: "platform-table", in: root)?.tagName == "Table")
            #elseif os(tvOS)
            #expect(parsed.profile.target == .tvos)
            #expect(SimulatorTestSupport.findNode(id: "platform-section", in: root)?.style?.contains("focusSection()") == true)
            #expect(SimulatorTestSupport.findNode(id: "platform-card", in: root)?.style?.contains("buttonStyle(.card)") == true)
            #elseif os(watchOS)
            #expect(parsed.profile.target == .watchos)
            #expect(SimulatorTestSupport.findNode(id: "platform-crown", in: root)?.style?.contains("digitalCrownRotation(attr(crownValue))") == true)
            #expect(SimulatorTestSupport.findNode(id: "platform-tabs", in: root)?.style?.contains("tabViewStyle(.verticalPage)") == true)
            #expect(SimulatorTestSupport.findNode(id: "platform-textlink", in: root)?.tagName == "TextFieldLink")
            #else
            #expect(parsed.profile.target == .ios || parsed.profile.target == .ipados)
            #expect(SimulatorTestSupport.findNode(id: "platform-edit", in: root)?.tagName == "EditButton")
            #expect(SimulatorTestSupport.findNode(id: "platform-multidate", in: root)?.tagName == "MultiDatePicker")
            #expect(SimulatorTestSupport.findNode(id: "platform-color", in: root)?.tagName == "ColorPicker")
            #endif

            SimulatorTestSupport.expectNoDiagnostics(session)
        }

        #if os(macOS)
        // Regression test: resizing nested HSplitView + VSplitView + Table inside a SwiftUI
        // NavigationSplitView beside a toggleable trailing side panel must never trigger AppKit's
        // SplitViewChildController infinite constraint-update crash.
        let panelState = SplitViewSidePanelState()
        let harness = SplitViewSidePanelHarness(session: session, state: panelState)
        func pageWidth() -> Double? {
            let content = SimulatorTestSupport.findNode(id: "platform-hsplit", in: session.store.root)
            return content.flatMap { session.geometry.layoutBox(for: $0.id)?.width }
        }
        try await SimulatorTestSupport.withMountedView(harness, size: CGSize(width: 1200, height: 800)) {
            session.receiveMeasurementRequest(.untilStopped)
            let settledWidth = await waitUntilStill { pageWidth() }
            let fullWidth = try #require(settledWidth)
            for isShown in [true, false, true] {
                panelState.showSidePanel = isShown
                let hasMadeRoom = await waitUntil { pageWidth().map { ($0 < fullWidth) == isShown } ?? false }
                #expect(hasMadeRoom)
                _ = await waitUntilStill { pageWidth() }
            }
            #expect(session.debugDiagnostics.isEmpty)
        }
        #endif

        await engine.shutdown()
    }

    @Test("Remote @font-face registration succeeds on target CoreText/libGSFont without duplicate-name failure")
    func remoteFontRegistrationSucceedsOnTargetPlatform() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <vml>
            <head>
                <FontFace family="Editorial" src="https://fonts.example/editorial.ttf" />
                <FontFace family="Typewriter" src="https://fonts.example/typewriter.ttf" />
            </head>
            <body>
                <VStack>
                    <Text style='font(.custom("Editorial", size: 20))'>Editorial</Text>
                    <Text style='font(.custom("Typewriter", size: 20))'>Typewriter</Text>
                </VStack>
            </body>
        </vml>
        """)
        let server = FileServer(files: [
            "https://fonts.example/editorial.ttf": BoxFont.file(named: "Georgia", width: 2000),
            "https://fonts.example/typewriter.ttf": BoxFont.file(named: "Courier", width: 1000),
        ])
        server.serve(host)

        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil {
            guard let fonts = session.pageFiles.fonts else { return false }
            return fonts.resolveCustomFont(family: "Editorial").matchedAlias
                && fonts.resolveCustomFont(family: "Typewriter").matchedAlias
        })

        let page = FyreFileUser(
            tabID: session.id, nodeID: 0, page: session.pageURL, pageStart: .now, files: engine.files
        )
        for name in ["editorial", "typewriter"] {
            let address = URL(string: "https://fonts.example/\(name).ttf")
            let font = FyreFontFacePayload(tabID: session.id, descriptor: FyreFontFaceDescriptor(family: name, sourceURL: address))
            let file = try await engine.fontRegistry.loadFile(for: font, on: page)
            #expect(!file.font.postScriptNames.isEmpty)
        }
        #expect(session.debugDiagnostics.isEmpty)
        await engine.shutdown()
    }

    @Test("Two sites can load fonts with the same names, or with the one of a system font, and only get their own")
    func fontsOfDifferentSites() async throws {
        let registry = FyreFontRegistry()
        let engine = FyreEngine(host: ProgrammaticMockHost(), fontRegistry: registry)
        let session = try await engine.openTab()
        /// How wide SwiftUI draws the letter A in a stack, which can make it bold.
        func width(of family: String, on page: FyrePageFonts, isBold: Bool = false) -> Int? {
            let name = page.resolveCustomFont(family: family).coreTextName
            return ImageRenderer(content: SwiftUI.HStack {
                SwiftUI.Text("A").font(.custom(name, fixedSize: 20))
            }.bold(isBold)).cgImage?.width
        }
        func load(_ family: String, weight: FyreFontWeight = .regular, _ file: Data, for page: (fonts: FyrePageFonts, address: String)) async {
            let descriptor = FyreFontFaceDescriptor(family: family, weight: weight)
            page.fonts.receive(FyreFontFacePayload(tabID: 1, descriptor: descriptor, data: file), for: URL(string: page.address))
            let isThere = await waitUntil { page.fonts.resolveCustomFont(family: family, weight: weight).matchedWeight }
            #expect(isThere)
        }
        let withoutFonts = FyrePageFonts(registry, in: session)
        let systemWidth = width(of: "Georgia", on: withoutFonts)
        let pages = ["https://app.example/", "https://shop.example/"].map { (fonts: FyrePageFonts(registry, in: session), address: $0) }
        for name in ["Qeorgia", "Georgia"] {
            await load("Brand \(name)", BoxFont.file(named: name, width: 2000), for: pages[0])
            await load("Brand \(name)", BoxFont.file(named: name, width: 500), for: pages[1])
            for family in [name, "Brand \(name)"] {
                #expect(pages.map { width(of: family, on: $0.fonts) } == [40, 10])
            }
        }
        #expect(width(of: "Georgia", on: withoutFonts) == systemWidth)
        #expect(registry.registeredFontCount == 4)

        // Only the first site has a bold file, too.
        await load("Brand Qeorgia", weight: .bold, BoxFont.file(width: 1500, isBold: true), for: pages[0])
        #expect(pages.map { width(of: "Brand Qeorgia", on: $0.fonts, isBold: true) } == [30, 10])
        // Only the test keeps the tab, and its fonts need it.
        withExtendedLifetime(session) {}
        await engine.shutdown()
    }

    @Test("A bold stack finds the bold font of a page on this system, whatever the file says about itself")
    func boldFontOfAnotherFamily() async throws {
        let engine = FyreEngine(host: ProgrammaticMockHost())
        let session = try await engine.openTab()
        for bold in [BoxFont.file(named: "Boxbold", isBold: true), BoxFont.file(named: "Boxbold"), BoxFont.file()] {
            let page = FyrePageFonts(FyreFontRegistry(), in: session)
            for (weight, file) in [(.regular, BoxFont.file(width: 1000)), (.bold, bold)] as [(FyreFontWeight, Data)] {
                let descriptor = FyreFontFaceDescriptor(family: "Brand", weight: weight)
                page.receive(FyreFontFacePayload(tabID: 1, descriptor: descriptor, data: file), for: URL(string: "https://app.example/"))
            }
            func width(isBold: Bool) -> Int? {
                let text = SwiftUI.Text("A").font(.custom(page.resolveCustomFont(family: "Brand").coreTextName, fixedSize: 20))
                return ImageRenderer(content: SwiftUI.HStack { text }.bold(isBold)).cgImage?.width
            }
            #expect(await waitUntil { [false, true].map { width(isBold: $0) } == [20, 40] })
        }
        // Only the test keeps the tab, and its fonts need it.
        withExtendedLifetime(session) {}
        await engine.shutdown()
    }

    @Test("A page gets each weight of a variable font on this system", arguments: [true, false])
    func weightsOfVariableFont(hasNamedWeights: Bool) async throws {
        let engine = FyreEngine(host: ProgrammaticMockHost())
        let session = try await engine.openTab()
        let page = FyrePageFonts(FyreFontRegistry(), in: session)
        for weight in FyreFontWeight.allCases {
            page.receive(FyreFontFacePayload(
                tabID: 1, descriptor: FyreFontFaceDescriptor(family: "Brand", weight: weight),
                data: BoxFont.variableFile(hasNamedWeights: hasNamedWeights)
            ), for: URL(string: "https://app.example/"))
        }
        /// In tenths of the size of the font, because SwiftUI rounds up.
        func width(_ weight: FyreFontWeight, isBold: Bool = false) -> Int? {
            let name = page.resolveCustomFont(family: "Brand", weight: weight).coreTextName
            let text = SwiftUI.Text("A").font(.custom(name, fixedSize: 100))
            return ImageRenderer(content: SwiftUI.HStack { text }.bold(isBold)).cgImage.map { $0.width / 10 }
        }
        func widths() -> [Int?] { FyreFontWeight.allCases.map { width($0) } }
        let expected = FyreFontWeight.allCases.map { 6 + $0.rawValue / 100 }
        // The rules come one after the other.
        _ = await waitUntil(timeout: .seconds(5)) { widths() == expected }
        #expect(widths() == expected)
        #expect(width(.regular, isBold: true) == 13)
        // Only the test keeps the tab, and its fonts need it.
        withExtendedLifetime(session) {}
        await engine.shutdown()
    }

    @Test("A text that waits for its font shows nothing on this system, and takes the space of the font that is there")
    func textThatWaitsForItsFont() async throws {
        let server = FileServer()
        let host = ProgrammaticMockHost()
        server.serve(host)
        let registry = FyreFontRegistry(configuration: FyreFontRegistryConfiguration(blockDisplayTimeout: .seconds(600)))
        let engine = FyreEngine(host: host, fontRegistry: registry)
        let session = try await engine.openTab()
        let page = FyrePageFonts(registry, in: session)
        for (name, weight) in [("regular", .regular), ("bold", .bold)] as [(String, FyreFontWeight)] {
            let address = URL(string: "https://app.example/\(name).ttf")
            let descriptor = FyreFontFaceDescriptor(family: "Brand", sourceURL: address, weight: weight, display: .block)
            page.receive(FyreFontFacePayload(tabID: 1, descriptor: descriptor), for: URL(string: "https://app.example/"))
        }
        // Render a visible letter first so a cold Metal pipeline cannot make waiting text pass by accident.
        let fallback = try #require(await renderedDrawing(of: SwiftUI.HStack {
            SwiftUI.Text("A").font(.custom("There is no such font", fixedSize: 20))
        }))
        func look(isBold: Bool) -> String {
            let name = page.resolveCustomFont(family: "Brand").coreTextName
            let text = SwiftUI.Text("A").font(.custom(name, fixedSize: 20))
            let image = ImageRenderer(content: SwiftUI.HStack { text }.bold(isBold)).cgImage
            guard let drawing = image.flatMap({ Drawing($0, scale: 1) }) else { return "no picture" }
            return "\(drawing.width) points of \(drawing.isBlank ? "nothing" : "a letter")"
        }
        #expect(look(isBold: false) == "\(fallback.width) points of nothing")
        #expect(look(isBold: true).hasSuffix("points of nothing"))
        server.deliver(BoxFont.file(width: 1000), at: "https://app.example/regular.ttf")
        #expect(await waitUntil { look(isBold: false) == "20 points of a letter" })
        #expect(look(isBold: true) == "20 points of nothing")
        server.deliver(BoxFont.file(isBold: true), at: "https://app.example/bold.ttf")
        #expect(await waitUntil { look(isBold: true) == "40 points of a letter" })
        #expect(look(isBold: false) == "20 points of a letter")
        // Only the test keeps the tab, and its fonts need it.
        withExtendedLifetime(session) {}
        await engine.shutdown()
    }
}

#if os(iOS) || os(tvOS)
@MainActor
@Suite("The focus of the page", .oneAtATime)
struct PageFocusTests {
    /// Where the user goes from the first field: to the second one, or only away. On an Apple TV, that is to the button.
    nonisolated static var next: [FyreNodeID?] {
        #if os(tvOS)
        [3, 4]
        #else
        [3, nil]
        #endif
    }

    @Test("The page can bring the user back to a field, each time that the user has left it", arguments: next)
    func focusesAgain(next: FyreNodeID?) async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        func element(_ id: FyreNodeID, _ name: String, _ children: [FyreSubtreeNode] = []) -> FyreSubtreeNode {
            FyreSubtreeNode(id: id, kind: .element, tagName: name, children: children)
        }
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [
                element(10, "VStack", [
                    element(2, "TextField"), element(3, "TextField"),
                    element(4, "Button", [FyreSubtreeNode(id: 5, kind: .text, textValue: "Save")]),
                ]),
            ])),
            .setFocus(nodeID: 2),
        ])
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 600, height: 600))
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared && window.fields.count == 2 })
        let fields = window.fields
        #expect(await waitUntil { window.fieldWithFocus === fields[0] })
        for _ in 0..<3 {
            window.userGoes(to: next == 3 ? fields[1] : nil)
            #expect(await waitUntil { session.pendingFocusNodeID == next })
            host.emitOps(tabID: session.id, ops: [.setFocus(nodeID: 2)])
            #expect(await waitUntil { window.fieldWithFocus === fields[0] })
        }
        // The page hears what the user does, and nothing of its own.
        session.dispatchCustomEvent(1, name: "last")
        #expect(await waitUntil { host.recordedInputs.last?.event == .customEvent(nodeID: 1, name: "last", detailJSON: nil) })
        let moves = host.recordedInputs.compactMap { if case .focus(let nodeID) = $0.event { .some(nodeID) } else { nil } }
        #expect(moves == [next, next, next])
        await engine.shutdown()
    }

    @Test("The page hears that the user has left a field, however soon after the page has focused it", arguments: next)
    func userIsQuicker(next: FyreNodeID?) async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        func element(_ id: FyreNodeID, _ name: String, _ children: [FyreSubtreeNode] = []) -> FyreSubtreeNode {
            FyreSubtreeNode(id: id, kind: .element, tagName: name, children: children)
        }
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [
                element(10, "VStack", [
                    element(2, "TextField"), element(3, "TextField"),
                    element(4, "Button", [FyreSubtreeNode(id: 5, kind: .text, textValue: "Save")]),
                ]),
            ])),
            .setFocus(nodeID: 2),
        ])
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 600, height: 600))
        defer { window.close() }
        for _ in 0..<3 {
            // SwiftUI tells a view that it has the focus only when it updates the view the next time.
            let hasLeft = await react(
                to: { window.fields.count == 2 && window.fieldWithFocus === window.fields[0] },
                with: { window.userGoes(to: next == 3 ? window.fields[1] : nil) }
            )
            #expect(hasLeft)
            #expect(await waitUntil { session.pendingFocusNodeID == next })
            #expect(window.fieldWithFocus === (next == 3 ? window.fields[1] : nil))
            host.emitOps(tabID: session.id, ops: [.setFocus(nodeID: 2)])
        }
        // The page hears each move of the user once.
        session.dispatchCustomEvent(1, name: "last")
        #expect(await waitUntil { host.recordedInputs.last?.event == .customEvent(nodeID: 1, name: "last", detailJSON: nil) })
        let moves = host.recordedInputs.compactMap { if case .focus(let nodeID) = $0.event { .some(nodeID) } else { nil } }
        #expect(moves == [next, next, next])
        await engine.shutdown()
    }

    #if os(tvOS)
    @Test("A script moves the focus to a control that takes no text, and the page hears where the user goes next", arguments: [
        "<Button id='control'>Save</Button>", "<Link id='control' destination='/next'>Next</Link>", "<Toggle id='control'>News</Toggle>",
        "<Menu id='control' title='More'><Button>Copy</Button></Menu>", "<NavigationLink id='control' destination='/next'>Next</NavigationLink>",
    ])
    func controls(control: String) async throws {
        let page = try await FocusPage("""
        <VStack spacing="40"><Button id="first">First</Button>\(control)<Button id="last">Last</Button></VStack>
        """)
        // The system gives the focus to one of them by itself, mostly to the first one. The page does not hear of that.
        #expect(await waitUntil { page.window.placeOfFocus != nil }, page.places)
        page.focus("first")
        #expect(await waitUntil { page.focused == "first" && page.isRemote(at: "first") }, page.places)
        for _ in 0..<2 {
            page.focus("control")
            #expect(await waitUntil { page.isRemote(at: "control") }, page.places)
            page.userGoes(to: "last")
            #expect(await waitUntil { page.focused == "last" })
        }
        #expect(await page.moves() == ["last", "last"])
        await page.close()
    }

    @Test("The page hears of the focus that the system has given an element right before the user uses it", arguments: [true, false])
    func firstUse(isField: Bool) async throws {
        let first = isField ? "<TextField id='first' />" : "<Button id='first'>First</Button>"
        let page = try await FocusPage("<VStack spacing='40'>\(first)<Button id='last'>Last</Button></VStack>")
        #expect(await waitUntil { page.isRemote(at: "first") }, page.places)
        #expect(await page.moves() == [])
        if isField { page.window.write("Ada", in: 0) } else { page.session.activate(try page.id("first")) }
        page.userGoes(to: "last")
        #expect(await waitUntil { page.focused == "last" })
        #expect(await page.moves() == ["first", "last"])
        let events = page.events
        #expect(events.first == "focus first")
        #expect(events.dropFirst().first == (isField ? "input first" : "click first"))
        await page.close()
    }

    @Test("When the next page comes in place, the same button has the focus, and the page hears of it when the user moves on")
    func nextPage() async throws {
        let buttons = "<VStack spacing='40'><Button id='first'>First</Button><Button id='second'>Second</Button></VStack>"
        let page = try await FocusPage(buttons)
        page.isAt("one", index: 0)
        #expect(await waitUntil { page.isRemote(at: "first") })
        page.userGoes(to: "second")
        #expect(await waitUntil { page.focused == "second" })
        try page.show(buttons)
        page.isAt("two", index: 1)
        #expect(await waitUntil { page.session.navigation.activeCommittedEntryKey == "two" && page.isRemote(at: "second") })
        #expect(page.focused == nil)
        page.userGoes(to: "first")
        #expect(await waitUntil { page.focused == "first" })
        // The first move was on the page before, which has gone.
        #expect(await page.moves() == [nil, "first"])
        await page.close()
    }

    @Test("While a page slides in, its `autofocus` decides where the user is on it")
    func autofocusOfNextPage() async throws {
        let buttons = "<VStack spacing='40'><Button id='first'>First</Button><Button id='second'>Second</Button></VStack>"
        let page = try await FocusPage(buttons)
        page.isAt("one", index: 0)
        #expect(await waitUntil { page.isRemote(at: "first") }, page.places)
        try page.show(buttons)
        page.isAt("two", index: 1, hint: .push)
        #expect(await waitUntil { page.session.navigation.activeCommittedEntryKey == "two" })
        // The engine does that for `autofocus` as soon as the page has heard `load`.
        page.focus("second")
        #expect(await waitUntil { page.focused == "second" && page.isRemote(at: "second") }, page.places)
        #expect(await page.moves() == [])
        #expect(page.isRemote(at: "second"), page.places)
        await page.close()
    }

    @Test("The page removes the button that has the focus. The system chooses another one, and the page hears of it when the user moves on")
    func removedButton() async throws {
        let page = try await FocusPage("""
        <VStack spacing="40"><Button id="first">First</Button><Button id="second">Second</Button><Button id="third">Third</Button></VStack>
        """)
        #expect(await waitUntil { page.isRemote(at: "first") }, page.places)
        page.userGoes(to: "second")
        #expect(await waitUntil { page.focused == "second" && page.isRemote(at: "second") }, page.places)
        page.send([.removeNode(nodeID: try page.id("second"))])
        #expect(await waitUntil { page.focused == nil && (page.isRemote(at: "first") || page.isRemote(at: "third")) }, page.places)
        // The first move was to the element that has gone.
        #expect(await page.moves() == [nil])
        #expect(page.focused == nil)
        let next = page.isRemote(at: "first") ? "third" : "first"
        page.userGoes(to: next)
        #expect(await waitUntil { page.focused == next }, page.places)
        #expect(await page.moves() == [nil, next])
        await page.close()
    }

    @Test("A script adds a button to a page that had none, and moves the focus to it")
    func lateButton() async throws {
        let page = try await FocusPage("<VStack id='stack'><Text id='text'>Loading</Text></VStack>")
        let button = FyreSubtreeNode(id: 100, kind: .element, tagName: "Button", attributes: ["id": "late"], children: [
            FyreSubtreeNode(id: 101, kind: .text, textValue: "Start"),
        ])
        page.send([
            .removeNode(nodeID: try page.id("text")),
            .insertSubtree(parentID: try page.id("stack"), previousSiblingID: nil, node: button), .setFocus(nodeID: button.id),
        ])
        #expect(await waitUntil { page.isRemote(at: "late") }, page.places)
        #expect(await page.moves() == [])
        await page.close()
    }

    @Test("After a question, a script moves the focus on. The page does not hear that the dialog had it")
    func afterQuestion() async throws {
        let page = try await FocusPage("""
        <VStack spacing="40"><Button id="first">First</Button><Button id="second">Second</Button><Button id="third">Third</Button></VStack>
        """)
        #expect(await waitUntil { page.isRemote(at: "first") }, page.places)
        for name in ["second", "first"] {
            page.userGoes(to: name)
            #expect(await waitUntil { page.focused == name && page.isRemote(at: name) }, page.places)
        }
        page.ask("Delete?")
        #expect(await waitUntil { page.window.hosting.presentedViewController != nil && !page.isRemote(at: "first") })
        page.session.respondToDialog(.dismissed)
        // The system gives it back.
        #expect(await waitUntil { page.isRemote(at: "first") }, page.places)
        page.ask("Really?")
        #expect(await waitUntil { page.window.hosting.presentedViewController != nil && !page.isRemote(at: "first") })
        page.session.respondToDialog(.accepted(text: nil))
        page.send([.removeNode(nodeID: try page.id("first")), .setFocus(nodeID: try page.id("third"))])
        #expect(await waitUntil { page.window.hosting.presentedViewController == nil && page.isRemote(at: "third") }, page.places)
        // The second move was to the element that has gone.
        #expect(await page.moves() == ["second", nil])
        #expect(page.isRemote(at: "third"), page.places)
        await page.close()
    }

    @Test("An alert that the page opens takes the focus and gives it back, and the page hears of neither")
    func behindAlert() async throws {
        let page = try await FocusPage("""
        <VStack id="stack" spacing="40" open="false" style="alert('Delete?', isPresented: attr(open), actions: :items)">
            <Button id="first">First</Button><Button id="second">Second</Button><Button template="items">Cancel</Button>
        </VStack>
        """)
        #expect(await waitUntil { page.isRemote(at: "first") }, page.places)
        page.userGoes(to: "second")
        #expect(await waitUntil { page.focused == "second" && page.isRemote(at: "second") }, page.places)
        for isOpen in [true, false] {
            page.send([.setAttribute(nodeID: try page.id("stack"), name: "open", value: "\(isOpen)")])
            #expect(await waitUntil { (page.window.hosting.presentedViewController != nil) == isOpen && page.isRemote(at: "second") != isOpen })
            #expect(page.focused == "second")
            if isOpen {
                let alert = page.window.hosting.presentedViewController as? UIAlertController
                #expect(alert?.actions.map(\.title) == ["Cancel"])
            }
        }
        #expect(await page.moves() == ["second"])
        await page.close()
    }

    @Test("While the menu of a control is open, the page hears nothing. If the control does not get the focus back, the page hears that then", arguments: [
        "<Menu id='control' title='More'><Button>Copy</Button></Menu>",
        "<Picker id='control' selection='a' style='pickerStyle(.menu)'><Text tag='a'>Small</Text><Text tag='b'>Large</Text></Picker>",
    ])
    func openMenu(control: String) async throws {
        let page = try await FocusPage("<VStack>\(control)</VStack>")
        #expect(await waitUntil { page.isRemote(at: "control") }, page.places)
        page.focus("control")
        #expect(await waitUntil { page.focused == "control" })
        let button = try #require(page.window.views(UIControl.self).first { $0.showsMenuAsPrimaryAction })
        for isLast in [false, true] {
            button.performPrimaryAction()
            #expect(await waitUntil { page.window.hosting.presentedViewController != nil && !button.isFocused })
            if isLast { page.send([.setAttribute(nodeID: try page.id("control"), name: "disabled", value: "true")]) }
            button.contextMenuInteraction?.dismissMenu()
            #expect(await waitUntil { isLast ? page.focused == nil : button.isFocused }, page.places)
            #expect(await page.moves() == (isLast ? [nil] : []))
        }
        await page.close()
    }
    #else
    /// Without a keyboard, no other control of an iPhone or an iPad takes the focus.
    @Test("A script moves the focus to a date picker, and the page hears when the user leaves it")
    func datePicker() async throws {
        let page = try await FocusPage("""
        <VStack><TextField id="field" /><DatePicker id="date" value="2026-12-24T18:30">Date</DatePicker></VStack>
        """)
        page.focus("date")
        #expect(await waitUntil { page.window.hasResponder })
        #expect(page.window.fieldWithFocus == nil && page.focused == "date")
        page.window.window.endEditing(true)
        #expect(await waitUntil { page.focused == nil && !page.window.hasResponder })
        #expect(await page.moves() == [nil])
        await page.close()
    }

    @Test("A script gives a toggle the focus while it is still moving, and it goes on")
    func movingToggle() async throws {
        let page = try await FocusPage("<VStack><Toggle id='control'>News</Toggle></VStack>")
        #expect(await waitUntil { !page.window.views(UISwitch.self).isEmpty })
        let toggle = try #require(page.window.views(UISwitch.self).first)
        toggle.setOn(true, animated: true)
        toggle.sendActions(for: .valueChanged)
        page.focus("control")
        #expect(await waitUntil { page.focused == "control" })
        #expect(await page.moves() == [])
        page.window.layout()
        #expect(page.window.views(UISwitch.self).first === toggle && toggle.isOn)
        await page.close()
    }

    @Test("A script gives a menu the focus while it is open, and it stays open")
    func openMenu() async throws {
        let page = try await FocusPage("<VStack><Menu id='control' title='More'><Button>Copy</Button></Menu></VStack>")
        #expect(await waitUntil { page.window.views(UIButton.self).contains { $0.menu != nil } })
        let button = try #require(page.window.views(UIButton.self).first { $0.menu != nil })
        func isOpen() -> Bool {
            var isOpen = false
            button.contextMenuInteraction?.updateVisibleMenu { menu in
                isOpen = true
                return menu
            }
            return isOpen
        }
        button.performPrimaryAction()
        #expect(await waitUntil { isOpen() })
        page.focus("control")
        #expect(await waitUntil { page.focused == "control" })
        #expect(await page.moves() == [])
        page.window.layout()
        #expect(isOpen() && button.window != nil)
        button.contextMenuInteraction?.dismissMenu()
        await page.close()
    }

    @Test("When a script moves the focus from a field to a button, the keyboard goes, and the page hears nothing", arguments: [
        "VStack", "List", "Form",
    ])
    func keyboardGoes(container: String) async throws {
        let page = try await FocusPage("<\(container)><TextField id='field' /><Button id='button'>Send</Button></\(container)>")
        // SwiftUI alone would put the cursor into the first field, because nothing has the focus.
        page.focus("button")
        #expect(await waitUntil { page.focused == "button" })
        #expect(await page.moves() == [])
        #expect(page.window.fieldWithFocus == nil)
        for _ in 0..<2 {
            page.focus("field")
            #expect(await waitUntil { page.window.fieldWithFocus != nil })
            page.focus("button")
            #expect(await waitUntil { page.window.fieldWithFocus == nil })
        }
        #expect(await page.moves() == [])
        #expect(page.focused == "button")
        await page.close()
    }
    #endif
}

/// A page, and what it hears of the focus. The test plays the engine.
@MainActor
private final class FocusPage {
    let session: FyreTabSession
    let window: HostedWindow<FyreView>
    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private var questions = 0
    /// Every page has nodes with other numbers.
    private var nextID: FyreNodeID = 1

    init(_ vml: String, registry: FyreElementRegistry = .standard()) async throws {
        engine = FyreEngine(host: host, registry: registry)
        session = try await engine.openTab()
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: try Self.parse(vml, from: &nextID))])
        window = HostedWindow(FyreView(session: session), size: SimulatorTestSupport.defaultHostSize)
        let session = session, window = window
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    private static func parse(_ vml: String, from nextID: inout FyreNodeID) throws -> FyreSubtreeNode {
        try LocalVMLParser.parse("<vml><body>\(vml)</body></vml>", manifest: .standard, startingNodeID: &nextID)
    }

    /// The engine sends the next page, and then says with ``isAt(_:index:)`` where the user is.
    func show(_ vml: String) throws { send([.resetDocument(root: try Self.parse(vml, from: &nextID))]) }

    func isAt(_ key: String, index: Int, hint: FyrePresentationHint? = nil) {
        host.emitNavigation(FyreNavigationEvent(
            tabID: session.id, kind: .committed, url: URL(string: "https://app.example/\(key)")!, entryIndex: index, entryKey: key,
            presentationHint: hint
        ))
    }

    func id(_ name: String) throws -> FyreNodeID {
        try #require(SimulatorTestSupport.findNode(id: name, in: session.store.root)).id
    }

    func send(_ ops: [RenderOp]) { host.emitOps(tabID: session.id, ops: ops) }

    /// Calls `focus()` as a script does.
    func focus(_ name: String) { (try? id(name)).map { send([.setFocus(nodeID: $0)]) } }

    func ask(_ question: String) {
        host.emitDialog(FyreDialogRequest(id: .random(in: 1...1_000_000), tabID: session.id, kind: .confirm(message: question)))
    }

    private func name(_ id: FyreNodeID?) -> String? { id.flatMap(session.store.node(for:))?.explicitID }

    /// The element that has the focus, as far as the page knows.
    var focused: String? { name(session.pendingFocusNodeID) }

    /// What the page has heard of the user until now.
    var events: [String] {
        host.recordedInputs.compactMap {
            switch $0.event {
            case .focus(let id): "focus \(name(id) ?? "nothing")"
            case .editControl(let id, _, _, _, _): "input \(name(id) ?? "nothing")"
            case .activate(let id): "click \(name(id) ?? "nothing")"
            default: nil
            }
        }
    }

    /// Where the user has gone, as the page has heard it until now.
    func moves() async -> [String?] {
        questions += 1
        let last = FyreInputEvent.customEvent(nodeID: 1, name: "last \(questions)", detailJSON: nil)
        session.dispatchCustomEvent(1, name: "last \(questions)")
        #expect(await waitUntil { self.host.recordedInputs.last?.event == last })
        return host.recordedInputs.compactMap { if case .focus(let id) = $0.event { .some(name(id)) } else { nil } }
    }

    #if os(tvOS)
    private func frame(_ name: String) -> CGRect {
        let node = SimulatorTestSupport.findNode(id: name, in: session.store.root)
        guard let box = node.flatMap({ session.geometry.layoutBox(for: $0.id) }) else { return .null }
        // The place counts from the page, which does not begin at the edge of the screen.
        return CGRect(x: box.x, y: box.y, width: box.width, height: box.height)
            .offsetBy(dx: session.originInWindow.x, dy: session.originInWindow.y)
    }

    /// Where everything is, for when a test fails.
    var places: Comment {
        let names = session.store.root?.nodesOfPage.values.compactMap(\.explicitID).sorted() ?? []
        return """
        The remote is at \(String(describing: window.placeOfFocus)), and can go to \(window.places). The elements are at \
        \(names.map { "\($0) \(frame($0))" })
        """
    }

    /// Whether the element has the focus of the remote.
    func isRemote(at name: String) -> Bool { window.placeOfFocus.map(frame(name).contains) ?? false }

    /// The user moves there with the remote.
    func userGoes(to name: String) { window.userGoes(to: frame(name)) }
    #endif
}

@MainActor
@Suite("Scroll commands", .oneAtATime)
struct ScrollCommandTests {
    /// A bar covers the top of each view.
    @Test("A command scrolls to an element in a row that is not there yet, and as far as it goes", arguments: [
        ("<ScrollView style='safeAreaPadding(.top, 50)'><LazyVStack>", "</LazyVStack></ScrollView>"),
        ("<List style='safeAreaPadding(.top, 50)'>", "</List>"), ("<Form style='safeAreaPadding(.top, 50)'>", "</Form>"),
    ])
    func newRow(start: String, end: String) async throws {
        // They have different heights, so nobody knows beforehand where a row is.
        let rows = (0..<200).map { row in
            """
            <VStack>
                <Text style="frame(height: \([40, 90, 200][row % 3]))">Row \(row)</Text><Text id="end-\(row)">End of row \(row)</Text>
            </VStack>
            """
        }
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        var nextID: FyreNodeID = 1
        let page = "<vml><body>\(start)\(rows.joined())\(end)</body></vml>"
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: try LocalVMLParser.parse(page, manifest: .standard, startingNodeID: &nextID)),
        ])
        let size = SimulatorTestSupport.defaultHostSize
        let window = HostedWindow(FyreView(session: session), size: size)
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        for row in [150, 20, 199, 0] {
            let node = try #require(session.store.root?.descendant(withID: "end-\(row)"))
            func isOnScreen() -> Bool {
                guard session.geometry.isRendered(node.id), let box = session.geometry.layoutBox(for: node.id) else { return false }
                return box.height > 0 && box.y >= 0 && box.y + box.height <= size.height
            }
            host.emitOps(tabID: session.id, ops: [.scrollIntoView(nodeID: node.id, anchor: .center)])
            #expect(await waitUntil(condition: isOnScreen), "Row \(row)")
            _ = await waitUntilStill { session.geometry.layoutBox(for: node.id) }
            #expect(isOnScreen(), "Row \(row)")
        }

        // The last row cannot go to the top.
        let last = try #require(session.store.root?.descendant(withID: "end-199"))
        let scrollView = try #require(window.views(UIScrollView.self).first { $0.contentSize.height > $0.bounds.height })
        func distanceToEnd() -> CGFloat {
            scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.maxY
        }
        host.emitOps(tabID: session.id, ops: [.scrollIntoView(nodeID: last.id, anchor: .top)])
        #expect(await waitUntil { distanceToEnd() < 1 }, "\(distanceToEnd())")
        _ = await waitUntilStill(distanceToEnd)
        #expect(distanceToEnd() < 1)
        await engine.shutdown()
    }

    /// On a busy iPhone, a page can get its command and do all of it before its first layout. This window has no size until then.
    @Test("A command that comes before the page has a size gets to its row")
    func withoutSize() async throws {
        let rows = (0..<200).map { "<Text id='row-\($0)' style='frame(height: \([40, 90, 200][$0 % 3]))'>Row \($0)</Text>" }
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        var nextID: FyreNodeID = 1
        let root = try LocalVMLParser.parse("<ScrollView><LazyVStack>\(rows.joined())</LazyVStack></ScrollView>", manifest: .standard, startingNodeID: &nextID)
        let window = HostedWindow(FyreView(session: session), size: .zero)
        defer { window.close() }
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
        #expect(await waitUntil { session.store.root?.descendant(withID: "row-150") != nil })
        let row = try #require(session.store.root?.descendant(withID: "row-150"))
        host.emitOps(tabID: session.id, ops: [.scrollIntoView(nodeID: row.id, anchor: .center)])
        #expect(await waitUntil { session.lastScrollCommandID > 0 && session.scrollCommands.isEmpty })
        _ = await waitUntilStill { window.views(UIScrollView.self).first?.contentOffset }

        window.window.frame.size = SimulatorTestSupport.defaultHostSize
        window.layout()
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        func isOnScreen() -> Bool {
            guard session.geometry.isRendered(row.id), let box = session.geometry.layoutBox(for: row.id) else { return false }
            return box.height > 0 && box.y >= 0 && box.y + box.height <= window.window.bounds.height
        }
        #expect(await waitUntil(condition: isOnScreen))
        _ = await waitUntilStill { session.geometry.layoutBox(for: row.id) }
        #expect(isOnScreen())
        await engine.shutdown()
    }

    /// For some heights of the rows, SwiftUI stops before the last ones and never builds them. The numbers are formulas for which this happened on
    /// an iPhone. The view has a size of its own, because the size counts, too.
    @Test("A command gets to the last row, also with heights for which SwiftUI stops before it", arguments: [
        (8, [199]), (9, [199]), (110, [199]), (117, [199]), (44, [150, 20, 199]), (47, [150, 20, 199]), (95, [150, 20, 199]),
    ])
    func lastRow(factor: Int, targets: [Int]) async throws {
        let rows = (0..<200).map { "<Text id='row-\($0)' style='frame(height: \(30 + $0 * factor % 190))'>Row \($0)</Text>" }
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        var nextID: FyreNodeID = 1
        let page = "<ScrollView style='frame(width: 300, height: 600)'><LazyVStack>\(rows.joined())</LazyVStack></ScrollView>"
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: try LocalVMLParser.parse(page, manifest: .standard, startingNodeID: &nextID)),
        ])
        let window = HostedWindow(FyreView(session: session), size: SimulatorTestSupport.defaultHostSize)
        defer { window.close() }
        #expect(await waitUntil { session.store.root?.descendant(withID: "row-0")?.lastReportedIsRendered == true })
        var scrollView: UIScrollView? { window.views(UIScrollView.self).first }
        for target in targets {
            let row = try #require(session.store.root?.descendant(withID: "row-\(target)"))
            host.emitOps(tabID: session.id, ops: [.scrollIntoView(nodeID: row.id, anchor: .center)])
            #expect(await waitUntil { row.lastReportedIsRendered }, "Row \(target)")
            _ = await waitUntilStill { scrollView?.contentOffset }
            #expect(row.lastReportedIsRendered, "Row \(target)")
        }
        let view = try #require(scrollView)
        #expect(view.contentSize.height - view.bounds.maxY < 1)
        await engine.shutdown()
    }
}

private extension HostedWindow {
    /// The text fields from top to bottom.
    var fields: [UITextField] {
        views(UITextField.self).sorted { $0.convert($0.bounds, to: nil).midY < $1.convert($1.bounds, to: nil).midY }
    }

    func views<V: UIView>(_ type: V.Type) -> [V] {
        var found: [V] = []
        var views: [UIView] = [window]
        while let view = views.popLast() {
            if let match = view as? V { found.append(match) }
            views += view.subviews
        }
        return found
    }

    var fieldWithFocus: UITextField? {
        #if os(tvOS)
        UIFocusSystem.focusSystem(for: window)?.focusedItem as? UITextField
        #else
        fields.first(where: \.isFirstResponder)
        #endif
    }

    #if os(tvOS)
    /// The user goes to a field with the remote, or to the button.
    func userGoes(to field: UITextField?) {
        (field ?? focusItems.lazy.map(\.item).first { !($0 is UITextField) }).map(moveFocus)
    }

    /// The middle of what has the focus.
    var placeOfFocus: CGPoint? {
        guard let focused = UIFocusSystem.focusSystem(for: window)?.focusedItem else { return nil }
        let items = focusItems
        // SwiftUI can make a new item for the same button each time.
        return (items.first { $0.item === focused } ?? items.first { $0.item.frame == focused.frame })?.place
    }

    var places: [CGPoint] { focusItems.map(\.place) }

    /// The user goes to the first thing whose middle is in `frame`.
    func userGoes(to frame: CGRect) { focusItems.first { frame.contains($0.place) }.map { moveFocus(to: $0.item) } }

    /// Everything that the remote can go to, and its middle in the window. The container in which UIKit finds an item says where that is.
    private var focusItems: [(item: any UIFocusItem, place: CGPoint)] {
        var found: [(item: any UIFocusItem, place: CGPoint)] = []
        var containers = [window.focusItemContainer].compactMap(\.self)
        while let container = containers.popLast() {
            for item in container.focusItems(in: container.coordinateSpace.bounds) {
                let frame = container.coordinateSpace.convert(item.frame, to: window)
                if item.canBecomeFocused { found.append((item, CGPoint(x: frame.midX, y: frame.midY))) }
                if let inner = item.focusItemContainer, inner !== container { containers.append(inner) }
            }
        }
        return found
    }
    #else
    /// Whether something in it has the focus, also if it takes no text.
    var hasResponder: Bool { views(UIView.self).contains(where: \.isFirstResponder) }

    /// The user taps on a field, or only closes the keyboard.
    func userGoes(to field: UITextField?) {
        if let field { field.becomeFirstResponder() } else { fieldWithFocus?.resignFirstResponder() }
    }
    #endif
}
#endif

#if os(iOS)
@MainActor
@Suite("Composed words", .oneAtATime)
struct ComposedWordTests {
    // The words that an input method composes, without an input method. SwiftUI on iOS sends them before they are finished.
    @Test("The page hears which word the user composes, and when", arguments: [
        ("TextField", [:]), ("TextEditor", [:]), ("TextEditor", ["rich": "true"]),
    ] as [(String, [String: String])])
    func reportsWords(control: String, attributes: [String: String]) async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [
                FyreSubtreeNode(id: 3, kind: .element, tagName: "Form", children: [
                    FyreSubtreeNode(
                        id: 2, kind: .element, tagName: control, attributes: attributes, controlState: .text(value: "ab")
                    ),
                ]),
            ])),
            .setFocus(nodeID: 2),
        ])
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 300))
        defer { window.close() }
        #expect(await waitUntil { window.focusedInput != nil && session.pendingFocusNodeID == 2 })
        // The user begins at once, while SwiftUI still updates the row of the form.
        let input = try #require(window.focusedInput)
        input.moveCursor(to: 1)

        /// Waits until everything that has happened so far has reached the engine.
        func settle() async {
            let count = host.recordedInputs.count { $0.event == .customEvent(nodeID: 1, name: "settled", detailJSON: nil) }
            session.dispatchCustomEvent(1, name: "settled")
            #expect(await waitUntil {
                host.recordedInputs.count { $0.event == .customEvent(nodeID: 1, name: "settled", detailJSON: nil) } > count
            })
        }
        func compose(_ text: String) async {
            input.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0))
            await settle()
        }
        await compose("か")
        await compose("かな")
        input.insertText("仮名")
        await settle()
        await compose("に")
        input.unmarkText()
        await settle()
        await compose("ね")
        await compose("")
        await compose("の")
        (input as? UIResponder)?.resignFirstResponder()
        #expect(await waitUntil { host.recordedInputs.contains { $0.event == .focus(nodeID: nil) } })

        let inputs = host.recordedInputs.compactMap { input -> String? in
            switch input.event {
            case .ime(2, let phase, let text): "\(phase) \(text)"
            case .editControl(2, .text(let text, _, _), _, let isFinal, _): isFinal ? "final \(text)" : text
            default: nil
            }
        }
        #expect(inputs == [
            "start ", "update か", "aかb", "update かな", "aかなb", "end 仮名", "a仮名b",
            "start ", "update に", "a仮名にb", "end に",
            "start ", "update ね", "a仮名にねb", "cancel ", "a仮名にb",
            "start ", "update の", "a仮名にのb", "end の", "final a仮名にのb",
        ])
        await engine.shutdown()
    }

    @Test("A page that another one covers has the word, and hears nothing more of it", arguments: [
        ("TextField", [:]), ("TextEditor", [:]), ("TextEditor", ["rich": "true"]),
    ] as [(String, [String: String])])
    func coveredPage(control: String, attributes: [String: String]) async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        engine.additionalSites = ["https://app.example"]
        let session = try await engine.openTab()
        func show(_ page: FyreSubtreeNode, withID id: FyreNodeID, at index: Int) {
            let stack = FyreSubtreeNode(id: id + 1, kind: .element, tagName: "NavigationStack", children: [page])
            host.emitOps(tabID: session.id, ops: [
                .resetDocument(root: FyreSubtreeNode(id: id, kind: .element, tagName: "body", children: [stack])),
            ])
            host.emitNavigation(FyreNavigationEvent(
                tabID: session.id, kind: .committed, url: URL(string: "https://app.example/\(index)")!,
                entryIndex: index, entryKey: "\(index)", presentationHint: .push
            ))
        }
        show(FyreSubtreeNode(
            id: 3, kind: .element, tagName: control, attributes: attributes, controlState: .text(value: "ab")
        ), withID: 1, at: 0)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 300))
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared && window.textInput != nil })
        let input = try #require(window.textInput)
        (input as? UIView)?.becomeFirstResponder()
        #expect(await waitUntil { session.pendingFocusNodeID == 3 })
        input.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))

        show(FyreSubtreeNode(id: 13, kind: .element, tagName: "Text", attributes: ["verbatim": "Next"]), withID: 11, at: 1)
        #expect(await waitUntil { session.navigation.path.count == 1 && (input as? UIView)?.window == nil })
        session.dispatchCustomEvent(11, name: "last")
        #expect(await waitUntil { host.recordedInputs.last?.event == .customEvent(nodeID: 11, name: "last", detailJSON: nil) })
        let heard = host.recordedInputs.compactMap { input -> String? in
            switch input.event {
            case .ime(3, let phase, let text): "\(phase) \(text)"
            case .editControl(3, .text(let text, _, _), _, _, _): text
            default: nil
            }
        }
        #expect(heard == ["start ", "update か", "abか"])
        await engine.shutdown()
    }
}

@MainActor
@Suite("Tapping into a text", .oneAtATime)
struct TapIntoTextTests {
    /// UIKit does both in the same moment, but SwiftUI hears of the focus later than of the cursor.
    @Test("The page hears where the user has put the cursor together with the focus", arguments: [
        "<TextField id='text' value='Ada' />", "<TextField id='text' value='Ada' axis='vertical' />",
        "<TextEditor id='text' value='Ada' />", "<TextEditor id='text' value='Ada' format='markdown' />",
    ])
    func cursor(control: String) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<VStack>\(control)</VStack>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 390, height: 600))
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared && window.textInput != nil })
        let node = try #require(session.store.root?.descendant(withID: "text"))
        let input = try #require(window.textInput)
        (input as? UIView)?.becomeFirstResponder()
        input.moveCursor(to: 1)
        #expect(await waitUntil { node.selectedPositions == 1..<1 })
        #expect(window.focusedInput?.cursor == 1)
        await engine.shutdown()
    }
}

@MainActor
@Suite("Coming back to a text", .oneAtATime)
struct ReturnToTextTests {
    @Test("The keyboard comes back, and the cursor is where it was", arguments: [
        "<TextField id='text' />", "<TextField id='text' axis='vertical' />",
        "<TextEditor id='text' />", "<TextEditor id='text' format='markdown' />",
    ], [false, true])
    func cursor(control: String, isBuiltAnew: Bool) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/home", vml: "<NavigationStack>\(control)</NavigationStack>")
        host.registerRoute("/help", vml: "<NavigationStack><Text>Help</Text></NavigationStack>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/home"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 390, height: 600))
        defer { window.close() }
        func textOfEngine() -> String? {
            var nodes = [host.currentRoot(for: session.id)].compactMap(\.self)
            while let node = nodes.popLast() {
                if case .text(let text, _, _) = node.controlState { return text }
                nodes += node.children
            }
            return nil
        }
        #expect(await waitUntil { window.hasAppeared && window.textInput != nil })
        let input = try #require(window.textInput)
        (input as? UIView)?.becomeFirstResponder()
        let node = try #require(session.store.root?.descendant(withID: "text"))
        #expect(await waitUntil { window.focusedInput === input && session.pendingFocusNodeID == node.id })
        input.insertText("tea")
        input.moveCursor(to: 1)
        input.insertText("r")
        #expect(await waitUntil { textOfEngine() == "trea" })

        session.navigate(to: URL(string: "https://app.example/help")!, presentationHint: .push)
        #expect(await waitUntil { session.navigation.path.count == 1 && (input as? UIView)?.window == nil })
        if isBuiltAnew { session.navigation.dropCoveredPages() }
        session.goBack()
        // By itself, an iPhone puts the cursor behind the text.
        #expect(await waitUntil { window.focusedInput?.cursor == 2 })
        #expect((window.focusedInput === input) != isBuiltAnew)
        window.focusedInput?.insertText("s")
        #expect(await waitUntil { textOfEngine() == "trsea" })
        await engine.shutdown()
    }

    /// If UIKit still had an edit of the old text, "undo" would end the app.
    @Test("A page that comes in place has its own text in the field with the keyboard, and undo brings nothing back", arguments: [
        #"<TextField name="text" value="§" />"#, #"<TextField name="text" axis="vertical" value="§" />"#,
        #"<SecureField name="text" value="§" />"#, #"<TextEditor name="text" value="§" />"#,
    ], [false, true])
    func pageInPlace(control: String, isComposing: Bool) async throws {
        let host = LocalVMLMockHost()
        for (path, text) in [("/home", ""), ("/next", "new")] {
            host.registerRoute(path, vml: "<VStack>\(control.replacing("§", with: text))</VStack>")
        }
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/home"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 390, height: 600))
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared && window.textInput != nil })
        (window.textInput as? UIView)?.becomeFirstResponder()
        #expect(await waitUntil { window.focusedInput != nil && session.pendingFocusNodeID != nil })
        let input = try #require(window.focusedInput)
        for part in ["sword", "fish"] { input.insertText(part) }
        if isComposing { input.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0)) }

        session.navigate(to: URL(string: "https://app.example/next")!)
        if control.hasPrefix("<SecureField") {
            // It gets a new view, and the user has to go there again.
            #expect(await waitUntil { session.url?.path() == "/next" && (window.textInput as? UITextField)?.text == "new" })
            #expect(window.focusedInput == nil && (window.textInput as? UIResponder)?.undoManager?.canUndo != true)
            return await engine.shutdown()
        }
        #expect(await waitUntil { session.url?.path() == "/next" && window.focusedInput?.content == "new" })
        _ = await waitUntilStill { window.focusedInput?.content }
        let manager = (window.focusedInput as? UIResponder)?.undoManager
        for _ in 0..<3 where manager?.canUndo == true { manager?.undo() }
        window.focusedInput?.insertText("x")
        #expect(await waitUntil { window.focusedInput?.content.contains("x") == true })
        #expect(window.focusedInput?.content.replacing("x", with: "") == "new")
        await engine.shutdown()
    }

    @Test("When an alert or a sheet has gone, the cursor is where it was, and the page has heard of no other place", arguments: [
        "<TextField id='text' />", "<TextField id='text' axis='vertical' />",
        "<TextEditor id='text' />", "<TextEditor id='text' format='markdown' />",
    ], ["alert('Sure?', isPresented: attr(open), actions: :answers)", "sheet(isPresented: attr(open), content: :content)"])
    func behindAnother(control: String, front: String) async throws {
        let host = LocalVMLMockHost()
        let templates = #"<Button template="answers">Yes</Button><Text template="content">Sheet</Text>"#
        host.registerRoute("/", vml: #"<VStack id="page" style="\#(front)">\#(control)\#(templates)</VStack>"#)
        let places = Mutex<[String]>([])
        host.onInput { _, _, event in
            if case .customEvent(_, "selectionchange", let detail?, _) = event { places.withLock { $0.append(detail) } }
        }
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 390, height: 600))
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared && window.textInput != nil })
        let page = try #require(session.store.root?.descendant(withID: "page"))
        let text = try #require(session.store.root?.descendant(withID: "text"))
        let input = try #require(window.textInput)
        (input as? UIView)?.becomeFirstResponder()
        #expect(await waitUntil { window.focusedInput === input && session.pendingFocusNodeID == text.id })
        input.insertText("tea")
        input.moveCursor(to: 1)
        #expect(await waitUntil { text.selectedPositions == 1..<1 })

        for isOpen in [true, false] {
            host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: page.id, name: "open", value: "\(isOpen)")])
            #expect(await waitUntil { (window.hosting.presentedViewController?.isBeingPresented == false) == isOpen })
        }
        // By itself, iPadOS 26 puts the cursor behind the text of a field when an alert has gone.
        #expect(await waitUntil { window.focusedInput === input && session.pendingFocusNodeID == text.id })
        #expect(await waitUntil { input.cursor == 1 }, "\(String(describing: input.cursor))")
        input.insertText("r")
        #expect(await waitUntil { text.typedText == "trea" })
        #expect(Set(places.withLock { $0 }) == [#"{"selectionStart":1,"selectionEnd":1}"#])
        await engine.shutdown()
    }
}

private extension HostedWindow {
    /// The first control that takes text.
    var textInput: (any UITextInput)? { firstInput { _ in true } }
    /// The control that has the keyboard.
    var focusedInput: (any UITextInput)? { firstInput(where: \.isFirstResponder) }

    private func firstInput(where isRight: (UIView) -> Bool) -> (any UITextInput)? {
        var views: [UIView] = [window]
        while let view = views.popLast() {
            if let input = view as? any UITextInput, isRight(view) { return input }
            views += view.subviews.reversed()
        }
        return nil
    }
}

private extension UITextInput {
    var content: String { textRange(from: beginningOfDocument, to: endOfDocument).flatMap(text(in:)) ?? "" }

    /// Where the cursor is, or `nil` if something is selected.
    var cursor: Int? {
        guard let range = selectedTextRange, range.isEmpty else { return nil }
        return offset(from: beginningOfDocument, to: range.start)
    }

    func moveCursor(to offset: Int) {
        selectedTextRange = position(from: beginningOfDocument, offset: offset).flatMap { textRange(from: $0, to: $0) }
    }
}
#endif

#if os(visionOS)
@MainActor
@Suite("Geometry in space", .oneAtATime)
struct GeometryChange3DTests {
    @Test("onGeometryChange3D sends at most one event in 33 ms, and the last value always")
    func limit() async throws {
        func style(_ width: Int) -> String {
            "frame(width: \(width), height: 40).onGeometryChange3D(action: moved)"
        }
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [
                FyreSubtreeNode(id: 2, kind: .element, tagName: "Color", attributes: ["style": style(20)]),
            ])),
        ])
        var widths: [Double] {
            host.recordedInputs.compactMap { input in
                guard case let .customEvent(2, "moved", detail?, _) = input.event,
                      let object = try? JSONSerialization.jsonObject(with: Data(detail.utf8)) as? [String: Double]
                else { return nil }
                return object["width"]
            }
        }

        let start = ContinuousClock.now
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 300))
        defer { window.close() }
        #expect(await waitUntil { widths.last == 20 })
        for width in 21...80 {
            host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: 2, name: "style", value: style(width))])
            // Not a wait: it spaces out the changes, so that several come within 33 ms.
            // swiftlint:disable:next fixed_wait
            try await Task.sleep(for: .milliseconds(5))
        }
        let isLastSent = await waitUntil { widths.last == 80 }
        #expect(isLastSent, "\(widths)")
        #expect(widths.count <= Int(start.duration(to: .now) / .milliseconds(33)) + 2, "\(widths)")
        await engine.shutdown()
    }
}

/// Boxes in the USDZ format.
private enum Box {
    static let cube = data("""
    UEsDBBQAAAAAAAAAIQDldAFcdgAAAHYAAAAIABoAYm94LnVzZGGGGRYAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACN1c2RhIDEuMAooCiAgICBkZWZh
    dWx0UHJpbSA9ICJCb3giCiAgICBtZXRlcnNQZXJVbml0ID0gMQogICAgdXBBeGlzID0gIlkiCikKZGVmIEN1YmUgIkJveCIKewogICAgZG91Ymxl
    IHNpemUgPSAwLjEKfQpQSwECFAAUAAAAAAAAACEA5XQBXHYAAAB2AAAACAAAAAAAAAAAAAAAAAAAAAAAYm94LnVzZGFQSwUGAAAAAAEAAQA2AAAA
    tgAAAAAA
    """)

    /// Twice as wide as it is high.
    static let wide = data("""
    UEsDBBQAAAAAAAAAIQBBdkHh0QAAANEAAAAIABoAYm94LnVzZGGGGRYAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACN1c2RhIDEuMAooCiAgICBkZWZh
    dWx0UHJpbSA9ICJCb3giCiAgICBtZXRlcnNQZXJVbml0ID0gMQogICAgdXBBeGlzID0gIlkiCikKZGVmIEN1YmUgIkJveCIKewogICAgZG91Ymxl
    IHNpemUgPSAwLjEKICAgIGRvdWJsZTMgeGZvcm1PcDpzY2FsZSA9ICgyLCAxLCAxKQogICAgdW5pZm9ybSB0b2tlbltdIHhmb3JtT3BPcmRlciA9
    IFsieGZvcm1PcDpzY2FsZSJdCn0KUEsBAhQAFAAAAAAAAAAhAEF2QeHRAAAA0QAAAAgAAAAAAAAAAAAAAAAAAAAAAGJveC51c2RhUEsFBgAAAAAB
    AAEANgAAABEBAAAAAA==
    """)

    private static func data(_ text: String) -> Data { Data(base64Encoded: text, options: .ignoreUnknownCharacters) ?? Data() }
}

@MainActor
@Suite("Models", .oneAtATime)
struct Model3DTests {
    @Test("<Model3D> loads through the engine, and shows each phase", arguments: ["box.usdz", "missing.usdz"])
    func phases(name: String) async throws {
        var phases: [String] = []
        let registry = FyreElementRegistry.standard()
        for phase in ["Loading", "Failed"] {
            registry.registerView(phase) { _ in
                SwiftUI.Text(phase).onAppear { phases.append(phase) }.onDisappear { phases.append("No longer \(phase)") }
            }
        }
        let server = FileServer(files: ["https://app.example/box.usdz": Box.cube])
        server.answer(.file(Data(), status: 404), at: "https://app.example/missing.usdz")
        let host = ProgrammaticMockHost()
        server.serve(host)
        let engine = FyreEngine(host: host, registry: registry)
        let page = try #require(URL(string: "https://app.example/shop"))
        let session = try await engine.openTab(url: page)
        func element(_ id: FyreNodeID, _ name: String, _ attributes: [String: String]) -> FyreSubtreeNode {
            FyreSubtreeNode(id: id, kind: .element, tagName: name, attributes: attributes, children: id > 2 ? [] : [
                element(3, "Loading", ["template": "phase.empty"]), element(4, "Failed", ["template": "phase.failure"]),
            ])
        }
        let root = FyreSubtreeNode(id: 1, kind: .document, children: [element(2, "Model3D", ["url": name])])
        host.emitOps(tabID: session.id, ops: [.resetDocument(FyreDocument(url: page, root: root))])

        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 300))
        defer { window.close() }
        let isDone = await waitUntil { phases.contains(name == "box.usdz" ? "No longer Loading" : "Failed") }
        #expect(isDone, "\(phases)")
        #expect(phases.contains("Failed") == (name != "box.usdz"))
        #expect(server.requests == ["https://app.example/\(name)"])
        await engine.shutdown()
    }

    @Test("Each page asks for its model once, shows the old one until then, and a new one everywhere", arguments: [false, true])
    func changedModel(isNextPage: Bool) async throws {
        let app = try await ModelApp()
        #expect(await waitUntil { app.shown == ["a": "cube", "b": "cube"] })

        app.server.hold(ModelApp.address)
        let names = isNextPage ? ["c", "d"] : ["a", "b"]
        try app.open(isNextPage ? "second" : "first", with: names)
        #expect(await waitUntil { app.server.requests.count == 2 })
        #expect(await waitUntil { names.allSatisfy { app.shown[$0] == "cube" } })
        app.server.deliver(Box.wide, at: ModelApp.address)
        #expect(await waitUntil { names.allSatisfy { app.shown[$0] == "wide" } })
        #expect(app.server.requests.count == 2)
        // The page before keeps its own.
        #expect(app.shown["a"] == (isNextPage ? "cube" : "wide"))
        await app.close()
    }

    /// After a reload, the model is still in the same view.
    @Test("After `no-store`, a new page shows no model before its own answer", arguments: [false, true])
    func modelThatNobodyMayKeep(isNextPage: Bool) async throws {
        let headers = ["Cache-Control": "no-store"]
        let app = try await ModelApp(headers: headers)
        #expect(await waitUntil { app.shown == ["a": "cube", "b": "cube"] })

        let names = isNextPage ? ["c", "d"] : ["a", "b"]
        for answer in ["wide", "failed"] {
            app.server.hold(ModelApp.address)
            try app.open(isNextPage ? "second" : "first", with: names)
            #expect(await waitUntil { names.allSatisfy { app.shown[$0] == "loading" } })
            app.server.answer(answer == "wide" ? .file(Box.wide, headers: headers) : nil, at: ModelApp.address)
            #expect(await waitUntil { names.allSatisfy { app.shown[$0] == answer } })
        }
        let history = (isNextPage ? [] : ["loading", "cube"]) + ["loading", "wide", "loading", "failed"]
        #expect(names.map { app.history[$0] } == [history, history])
        #expect(app.server.requests.count == 3)
        await app.close()
    }

    @Test("A model stays while its file is the same or the server does not answer, and goes when the file is gone")
    func sameModel() async throws {
        let app = try await ModelApp()
        #expect(await waitUntil { app.shown == ["a": "cube", "b": "cube"] })
        try app.open("first", with: ["a", "b"])
        #expect(await waitUntil { app.server.requests.count == 2 && !app.isLoading })
        app.server.answer(nil, at: ModelApp.address)
        try app.open("first", with: ["a", "b"])
        #expect(await waitUntil { app.server.requests.count == 3 && !app.isLoading })
        app.server.answer(.file(Data(), status: 404), at: ModelApp.address)
        try app.open("first", with: ["a", "b"])
        #expect(await waitUntil { app.shown == ["a": "failed", "b": "failed"] })
        #expect(app.server.requests.count == 4)
        #expect(app.history == ["a": ["loading", "cube", "failed"], "b": ["loading", "cube", "failed"]])
        await app.close()
    }
}

/// An app whose pages all show the same model. The test is the server.
@MainActor
private final class ModelApp {
    static let address = "https://app.example/box.usdz"

    @MainActor
    private final class Record {
        var history: [String: [String]] = [:]
    }

    let server = FileServer()
    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let window: HostedWindow<FyreView>
    private let record = Record()
    private var nextID: FyreNodeID = 1

    /// What each element has shown, by its name.
    var history: [String: [String]] { record.history }
    var shown: [String: String] { history.compactMapValues(\.last) }
    var isLoading: Bool { engine.modelLoader.downloadCount > 0 }

    /// Opens the page "first" with the elements "a" and "b". The server sends these `headers` with the model.
    init(headers: [String: String] = [:]) async throws {
        let standard = FyreElementRegistry.standard()
        let registry = FyreElementRegistry.standard()
        registry.registerView("Model3D", descriptor: standard.elementDescriptor(for: "Model3D")) { [record] node in
            standard.renderView(for: node).onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                guard let name = node.attributeValue(for: "name"), size.height > 0 else { return }
                let shown = switch (size.width / size.height * 2).rounded() {
                case 1: "loading"
                case 2: "cube"
                case 4: "wide"
                case 6: "failed"
                default: "\(size)"
                }
                if record.history[name]?.last != shown { record.history[name, default: []].append(shown) }
            }
        }
        server.answer(.file(Box.cube, headers: headers), at: ModelApp.address)
        server.serve(host)
        engine = FyreEngine(host: host, registry: registry)
        session = try await engine.openTab(url: URL(string: "https://app.example/first")!)
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 300))
        try open("first", with: ["a", "b"])
    }

    /// Opens a page, or loads it again. Its elements have these names.
    func open(_ page: String, with names: [String]) throws {
        let models = names.map { name in
            """
            <Model3D name="\(name)" url="box.usdz">
                <Color template="phase.empty" style="frame(width: 10, height: 20)" />
                <Color template="phase.failure" style="frame(width: 30, height: 10)" />
            </Model3D>
            """
        }
        let vml = "<vml><body><NavigationStack><VStack>\(models.joined())</VStack></NavigationStack></body></vml>"
        let root = try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID)
        let url = URL(string: "https://app.example/\(page)")!
        host.emitOps(tabID: session.id, ops: [.resetDocument(FyreDocument(url: url, root: root))])
        host.emitNavigation(FyreNavigationEvent(
            tabID: session.id, kind: .committed, url: url, entryIndex: page == "first" ? 0 : 1, entryKey: page, presentationHint: .push
        ))
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}
#endif

#if !os(macOS)
/// On a Mac, `VideoPlayerTests` check this.
@MainActor
@Suite("Videos", .oneAtATime)
struct VideoLoadingTests {
    @Test("<VideoPlayer> loads its video through the engine")
    func loads() async throws {
        let server = try await LocalServer(headers: ["Content-Type: video/mp4"], body: Data("not a video".utf8), ranges: true)
        defer { server.stop() }
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: #"<VStack><VideoPlayer id="video" url="film.mp4" /></VStack>"#)
        host.registerNetwork()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: server.url.appending(path: "page"))
        try await SimulatorTestSupport.withMountedView(
            FyreView(session: session), size: SimulatorTestSupport.defaultHostSize
        ) {
            #if os(watchOS)
            // The whole video comes into a file, which goes with its element.
            #expect(await waitUntil { Self.videos().count == 1 })
            #expect(server.requests.count == 1 && !server.requests[0].contains("Range:"))
            let video = try #require(session.store.root?.descendant(withID: "video"))
            session.store.apply(RenderCommit(
                tabID: session.id, sequence: session.store.lastSequence + 1, ops: [.removeNode(nodeID: video.id)]
            ))
            #expect(await waitUntil { Self.videos().isEmpty })
            #else
            #expect(await waitUntil { !server.requests.isEmpty })
            #expect(server.requests.allSatisfy { $0.contains("Range: bytes=") })
            #endif
        }
        await engine.shutdown()
    }

    #if os(watchOS)
    @Test("<VideoPlayer> loads its video only once it is on the screen")
    func loadsOnScreen() async throws {
        let server = try await LocalServer(headers: ["Content-Type: video/mp4"], body: Data("not a video".utf8), ranges: true)
        defer { server.stop() }
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <ScrollView id="scroll"><VStack>
            <Color style="frame(height: 900)"/>
            <VideoPlayer id="video" url="film.mp4" style="frame(height: 100)"/>
        </VStack></ScrollView>
        """)
        host.registerNetwork()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: server.url.appending(path: "page"))
        try await SimulatorTestSupport.withMountedView(
            FyreView(session: session), size: SimulatorTestSupport.defaultHostSize
        ) {
            #expect(await waitUntilStill { server.requests.count } == 0)
            let scroll = try #require(session.store.root?.descendant(withID: "scroll"))
            session.store.apply(RenderCommit(
                tabID: session.id, sequence: session.store.lastSequence + 1,
                ops: [.setAttribute(nodeID: scroll.id, name: "scrollPosition", value: "video")]
            ))
            #expect(await waitUntil { server.requests.count == 1 })
            // Its file goes with it, so that the other test finds none.
            let video = try #require(session.store.root?.descendant(withID: "video"))
            session.store.apply(RenderCommit(
                tabID: session.id, sequence: session.store.lastSequence + 1, ops: [.removeNode(nodeID: video.id)]
            ))
            #expect(await waitUntil { Self.videos().isEmpty })
        }
        await engine.shutdown()
    }

    /// The videos that the app keeps for a page.
    private static func videos() -> [URL] {
        let files = FileManager.default.enumerator(at: .cachesDirectory, includingPropertiesForKeys: nil)?.allObjects
        return (files as? [URL] ?? []).filter { $0.pathExtension == "mp4" && $0.pathComponents.contains("dev.fyre.crane.files") }
    }
    #endif
}
#endif
