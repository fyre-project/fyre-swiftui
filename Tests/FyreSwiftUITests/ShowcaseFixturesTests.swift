#if os(macOS)
import AppKit
#endif
import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreShowcaseKit
@testable import FyreSwiftUI
import FyreTestSupport

@Suite("Fyre Showcase Fixtures & Controller", .oneAtATime)
@MainActor
struct ShowcaseFixturesTests {

    /// Declarative child directives and document-envelope tags consumed directly by parent
    /// container views or `NodeView` rather than rendered standalone through `FyreElementRegistry`.
    private static let containerChildTags: Set<String> = [
        "Tab",
        "TableColumn",
        "TableRow",
        "template",
        "vml",
        "head",
        "body",
        "link",
        "meta",
        "title",
        "style",
        "script",
    ]

    /// Shape tags that apply context-specific `RuntimeShapeModifier`s via `applyToShape`.
    private static let shapeTags: Set<String> = [
        "Rectangle",
        "RoundedRectangle",
        "Circle",
        "Capsule",
        "Ellipse",
        "UnevenRoundedRectangle",
        "ContainerRelativeShape",
        "Path",
        "ButtonBorderShape",
        "TextInputBorderShape",
        "ConcentricRectangle",
    ]

    /// Complete set of navigable Slate routes exercised across targets and live hosting.
    private static let allSlateRoutePaths: [String] = [
        "/",
        "/screening",
        "/films/salt-and-static",
        "/production",
        "/archive",
        "/composer",
        "/composer/notes",
        "/on-set",
        "/on-set/call-sheet",
        "/stage",
    ]

    /// Shared semantic VML body used identically across System, Editorial, and Cinema stylesheets.
    private static let sharedThemeVerificationBody: String = """
    <ScrollView id="theme-page" class="slate-page">
      <VStack id="theme-canvas" class="slate-canvas" alignment="leading" spacing="16">
        <HStack id="theme-bar" class="slate-theme-bar" spacing="8">
          <Button id="theme-pill-active" class="slate-theme-pill active">
            <Text>Active</Text>
          </Button>
          <Button id="theme-pill-idle" class="slate-theme-pill">
            <Text>Idle</Text>
          </Button>
        </HStack>
        <VStack id="theme-hero" class="slate-hero" data-pad="24" data-radius="18" alignment="leading" spacing="12">
          <Text id="theme-title" class="slate-title">Salt &amp; Static</Text>
          <Text id="theme-heading" class="slate-heading">Screening Room</Text>
          <Text id="theme-subhead" class="slate-subhead">Hanna Lindholm · 2026</Text>
          <Text id="theme-caption" class="slate-caption">Klaksvík Harbor, Faroe Islands</Text>
          <Text id="theme-timecode" class="slate-timecode">00:14:08:12</Text>
          <HStack spacing="8">
            <Text id="theme-badge" class="slate-badge">35mm</Text>
            <Text id="theme-badge-live" class="slate-badge-live">ROLLING</Text>
          </HStack>
        </VStack>
        <VStack id="theme-surface" class="slate-surface" alignment="leading" spacing="10">
          <VStack id="theme-subtle" class="slate-surface-subtle" alignment="leading" spacing="6">
            <Text id="theme-error" class="slate-alert-error">Missing scene title.</Text>
            <Text id="theme-success" class="slate-alert-success">Saved to production log.</Text>
          </VStack>
          <Divider id="theme-divider" class="slate-divider" />
          <VStack id="theme-poster" class="slate-poster-card" alignment="leading" spacing="6">
            <Text>Poster Tile</Text>
          </VStack>
          <HStack spacing="8">
            <Button id="theme-primary" class="slate-action-primary">
              <Text>Save</Text>
            </Button>
            <Button id="theme-secondary" class="slate-action">
              <Text>Reset</Text>
            </Button>
          </HStack>
          <VStack id="theme-unstyled" class="slate-surface slate-unstyled">
            <Text>Reset Layer</Text>
          </VStack>
        </VStack>
      </VStack>
    </ScrollView>
    """

    private struct SlateDocumentSpec {
        let name: String
        let vml: String
        let validateOnCurrentPlatform: Bool
    }

    private static var validatedTargetsForCurrentPlatform: Set<FyreTargetPlatform> {
        #if os(macOS)
        return [.macos]
        #elseif os(iOS)
        return [.ios, .ipados]
        #elseif os(tvOS)
        return [.tvos]
        #elseif os(watchOS)
        return [.watchos]
        #elseif os(visionOS)
        return [.visionos]
        #else
        return Set(FyreTargetPlatform.allCases)
        #endif
    }

    @Test("All clean Slate VML documents across all 6 targets and routes parse strictly with registered tags, zero unresolved modifiers, and zero FYRE-MOD-003 warnings")
    func allCleanSlateDocumentsParseWithZeroModifierIssues() async throws {
        let registry = FyreElementRegistry.standard()
        let parser = ModifierParser(registry: registry)
        let validatedTargets = Self.validatedTargetsForCurrentPlatform

        var mod003Events: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { event in
            if event.code == "FYRE-MOD-003" {
                mod003Events.append(event)
            }
        }
        defer {
            FyreDiagnostics.removeObserver(token)
        }

        var documents: [SlateDocumentSpec] = []

        for target in FyreTargetPlatform.allCases {
            let profile = FyreClientProfile.currentSystemDefault(target: target)
            let validate = validatedTargets.contains(target)
            let baseState = SlateAppState()

            for path in Self.allSlateRoutePaths {
                let vml = Self.generateSlateDocument(path: path, profile: profile, state: baseState)
                documents.append(SlateDocumentSpec(
                    name: "\(target.rawValue):\(path)",
                    vml: vml,
                    validateOnCurrentPlatform: validate
                ))
            }

            // Exercise conditional UI states (inspector open, empty archive search, composer errors/confirmations, offline).
            var inspectorState = SlateAppState()
            inspectorState.showShotInspector = true
            documents.append(SlateDocumentSpec(
                name: "\(target.rawValue):/production#inspector",
                vml: Self.generateSlateDocument(path: "/production", profile: profile, state: inspectorState),
                validateOnCurrentPlatform: validate
            ))

            var emptyArchiveState = SlateAppState()
            emptyArchiveState.archiveQuery = "no-such-shot-999"
            documents.append(SlateDocumentSpec(
                name: "\(target.rawValue):/archive#empty",
                vml: Self.generateSlateDocument(path: "/archive", profile: profile, state: emptyArchiveState),
                validateOnCurrentPlatform: validate
            ))

            var errorComposerState = SlateAppState()
            errorComposerState.sceneDraft.validationMessage = "Scene title is required."
            documents.append(SlateDocumentSpec(
                name: "\(target.rawValue):/composer#validation-error",
                vml: Self.generateSlateDocument(path: "/composer", profile: profile, state: errorComposerState),
                validateOnCurrentPlatform: validate
            ))

            var confirmedComposerState = SlateAppState()
            confirmedComposerState.sceneDraft.confirmationMessage = "Saved SC 14A — Storm Pier Arrival."
            confirmedComposerState.sceneDraft.isScriptNoteDirty = true
            documents.append(SlateDocumentSpec(
                name: "\(target.rawValue):/composer#confirmed",
                vml: Self.generateSlateDocument(path: "/composer", profile: profile, state: confirmedComposerState),
                validateOnCurrentPlatform: validate
            ))

            var offlineState = SlateAppState()
            offlineState.isOnSetOffline = true
            documents.append(SlateDocumentSpec(
                name: "\(target.rawValue):/on-set#offline",
                vml: Self.generateSlateDocument(path: "/on-set", profile: profile, state: offlineState),
                validateOnCurrentPlatform: validate
            ))
        }

        var exercisedTextCount = 0
        var exercisedImageCount = 0
        var exercisedShapeCount = 0

        for doc in documents {
            var nextID: FyreNodeID = 1
            let root = try LocalVMLParser.parse(doc.vml, manifest: .standard, startingNodeID: &nextID)
            var visitedElements = 0
            var visitedStyles = 0

            @MainActor
            func walk(_ node: FyreSubtreeNode) {
                if node.kind == .element {
                    visitedElements += 1
                    if doc.validateOnCurrentPlatform && !Self.containerChildTags.contains(node.tagName) {
                        #expect(
                            registry.hasView(for: node.tagName),
                            "Document '\(doc.name)' uses unregistered tag <\(node.tagName)>"
                        )
                    }
                    if let style = node.attributes["style"], !style.isEmpty {
                        visitedStyles += 1
                        if doc.validateOnCurrentPlatform {
                            Self.validateModifiers(
                                style,
                                tagName: node.tagName,
                                documentName: doc.name,
                                parser: parser,
                                exercisedTextCount: &exercisedTextCount,
                                exercisedImageCount: &exercisedImageCount,
                                exercisedShapeCount: &exercisedShapeCount
                            )
                        }
                    }
                }
                for child in node.children {
                    walk(child)
                }
            }

            walk(root)
            #expect(visitedElements > 0, "Document '\(doc.name)' had no element nodes")
            #expect(visitedStyles > 0, "Document '\(doc.name)' had no style attributes")
        }

        // Flush deferred MainActor FYRE-MOD-003 observer notifications.
        await Task.yield()
        await Task.yield()

        #expect(exercisedTextCount > 0)
        #expect(exercisedImageCount > 0)
        #expect(exercisedShapeCount > 0)
        #expect(
            mod003Events.isEmpty,
            "Clean Slate fixtures emitted FYRE-MOD-003 diagnostics: \(mod003Events.map(\.compactDescription))"
        )
    }

    @Test("All 3 Slate themes (System, Editorial, Cinema) resolve cleanly on the exact same VML page with zero diagnostics, zero console warnings, and declared @font-face families")
    func allThreeSlateThemesResolveCleanlyOnIdenticalVML() async throws {
        let registry = FyreElementRegistry.standard()
        let parser = ModifierParser(registry: registry)
        let capabilities = registry.makeDialectCapabilities()

        var mod003Events: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { event in
            if event.code == "FYRE-MOD-003" {
                mod003Events.append(event)
            }
        }
        defer {
            FyreDiagnostics.removeObserver(token)
        }

        let currentProfile = FyreClientProfile.currentSystemDefault()
        var lightProfile = currentProfile
        lightProfile.colorScheme = .light

        for theme in SlateTheme.allCases {
            let received = HostMessages()
            let host = LocalVMLMockHost()
            host.delegate = received
            SlateStylesheets.registerRoutes(on: host)
            await host.setDialectCapabilities(capabilities)

            let tabID = try await host.createTab(initialURL: nil, profile: lightProfile, geometry: GeometrySnapshot())
            let vml = SlateDocumentShell.document(
                title: "Theme Check — \(theme.title)",
                theme: theme,
                target: lightProfile.target,
                body: Self.sharedThemeVerificationBody
            )
            host.loadVML(vml, into: tabID, url: SlateCatalog.url(path: "/screening"))

            let root = try #require(host.currentRoot(for: tabID))
            let titleStyles = try #require(SlateCatalog.findElement(withID: "theme-title", in: root)?.resolvedStyleStatements)
            let heroStyles = try #require(SlateCatalog.findElement(withID: "theme-hero", in: root)?.resolvedStyleStatements)
            let pageStyles = try #require(SlateCatalog.findElement(withID: "theme-page", in: root)?.resolvedStyleStatements)
            let barStyles = try #require(SlateCatalog.findElement(withID: "theme-bar", in: root)?.resolvedStyleStatements)
            let unstyledStyles = try #require(SlateCatalog.findElement(withID: "theme-unstyled", in: root)?.resolvedStyleStatements)

            // attr(data-pad) / attr(data-radius) and @layer utilities reset; work identically across all 3 themes.
            #expect(heroStyles.contains("padding(24)"))
            #expect(heroStyles.contains { $0.contains("cornerRadius: 18") })
            #expect(unstyledStyles == ["padding(8)"])

            switch theme {
            case .system:
                #expect(titleStyles.contains("bold()"))
                #expect(titleStyles.contains("foregroundStyle(.primary)"))
            case .editorial:
                #expect(pageStyles.contains { $0.caseInsensitiveCompare("background(#F6F1E7)") == .orderedSame })
                #expect(titleStyles.contains { $0.contains(#"font(.custom("SlateEditorial","#) })
                #expect(titleStyles.contains { $0.caseInsensitiveCompare("foregroundStyle(#1C1915)") == .orderedSame })
            case .cinema:
                #expect(pageStyles.contains { $0.caseInsensitiveCompare("background(#0B0C11)") == .orderedSame })
                #expect(pageStyles.contains("colorScheme(.dark)"))
                #expect(titleStyles.contains { $0.contains(#"font(.custom("SlateCinema","#) })
                #expect(titleStyles.contains { $0.caseInsensitiveCompare("foregroundStyle(#F4F1EA)") == .orderedSame })
                #expect(barStyles.contains { $0.contains("glassEffect(") || $0.contains(".regularMaterial") })
            }

            // Validate EVERY resolved VSS modifier chain parses cleanly on this compiling platform with zero FYRE-MOD-003.
            var textCount = 0
            var imageCount = 0
            var shapeCount = 0
            @MainActor
            func validateResolved(_ node: FyreSubtreeNode) {
                if node.kind == .element, let statements = node.resolvedStyleStatements, !statements.isEmpty {
                    let joined = statements.joined(separator: ".")
                    Self.validateModifiers(
                        joined,
                        tagName: node.tagName,
                        documentName: "vss:\(theme.rawValue)",
                        parser: parser,
                        exercisedTextCount: &textCount,
                        exercisedImageCount: &imageCount,
                        exercisedShapeCount: &shapeCount
                    )
                }
                for child in node.children {
                    validateResolved(child)
                }
            }
            validateResolved(root)
            #expect(textCount > 0)

            // Both custom @font-face families and expected weights are declared with zero console warnings.
            let declaredFaces = received.fontFaces.withLock { $0 }
            let editorialWeights = Set(declaredFaces.filter { $0.family == "SlateEditorial" }.map(\.weight))
            let cinemaWeights = Set(declaredFaces.filter { $0.family == "SlateCinema" }.map(\.weight))
            #expect(editorialWeights == [.regular, .bold])
            #expect(cinemaWeights == [.semibold, .bold])
            #expect(received.console.withLock { $0 } == [], "Theme \(theme.rawValue) emitted console warnings")
        }

        // Switch all 3 themes live in HostedWindow on the same Slate route with zero diagnostics & live :hover reactivity.
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/screening"), initialTheme: .system)
        await controller.ensureStartedAndOpenActive()
        let session = try #require(controller.activeSession)

        for theme in SlateTheme.allCases {
            if controller.selectedTheme != theme {
                let previousRoot = session.store.root
                controller.selectTheme(theme)
                try await waitUntil {
                    session.store.root !== previousRoot
                        && controller.displayedVMLSource.contains(theme.stylesheetPath)
                }
            }

            await renderSession(session, controller: controller)
            #expect(
                session.debugDiagnostics.isEmpty,
                "Theme \(theme.rawValue) emitted diagnostics on /screening: \(session.debugDiagnostics.map { "[\($0.code ?? $0.category)] \($0.message)" })"
            )

            // Verify :hover scaleEffect updates cleanly on .slate-poster-card.
            if let posterCard = session.store.root?.all(where: { $0.attributes["class"]?.contains("slate-poster-card") == true }).first {
                let expectedScale = (theme == .cinema) ? "scaleEffect(1.03)" : "scaleEffect(1.02)"
                #expect(session.isPointerWanted && posterCard.canGetEffect)
                for isHovering in [true, false] {
                    session.setHover(posterCard.id, isHovering: isHovering)
                    try await waitUntil {
                        posterCard.resolvedStyleStatements?.contains(expectedScale) == isHovering
                    }
                }
            }
        }

        await Task.yield()
        await Task.yield()
        #expect(mod003Events.isEmpty, "Resolved Slate themes emitted FYRE-MOD-003: \(mod003Events.map(\.compactDescription))")
        await controller.shutdown()
    }

    @Test("Slate stylesheets adapt cleanly to dark mode, watchOS, and tvOS without warnings", arguments: [
        (SlateTheme.system, FyreTargetPlatform.macos, FyreColorScheme.dark, "font(.largeTitle)", "#1C1C1E", "padding(20)"),
        (.editorial, .macos, .dark, #"font(.custom("SlateEditorial", size: 30).bold())"#, "#221F1B", "padding(20)"),
        (.system, .watchos, .dark, "font(.title3)", ".quaternary.opacity(0.65)", "padding(6)"),
        (.editorial, .watchos, .dark, #"font(.custom("SlateEditorial", size: 20).bold())"#, "#221F1B", "padding(6)"),
        (.cinema, .watchos, .dark, #"font(.custom("SlateCinema", size: 24).bold())"#, "#151722", "padding(6)"),
        (.system, .tvos, .dark, "font(.largeTitle)", ".ultraThinMaterial", "padding(48)"),
        (.editorial, .tvos, .dark, #"font(.custom("SlateEditorial", size: 48).bold())"#, "#221F1B", "padding(48)"),
        (.cinema, .tvos, .dark, #"font(.custom("SlateCinema", size: 56).bold())"#, "#151722", "padding(48)"),
    ])
    func slateStylesheetsAdaptAcrossColorSchemesAndDevices(
        theme: SlateTheme,
        target: FyreTargetPlatform,
        colorScheme: FyreColorScheme,
        expectedTitleFont: String,
        expectedSurfaceToken: String,
        expectedPagePadding: String
    ) async throws {
        let received = HostMessages()
        let host = LocalVMLMockHost()
        host.delegate = received
        SlateStylesheets.registerRoutes(on: host)
        await host.setDialectCapabilities(FyreElementRegistry.standard().makeDialectCapabilities())

        let profile = FyreClientProfile(target: target, osVersion: "26.0", colorScheme: colorScheme)
        let tabID = try await host.createTab(initialURL: nil, profile: profile, geometry: GeometrySnapshot())
        let vml = SlateDocumentShell.document(
            title: "Slate Device Adaptation",
            theme: theme,
            target: target,
            body: Self.sharedThemeVerificationBody
        )
        host.loadVML(vml, into: tabID, url: SlateCatalog.url(path: "/screening"))

        let root = try #require(host.currentRoot(for: tabID))
        let titleNode = try #require(SlateCatalog.findElement(withID: "theme-title", in: root))
        let surfaceNode = try #require(SlateCatalog.findElement(withID: "theme-surface", in: root))
        let canvasNode = try #require(SlateCatalog.findElement(withID: "theme-canvas", in: root))

        #expect(titleNode.resolvedStyleStatements?.contains(expectedTitleFont) == true)
        #expect(surfaceNode.resolvedStyleStatements?.contains { $0.localizedCaseInsensitiveContains(expectedSurfaceToken) } == true)
        #expect(canvasNode.resolvedStyleStatements?.contains(expectedPagePadding) == true)

        let families = Set(received.fontFaces.withLock { $0.map(\.family) })
        #expect(families == ["SlateEditorial", "SlateCinema"])
        #expect(received.console.withLock { $0 } == [])
    }

    @Test("tokens.vss contains only #RRGGBB hex colors and plain numbers for all --* custom properties, plus @font-face declarations")
    func sharedTokensOnlyUseHexColorsAndPlainNumbers() {
        let tokenSheet = SlateStylesheets.tokensStylesheet
        let values = tokenSheet.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("--") }
            .map { $0.drop { $0 != ":" }.trimmingCharacters(in: CharacterSet(charactersIn: ": ;")) }

        #expect(values.count > 20)
        let invalidValues = values.filter { value in
            let isSixDigitHex = value.hasPrefix("#")
                && value.count == 7
                && value.dropFirst().allSatisfy(\.isHexDigit)
            let isPlainNumber = Double(value) != nil
            return !isSixDigitHex && !isPlainNumber
        }
        #expect(invalidValues == [], "tokens.vss contained non-#RRGGBB/non-number custom property values: \(invalidValues)")

        #expect(tokenSheet.contains(#"font-family: "SlateEditorial";"#))
        #expect(tokenSheet.contains(#"font-family: "SlateCinema";"#))
    }

    @Test("ShowcaseController renders every Slate route cleanly in HostedWindow with zero unexpected diagnostics")
    func allSlateRoutesRenderCleanlyInHostedWindow() async throws {
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/"), initialTheme: .editorial)
        defer {
            controller.engine.lifecycleTemplates.clearCachedTemplates(forOrigin: SlateCatalog.baseURL.absoluteString)
        }

        for path in Self.allSlateRoutePaths {
            let previousRoot = controller.activeSession?.store.root
            await controller.open(url: SlateCatalog.url(path: path))

            let session = try #require(controller.activeSession, "Missing session for \(path)")
            try await waitUntil {
                let rawPath = session.url?.path ?? ""
                let normalizedPath = rawPath.isEmpty ? "/" : rawPath
                return normalizedPath == path
                    && session.store.root != nil
                    && session.store.root !== previousRoot
                    && session.hasRenderedBody
            }

            await renderSession(session, controller: controller)
            #expect(controller.startupError == nil)
            #expect(
                session.debugDiagnostics.isEmpty,
                "Clean Slate route \(path) emitted unexpected diagnostics: \(session.debugDiagnostics.map { "[\($0.code ?? $0.category)] \($0.message)" })"
            )
        }

        await controller.engine.lifecycleTemplates.flushPersistence()
        await controller.shutdown()
    }

    @Test("ShowcaseController parses --route/--theme CLI args, switches theme/section, reloads cleanly, coalesces concurrent startup, and shuts down cleanly")
    func showcaseControllerCLIArgumentsThemeSectionReloadAndCoalescing() async throws {
        // 1. CLI launch argument parsing for --route and --theme
        #expect(ShowcaseController.routeURL(fromArguments: ["Slate", "--route=/"]) == SlateCatalog.url(path: "/"))
        #expect(ShowcaseController.routeURL(fromArguments: ["Slate", "--route=/composer"]) == SlateCatalog.url(path: "/composer"))
        #expect(ShowcaseController.routeURL(fromArguments: ["Slate", "--route", "/films/salt-and-static"]) == SlateCatalog.url(path: "/films/salt-and-static"))
        #expect(ShowcaseController.routeURL(fromArguments: ["Slate", "--route=on-set/call-sheet"]) == SlateCatalog.url(path: "/on-set/call-sheet"))
        #expect(ShowcaseController.routeURL(fromArguments: ["Slate", "--route=/onset"]) == SlateCatalog.url(path: "/on-set"))
        #expect(ShowcaseController.routeURL(fromArguments: ["Slate", "--route=/films/does-not-exist"]) == nil)

        #expect(ShowcaseController.theme(fromArguments: ["Slate", "--theme=system"]) == .system)
        #expect(ShowcaseController.theme(fromArguments: ["Slate", "--theme", "Editorial"]) == .editorial)
        #expect(ShowcaseController.theme(fromArguments: ["Slate", "--theme=cinema"]) == .cinema)
        #expect(ShowcaseController.theme(fromArguments: ["Slate", "--theme=unknown"]) == nil)

        // 2. Concurrent startup coalesces cleanly onto a single tab
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/screening"), initialTheme: .editorial)
        async let startA: Void = controller.ensureStartedAndOpenActive()
        async let startB: Void = controller.ensureStartedAndOpenActive()
        async let startC: Void = controller.ensureStarted()
        _ = await (startA, startB, startC)

        #expect(controller.startupError == nil)
        let session = try #require(controller.activeSession)
        #expect(session.id == 1)
        #expect(controller.engine.session(for: 2) == nil)
        #expect(controller.selectedTheme == .editorial)
        #expect(controller.selectedRoute == .screening)

        // 3. selectTheme(_:) reloads with the chosen stylesheet
        let preThemeRoot = session.store.root
        controller.selectTheme(.cinema)
        #expect(controller.selectedTheme == .cinema)
        #expect(controller.currentVSSSource == SlateStylesheets.stylesheet(for: .cinema))
        try await waitUntil {
            session.store.root !== preThemeRoot
                && controller.displayedVMLSource.contains("/styles/cinema.vss")
        }

        // Activating VML theme pill button switches theme through the host input pipeline
        let themeHostRoot = try #require(controller.host.currentRoot(for: session.id))
        let systemPill = try #require(SlateCatalog.findElement(withID: "btn-theme-system", in: themeHostRoot))
        let prePillRoot = session.store.root
        session.activate(systemPill.id)
        try await waitUntil {
            controller.selectedTheme == .system
                && session.store.root !== prePillRoot
                && controller.displayedVMLSource.contains("/styles/system.vss")
        }

        // 4. selectSection(_:) navigates from standalone route to target section, and navigateHome() returns to /
        controller.selectSection(.archive)
        #expect(controller.selectedRoute == .archive)
        try await waitUntil {
            session.url?.path == "/archive"
                && session.store.root?.descendant(withID: "archive-search-list") != nil
        }

        // reloadActiveRoute() replaces the document root cleanly
        let preReloadRoot = session.store.root
        controller.reloadActiveRoute()
        try await waitUntil {
            session.store.root != nil
                && session.store.root !== preReloadRoot
                && session.store.root?.descendant(withID: "archive-search-list") != nil
        }
        #expect(session.debugDiagnostics.isEmpty)

        controller.navigateHome()
        try await waitUntil {
            let rawPath = session.url?.path ?? ""
            return (rawPath.isEmpty ? "/" : rawPath) == "/"
                && session.store.root != nil
        }
        #expect(controller.selectedRoute == .screening)

        // 5. shutdown() tears down engine, session, and host state
        let closedTabID = session.id
        await controller.shutdown()
        #expect(controller.engine.isStarted == false)
        #expect(controller.activeSession == nil)
        #expect(controller.engine.session(for: closedTabID) == nil)
        #expect(controller.host.currentRoot(for: closedTabID) == nil)
    }

    @Test("ShowcaseController shutdown -> ensureStartedAndOpenActive() restart recovery preserves input and dialog handlers")
    func showcaseControllerShutdownAndRestartRecovery() async throws {
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/screening"), initialTheme: .editorial)
        await controller.ensureStartedAndOpenActive()

        // 1. Verify watchlist input works before shutdown (Salt & Static starts in watchlist).
        let initialSession = try #require(controller.activeSession)
        let initialHostRoot = try #require(controller.host.currentRoot(for: initialSession.id))
        let watchlistBtnBefore = try #require(SlateCatalog.findElement(withID: "btn-watchlist-salt-and-static", in: initialHostRoot))
        initialSession.activate(watchlistBtnBefore.id)
        try await waitUntil {
            initialSession.store.root?.descendant(withID: "btn-watchlist-salt-and-static")?.textContent.contains("Add to Watchlist") == true
        }

        // 2. Shut down the controller (clears host input/dialog/profile handlers).
        await controller.shutdown()
        #expect(controller.engine.isStarted == false)
        #expect(controller.activeSession == nil)

        // 3. Restart via ensureStartedAndOpenActive() and verify inputs still work.
        await controller.ensureStartedAndOpenActive()
        #expect(controller.startupError == nil)
        #expect(controller.engine.isStarted == true)

        let restartedSession = try #require(controller.activeSession)
        let restartedHostRoot = try #require(controller.host.currentRoot(for: restartedSession.id))
        let watchlistBtnAfter = try #require(SlateCatalog.findElement(withID: "btn-watchlist-salt-and-static", in: restartedHostRoot))
        restartedSession.activate(watchlistBtnAfter.id)
        try await waitUntil {
            restartedSession.store.root?.descendant(withID: "btn-watchlist-salt-and-static")?.textContent.contains("In Watchlist") == true
        }

        // 4. Verify dialog handlers STILL work after restart via Book Screening confirmation dialog.
        let postToggleHostRoot = try #require(controller.host.currentRoot(for: restartedSession.id))
        let bookBtn = try #require(SlateCatalog.findElement(withID: "btn-book-screening-salt-and-static", in: postToggleHostRoot))
        restartedSession.activate(bookBtn.id)
        try await waitUntil { restartedSession.activeDialog != nil }
        restartedSession.respondToDialog(.accepted(text: nil))
        try await waitUntil {
            restartedSession.store.root?.descendant(withID: "screening-notice")?.textContent.contains("Confirmed screening pass for Salt & Static.") == true
        }

        await controller.shutdown()
    }

    @Test("ShowcaseRootView mounts cleanly, toggles Source Inspector, and switches themes and routes without diagnostics")
    func showcaseRootViewMountsAndSwitchesCleanly() async throws {
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/screening"), initialTheme: .editorial)
        let window = HostedWindow(
            ShowcaseRootView(controller: controller)
                .frame(width: 1040, height: 720),
            size: CGSize(width: 1040, height: 720)
        )
        defer { window.close() }

        try await waitUntil {
            window.hasAppeared
                && controller.activeSession?.store.root != nil
                && controller.activeSession?.hasRenderedBody == true
        }

        let session = try #require(controller.activeSession)
        #expect(controller.startupError == nil)
        #expect(
            session.debugDiagnostics.isEmpty,
            "ShowcaseRootView emitted diagnostics: \(session.debugDiagnostics.map(\.message))"
        )

        // Toggle Source Inspector on and switch theme + section while mounted.
        controller.showVMLInspector = true
        await Task.yield()

        let preThemeRoot = session.store.root
        controller.selectTheme(.cinema)
        try await waitUntil {
            session.store.root !== preThemeRoot
                && controller.displayedVMLSource.contains("/styles/cinema.vss")
        }

        controller.selectSection(.composer)
        try await waitUntil {
            session.url?.path == "/composer"
                && session.store.root?.descendant(withID: "scene-form") != nil
        }

        controller.showVMLInspector = false
        await Task.yield()
        #expect(session.debugDiagnostics.isEmpty)

        window.close()
        await controller.shutdown()
    }

    #if os(macOS)
    @Test("ShowcaseRootView 3-tab Source Inspector (VML, swiftui.vss, tokens.vss) toggles cleanly and Copy copies exact live source text")
    func sourceInspectorThreeTabsAndCopyToClipboard() async throws {
        let clipboard = Clipboard()
        defer { clipboard.close() }

        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/screening"), initialTheme: .editorial)
        let window = HostedWindow(
            ShowcaseRootView(controller: controller),
            size: CGSize(width: 1120, height: 740)
        )
        defer { window.close() }

        try await waitUntil {
            window.hasAppeared
                && controller.activeSession?.hasRenderedBody == true
                && !controller.displayedVMLSource.isEmpty
        }

        // Open Source Inspector by activating the VML btn-toggle-source button.
        let session = try #require(controller.activeSession)
        let hostRoot = try #require(controller.host.currentRoot(for: session.id))
        let toggleBtn = try #require(SlateCatalog.findElement(withID: "btn-toggle-source", in: hostRoot))
        session.activate(toggleBtn.id)
        try await waitUntil { controller.showVMLInspector }

        // Locate the 3-tab segmented Picker (VML, swiftui.vss, tokens.vss).
        var tabPicker: NSSegmentedControl?
        try await waitUntil {
            window.layout()
            tabPicker = Self.allViews(NSSegmentedControl.self, in: window).first { control in
                control.segmentCount == 3 && control.label(forSegment: 0) == "VML"
            }
            return tabPicker != nil
        }
        let picker = try #require(tabPicker)
        #expect(picker.label(forSegment: 0) == "VML")
        #expect(picker.label(forSegment: 1) == "swiftui.vss")
        #expect(picker.label(forSegment: 2) == "tokens.vss")

        // 1. VML tab copies exact live VML source.
        try await waitUntil {
            Self.copyButton(in: window) != nil
                && window.accessibilityElements.flatMap(\.all).contains { $0.value == "/screening" }
        }
        #expect(Self.copyButton(in: window)?.press() == true)
        try await waitUntil { clipboard.text == [controller.displayedVMLSource] }

        // 2. swiftui.vss tab copies exact active theme stylesheet (and updates live on selectTheme).
        picker.selectedSegment = 1
        picker.sendAction(picker.action, to: picker.target)
        try await waitUntil {
            window.accessibilityElements.flatMap(\.all).contains { $0.value == "/styles/editorial.vss" }
        }
        #expect(Self.copyButton(in: window)?.press() == true)
        try await waitUntil { clipboard.text == [controller.currentVSSSource] }

        controller.selectTheme(.cinema)
        try await waitUntil {
            window.accessibilityElements.flatMap(\.all).contains { $0.value == "/styles/cinema.vss" }
        }
        #expect(Self.copyButton(in: window)?.press() == true)
        try await waitUntil { clipboard.text == [SlateStylesheets.stylesheet(for: .cinema)] }

        // 3. tokens.vss tab copies exact framework-agnostic tokens stylesheet.
        picker.selectedSegment = 2
        picker.sendAction(picker.action, to: picker.target)
        try await waitUntil {
            window.accessibilityElements.flatMap(\.all).contains { $0.value == "/styles/tokens.vss" }
        }
        #expect(Self.copyButton(in: window)?.press() == true)
        try await waitUntil { clipboard.text == [controller.tokensVSSSource] }

        // 4. Done button dismisses the Source Inspector cleanly.
        let doneButton = try #require(
            window.accessibilityElements.flatMap(\.all).first { $0.role.hasPrefix("AXButton") && $0.label == "Done" }
        )
        #expect(doneButton.press() == true)
        try await waitUntil { !controller.showVMLInspector }
        #expect(session.debugDiagnostics.isEmpty)

        window.close()
        await controller.shutdown()
    }
    #endif

    @Test("10,000-shot Archive filters by scope and search query and executes live RenderOp diff sync burst without reloading root")
    func archiveSearchScopeFilteringAndLiveDiffSyncBurst() async throws {
        // 1. Deterministic 10,000-shot archive catalog invariants.
        let allResult = SlateCatalog.archiveShots(query: "", scope: "all", limit: 250)
        #expect(allResult.totalMatches == 10_000)
        #expect(allResult.items.count == 250)
        #expect(allResult.items.first?.code == "R01-S001-T01")

        let selectsResult = SlateCatalog.archiveShots(query: "", scope: "selects", limit: 40)
        #expect(selectsResult.totalMatches == 2_000)
        #expect(selectsResult.items.allSatisfy { $0.category == "selects" })

        let vfxResult = SlateCatalog.archiveShots(query: "", scope: "vfx", limit: 40)
        #expect(vfxResult.totalMatches == 2_000)
        #expect(vfxResult.items.allSatisfy { $0.category == "vfx" })

        let soundResult = SlateCatalog.archiveShots(query: "", scope: "sound", limit: 40)
        #expect(soundResult.totalMatches == 2_000)
        #expect(soundResult.items.allSatisfy { $0.category == "sound" })

        let exactLast = SlateCatalog.archiveShots(query: "R10-S1000-T10", scope: "all", limit: 10)
        #expect(exactLast.totalMatches == 1)
        #expect(exactLast.items.first?.code == "R10-S1000-T10")

        let noMatch = SlateCatalog.archiveShots(query: "no-such-shot-xyz", scope: "all", limit: 10)
        #expect(noMatch.totalMatches == 0)
        #expect(noMatch.items.isEmpty)

        // 2. End-to-end live ShowcaseController flow on /archive.
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/archive"), initialTheme: .editorial)
        await controller.ensureStartedAndOpenActive()

        let session = try #require(controller.activeSession)
        try await waitUntil {
            session.store.root?.descendant(withID: "archive-match-count")?.textContent.contains("of 10,000 indexed") == true
        }

        // Scope filter -> VFX Plates (2,000 matches)
        let initialHostRoot = try #require(controller.host.currentRoot(for: session.id))
        let vfxScopeBtn = try #require(SlateCatalog.findElement(withID: "btn-scope-vfx", in: initialHostRoot))
        session.activate(vfxScopeBtn.id)
        try await waitUntil {
            session.store.root?.descendant(withID: "archive-match-count")?.textContent.contains("of 2,000 matching") == true
        }

        // Search query combined with VFX scope -> exact 2 VFX takes in R05-S500 (T02 and T07)
        let searchList = try #require(session.store.root?.descendant(withID: "archive-search-list"))
        session.dispatchCustomEvent(searchList.id, name: "input", detail: ["value": "R05-S500"])
        try await waitUntil {
            guard let root = session.store.root else { return false }
            return root.descendant(withID: "archive-row-R05-S500-T02") != nil
                && root.descendant(withID: "archive-row-R05-S500-T07") != nil
                && root.descendant(withID: "archive-match-count")?.textContent.hasPrefix("Showing 2 of 2 matching") == true
        }

        // Dismiss search and return to All Shots
        let filteredSearchList = try #require(session.store.root?.descendant(withID: "archive-search-list"))
        session.dispatchCustomEvent(filteredSearchList.id, name: "dismiss", detailJSON: "{}")
        try await waitUntil {
            session.store.root?.descendant(withID: "archive-match-count")?.textContent.contains("of 2,000 matching") == true
        }

        let postDismissHostRoot = try #require(controller.host.currentRoot(for: session.id))
        let allScopeBtn = try #require(SlateCatalog.findElement(withID: "btn-scope-all", in: postDismissHostRoot))
        session.activate(allScopeBtn.id)
        try await waitUntil {
            session.store.root?.descendant(withID: "archive-match-count")?.textContent.contains("of 10,000 indexed") == true
        }

        // Live RenderOp diff sync burst preserves the exact document root and updates latency + shot statuses in place.
        let preSyncRoot = try #require(session.store.root)
        let syncHostRoot = try #require(controller.host.currentRoot(for: session.id))
        let syncBtn = try #require(SlateCatalog.findElement(withID: "btn-archive-sync", in: syncHostRoot))
        session.activate(syncBtn.id)

        try await waitUntil {
            guard let root = session.store.root else { return false }
            let latencyText = root.descendant(withID: "archive-latency-readout")?.textContent ?? ""
            let firstStatus = root.descendant(withID: "archive-status-R01-S001-T01")?.textContent ?? ""
            return latencyText.hasPrefix("Sync #1 · ")
                && latencyText.contains("ms RenderOp commit")
                && firstStatus.hasPrefix("SYNC #1 · ")
        }
        #expect(session.store.root === preSyncRoot)
        #expect(controller.latestCommitLatencyMs != nil)

        await controller.shutdown()
    }

    @Test("Scene Composer WebForm validates blank title and short PIN errors, saves valid draft, and serves live %PDF-1.4 Call Sheet bytes")
    func sceneComposerWebFormValidationAndCallSheetPDF() async throws {
        // 1. Direct PDF generator sanity check.
        let directPDF = SlateCallSheetPDF.generate(film: SlateCatalog.films[0], draft: SlateSceneDraft())
        #expect(directPDF.starts(with: Data("%PDF-1.4\n".utf8)))
        #expect(String(decoding: directPDF, as: UTF8.self).contains("%%EOF"))

        // 2. End-to-end <WebForm> POST validation on /composer.
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/composer"), initialTheme: .editorial)
        await controller.ensureStartedAndOpenActive()

        let session = try #require(controller.activeSession)
        try await waitUntil { session.store.root?.descendant(withID: "scene-form") != nil }

        // Blank title -> HTTP 422 validation error.
        let titleFieldBlank = try #require(session.store.root?.descendant(withID: "scene-title"))
        session.editControl(titleFieldBlank.id, state: .text(value: "   "))
        try await waitUntil { titleFieldBlank.acknowledgedEditRevision == titleFieldBlank.outboundEditRevision }

        let saveBtnBlank = try #require(session.store.root?.descendant(withID: "btn-scene-save"))
        session.activate(saveBtnBlank.id)
        try await waitUntil {
            session.store.root?.descendant(withID: "scene-validation-message")?.textContent.contains("Scene title is required") == true
        }
        #expect(session.store.root?.descendant(withID: "scene-confirmation-message") == nil)

        // Valid title + short PIN (< 4 chars) -> HTTP 422 validation error.
        let titleFieldShortPIN = try #require(session.store.root?.descendant(withID: "scene-title"))
        let pinFieldShort = try #require(session.store.root?.descendant(withID: "screener-pin"))
        session.editControl(titleFieldShortPIN.id, state: .text(value: "Lighthouse Beacon Cut"))
        session.editControl(pinFieldShort.id, state: .text(value: "12"))
        try await waitUntil {
            titleFieldShortPIN.acknowledgedEditRevision == titleFieldShortPIN.outboundEditRevision
                && pinFieldShort.acknowledgedEditRevision == pinFieldShort.outboundEditRevision
        }

        let saveBtnShortPIN = try #require(session.store.root?.descendant(withID: "btn-scene-save"))
        session.activate(saveBtnShortPIN.id)
        try await waitUntil {
            session.store.root?.descendant(withID: "scene-validation-message")?.textContent.contains("Screener PIN must be at least 4 characters") == true
        }
        #expect(session.store.root?.descendant(withID: "scene-confirmation-message") == nil)

        // Valid title + valid 4-digit PIN -> HTTP 200 confirmation.
        let titleFieldValid = try #require(session.store.root?.descendant(withID: "scene-title"))
        let pinFieldValid = try #require(session.store.root?.descendant(withID: "screener-pin"))
        session.editControl(titleFieldValid.id, state: .text(value: "Lighthouse Beacon Cut"))
        session.editControl(pinFieldValid.id, state: .text(value: "8842"))
        try await waitUntil {
            titleFieldValid.acknowledgedEditRevision == titleFieldValid.outboundEditRevision
                && pinFieldValid.acknowledgedEditRevision == pinFieldValid.outboundEditRevision
        }

        let saveBtnValid = try #require(session.store.root?.descendant(withID: "btn-scene-save"))
        session.activate(saveBtnValid.id)
        try await waitUntil {
            session.store.root?.descendant(withID: "scene-confirmation-message")?.textContent.contains("Saved SC 14A — Lighthouse Beacon Cut") == true
        }
        #expect(session.store.root?.descendant(withID: "scene-validation-message") == nil)

        // 3. Live /files/call-sheet-day12.pdf reflects saved <WebForm> state and streams real %PDF-1.4 bytes.
        let callSheetLink = try #require(session.store.root?.descendant(withID: "btn-open-callsheet"))
        #expect(callSheetLink.attributes["destination"] == SlateAssets.callSheetPath)

        var capturedOffer: FyreFileOffer?
        var capturedPDFBytes: Data?
        controller.engine.onFile = { offer in
            capturedOffer = offer
            return .take { fileURL in
                capturedPDFBytes = try? Data(contentsOf: fileURL)
            }
        }
        session.navigate(to: SlateCatalog.url(path: SlateAssets.callSheetPath))

        try await waitUntil { capturedPDFBytes != nil }
        let offer = try #require(capturedOffer)
        #expect(offer.mimeType == "application/pdf")
        #expect(offer.name == "Slate-Day12-CallSheet.pdf")

        let pdfBytes = try #require(capturedPDFBytes)
        #expect(pdfBytes.starts(with: Data("%PDF-1.4\n".utf8)))
        let pdfText = String(decoding: pdfBytes, as: UTF8.self)
        #expect(pdfText.contains("%%EOF"))
        #expect(pdfText.contains("Lighthouse Beacon Cut"))

        controller.engine.onFile = nil
        await controller.shutdown()
    }

    @Test("On-Set offline simulation keeps /on-set/call-sheet connected cached, disconnects /on-set/dailies-sync, enters .error on HTTP 503, and recovers online")
    func onSetOfflineCachedRouteUncachedDisconnectHTTP503AndRecovery() async throws {
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/on-set"), initialTheme: .editorial)
        defer {
            controller.engine.lifecycleTemplates.clearCachedTemplates(forOrigin: SlateCatalog.baseURL.absoluteString)
        }

        await controller.ensureStartedAndOpenActive()
        let session = try #require(controller.activeSession)

        // 1. Online On-Set session extracts Tier 1 remote <head> templates and handles live Cue Clap RenderOp diff.
        try await waitUntil {
            session.hasRenderedBody
                && session.connectionState == .connected
                && controller.engine.lifecycleTemplates.template(for: .disconnected, origin: session.activeOrigin)?.source == .liveRemoteHead
        }

        let preClapRoot = try #require(session.store.root)
        let clapBtn = try #require(preClapRoot.descendant(withID: "btn-cue-clap"))
        session.activate(clapBtn.id)
        try await waitUntil {
            session.store.root?.descendant(withID: "onset-take-readout")?.textContent == "SC 14A · Take 04"
        }
        #expect(session.store.root === preClapRoot)

        // 2. Simulate offline: /on-set/call-sheet loads from offline cache and stays .connected.
        controller.setOnSetOffline(true)
        #expect(controller.isOnSetOffline == true)
        #expect(controller.host.isSimulatedOffline == true)
        #expect(controller.reachability.isConnected == false)

        session.navigate(to: SlateCatalog.url(path: "/on-set/call-sheet"))
        try await waitUntil {
            session.url?.path == "/on-set/call-sheet"
                && session.store.root?.descendant(withID: "cached-callsheet-badge") != nil
        }
        #expect(session.connectionState == .connected)
        #expect(session.hasRenderedBody == true)

        // 3. Uncached /on-set/dailies-sync transitions to .disconnected while preserving hasRenderedBody.
        session.navigate(to: SlateCatalog.url(path: "/on-set/dailies-sync"))
        try await waitUntil {
            if case .disconnected = session.connectionState {
                return true
            }
            return false
        }
        #expect(session.hasRenderedBody == true)

        // 4. HTTP 503 enters .error with statusCode == 503.
        controller.setOnSetOffline(false)
        session.clearNavigationError()
        session.navigate(to: SlateCatalog.url(path: "/on-set/error-503"))
        try await waitUntil {
            if case let .error(failure) = session.connectionState {
                return failure.statusCode == 503
            }
            return false
        }
        if case let .error(failure) = session.connectionState {
            #expect(failure.statusCode == 503)
        } else {
            Issue.record("Expected .error(503), got \(session.connectionState)")
        }

        // 5. Restore online and exercise in-page On-Set buttons (offline -> 503 -> online recovery).
        session.clearNavigationError()
        session.navigate(to: SlateSection.onSet.url)
        try await waitUntil {
            session.url?.path == "/on-set"
                && session.connectionState == .connected
                && session.lastNavigationFailure == nil
                && session.store.root?.descendant(withID: "btn-onset-offline") != nil
        }

        let offlineBtn = try #require(session.store.root?.descendant(withID: "btn-onset-offline"))
        session.activate(offlineBtn.id)
        try await waitUntil {
            guard case .disconnected = session.connectionState else { return false }
            return controller.isOnSetOffline
                && session.store.root?.descendant(withID: "onset-tally-badge")?.textContent == "OFFLINE · CACHE MODE"
        }

        let error503Btn = try #require(session.store.root?.descendant(withID: "btn-onset-503"))
        session.activate(error503Btn.id)
        try await waitUntil {
            if case let .error(failure) = session.connectionState {
                return failure.statusCode == 503
            }
            return false
        }

        let onlineBtn = try #require(session.store.root?.descendant(withID: "btn-onset-online"))
        session.activate(onlineBtn.id)
        try await waitUntil {
            session.connectionState == .connected
                && session.lastNavigationFailure == nil
                && !controller.isOnSetOffline
                && session.store.root?.descendant(withID: "onset-tally-badge")?.textContent == "ROLLING · UNIT A"
        }
        #expect(session.hasRenderedBody == true)

        // 6. Switching away from On Set while offline automatically restores online mode.
        controller.setOnSetOffline(true)
        controller.selectSection(.screening)
        #expect(controller.isOnSetOffline == false)
        #expect(controller.host.isSimulatedOffline == false)
        #expect(controller.reachability.isConnected == true)
        try await waitUntil { session.url?.path == "/screening" && session.hasRenderedBody }

        controller.engine.lifecycleTemplates.clearCachedTemplates(forOrigin: SlateCatalog.baseURL.absoluteString)
        await controller.engine.lifecycleTemplates.flushPersistence()
        await controller.shutdown()
    }

    @Test("VMLSyntaxHighlighter preserves exact characters and produces multi-color runs for VML, embedded SwiftUI styles, and Slate VSS")
    func vmlSyntaxHighlighterPreservesTextAndTokenizesMarkupAndStyles() {
        let sample = """
        <!-- Slate screening hero -->
        <ZStack id="screening-hero" class="slate-hero" data-pad="22" style='padding(22).background(.blue.opacity(0.2)).matchedTransitionSource(id: "poster", in: screeningZoom)'>
          <Text class="slate-title">Salt &amp; Static &lt;35mm&gt;</Text>
          <Button id="btn-cue-clap" disabled="false" style="sensoryFeedback(.impact, trigger: cueTick)" />
        </ZStack>
        """

        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let attributed = VMLSyntaxHighlighter.highlight(sample, colorScheme: scheme)
            #expect(String(attributed.characters) == sample)
            #expect(attributed.runs.count > 25)
            let distinctColors = Set(attributed.runs.compactMap { $0.foregroundColor?.description })
            #expect(distinctColors.count >= 6)

            let highlightedTokens = VMLSyntaxHighlighter.highlight(SlateStylesheets.tokensStylesheet, colorScheme: scheme)
            #expect(String(highlightedTokens.characters) == SlateStylesheets.tokensStylesheet)
            #expect(highlightedTokens.runs.count > 10)
        }

        // Malformed / unclosed input never crashes and preserves exact text.
        let malformed = "<VStack id=\"unclosed style='padding(16) <!-- unterminated"
        let highlightedMalformed = VMLSyntaxHighlighter.highlight(malformed, colorScheme: .dark)
        #expect(String(highlightedMalformed.characters) == malformed)
    }

    #if os(macOS)
    @Test("A showcase app on a Mac ends when its last window closes, after its engines have shut down")
    func endsAfterLastWindow() async throws {
        let controller = ShowcaseController()
        await controller.ensureStartedAndOpenActive()
        #expect(controller.engine.isStarted)

        let delegate = ShowcaseAppDelegate()
        var hasQuit = false
        delegate.quit = { _ in hasQuit = true }
        #expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(.shared))
        try await waitUntil { hasQuit }
        #expect(!controller.engine.isStarted)
    }
    #endif

    // MARK: - Helpers

    /// Generates the VML document for a Slate `path`, `profile`, and `state` without starting an engine.
    private static func generateSlateDocument(
        path: String,
        profile: FyreClientProfile,
        state: SlateAppState
    ) -> String {
        let request = FyreRouteRequest(
            url: SlateCatalog.url(path: path),
            accept: FyreAcceptHeader(profile)
        )
        switch path {
        case "/":
            return SlateDocumentShell.rootAppDocument(request: request, state: state)
        case "/screening":
            return ScreeningPages.screeningPage(request: request, state: state)
        case "/films/salt-and-static":
            return ScreeningPages.filmDetailPage(slug: "salt-and-static", request: request, state: state)
        case "/production":
            return ProductionPages.productionPage(request: request, state: state)
        case "/archive":
            return ProductionPages.archivePage(request: request, state: state)
        case "/composer":
            return ComposerAndOnSetPages.composerPage(request: request, state: state)
        case "/composer/notes":
            return ComposerAndOnSetPages.scriptNotesPage(request: request, state: state)
        case "/on-set":
            return ComposerAndOnSetPages.onSetPage(request: request, state: state)
        case "/on-set/call-sheet":
            return ComposerAndOnSetPages.cachedCallSheetPage(request: request, state: state)
        case "/stage":
            return ComposerAndOnSetPages.stageBlockingPage(request: request, state: state)
        default:
            return SlateDocumentShell.rootAppDocument(request: request, state: state)
        }
    }

    /// Parses and applies a modifier chain according to element context to catch unknown modifiers and `FYRE-MOD-003`.
    private static func validateModifiers(
        _ style: String,
        tagName: String,
        documentName: String,
        parser: ModifierParser,
        exercisedTextCount: inout Int,
        exercisedImageCount: inout Int,
        exercisedShapeCount: inout Int
    ) {
        let parsed = parser.parse(style)
        #expect(
            parsed.issues.isEmpty,
            "Document '\(documentName)' <\(tagName)> has modifier issues for style \"\(style)\": \(parsed.issues)"
        )

        switch tagName {
        case "Text":
            exercisedTextCount += 1
            _ = parsed.applyToText(SwiftUI.Text(""))
        case "Image", "AsyncImage":
            exercisedImageCount += 1
            _ = parsed.applyToImage(SwiftUI.Image(systemName: "film"))
        case let tag where shapeTags.contains(tag):
            exercisedShapeCount += 1
            _ = parsed.applyToShape(SwiftUI.Rectangle())
        default:
            #expect(
                parsed.viewContextDropIssues.isEmpty,
                "Document '\(documentName)' <\(tagName)> dropped context-only modifiers for style \"\(style)\": \(parsed.viewContextDropIssues)"
            )
            _ = parsed.allAsViewModifiers
        }
    }

    /// The fonts and the console messages that a host sends.
    private final class HostMessages: FyreHostDelegate, Sendable {
        let fontFaces = Mutex<[FyreFontFaceDescriptor]>([])
        let console = Mutex<[String]>([])

        func hostDidDeclareFontFace(_ payload: FyreFontFacePayload) {
            fontFaces.withLock { $0.append(payload.descriptor) }
        }

        func hostDidEmitConsole(tabID: FyreTabID, level: FyreConsoleLevel, message: String) {
            console.withLock { $0.append(message) }
        }

        func hostDidEmitCommit(_ commit: RenderCommit) {}
        func hostDidEmitNavigation(_ event: FyreNavigationEvent) {}
        func hostDidRequestDialog(_ request: FyreDialogRequest) {}
        func hostDidFailNavigation(tabID: FyreTabID, url: URL, errorDescription: String) {}
    }

    /// Shows `session` in a window until it has settled, and everything it reported is recorded.
    private func renderSession(_ session: FyreTabSession, controller: ShowcaseController) async {
        let window = HostedWindow(
            FyreView(session: session, reachability: controller.reachability)
                .environment(controller.engine)
                .environment(controller.engine.modifierParser)
                .environment(\.fyreContext, FyreRenderContext(session: session, engine: controller.engine))
                .frame(width: 900, height: 720),
            size: CGSize(width: 900, height: 720)
        )
        defer { window.close() }
        session.receiveMeasurementRequest(.untilStopped)
        let nodesOnScreen = await waitUntilStill { window.hasAppeared ? session.geometry.trackedNodeCount : nil }
        #expect((nodesOnScreen ?? 0) > 0)
        await Task.yield()
    }

    #if os(macOS)
    private static func allViews<Found: NSView, Content: View>(
        _ type: Found.Type,
        in window: HostedWindow<Content>
    ) -> [Found] {
        var found: [Found] = []
        var stack: [NSView] = [window.hosting]
        while let current = stack.popLast() {
            if let match = current as? Found {
                found.append(match)
            }
            stack.append(contentsOf: current.subviews.reversed())
        }
        return found
    }

    private static func copyButton<Content: View>(in window: HostedWindow<Content>) -> AccessibilityElement? {
        window.accessibilityElements.flatMap(\.all).first {
            $0.role.hasPrefix("AXButton") && ($0.label == "Copy" || $0.label == "Copied")
        }
    }
    #endif

    private func waitUntil(
        sourceLocation: SourceLocation = #_sourceLocation,
        condition: @MainActor () -> Bool
    ) async throws {
        let isMet = await FyreTestSupport.waitUntil(condition: condition)
        try #require(isMet, "Timed out waiting for condition", sourceLocation: sourceLocation)
    }
}
