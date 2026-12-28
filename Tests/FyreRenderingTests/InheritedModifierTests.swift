import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// SwiftUI hands two things from around a stack to every view in it: the environment, and the styles of controls. The client does the
/// same for a view that a page opens in its stack, so the registry has to know which modifiers these are.
@MainActor
@Suite("Modifiers that a view in a stack inherits", .oneAtATime)
struct InheritedModifierTests {
    /// They change the environment, but that is only a part of what they do.
    private static let exceptions: Set = [
        "accessibilityIgnoresInvertColors", "background", "confirmationDialog", "contentShape", "contentToolbar", "contextMenu",
        "defaultFocus", "digitalCrownAccessory", "flipsForRightToLeftLayoutDirection", "focusable", "glassBackgroundEffect",
        "glassEffect", "hoverEffect", "inspector", "layoutDirectionBehavior", "pointerStyle", "safeAreaBar", "search",
        "searchCompletion", "searchScopes", "searchable", "swipeActions", "textInputCompletion", "toolbar",
    ]

    /// They are for the pointer and for the bar of the page, and not for the controls inside.
    private static let otherStyles: Set = ["pointerStyle", "toolbarForegroundStyle"]

    /// They change the environment on some systems only.
    private static let idleOnSomeSystems: Set = ["allowsWindowActivationEvents", "dialogSeverity", "tabViewSidebarBottomBar"]

    /// On some systems, they take no argument at all.
    private static let withoutArguments: Set = ["containerBackground", "contentToolbar", "scrollInputBehavior"]

    @Test("The registry knows each modifier that changes the environment, and each style of controls")
    func everyModifier() async throws {
        let page = try await Page()
        let registry = page.engine.registry
        let without = page.environment(inside: nil)
        var wrong: [String] = [], unknown: [String] = []
        for name in registry.registeredModifierNames.sorted() {
            guard let modifiers = Self.modifiers(named: name, in: registry) else { continue }
            guard let first = modifiers.first else {
                if !Self.withoutArguments.contains(name) { unknown.append(name) }
                continue
            }
            let changesEnvironment = modifiers.contains { ![without, []].contains(page.environment(inside: $0)) }
            if !changesEnvironment, Self.idleOnSomeSystems.contains(name) { continue }
            // Styles of controls and of texts are not in the environment.
            let isStyle = name.hasSuffix("Style") && !Self.otherStyles.contains(name) || name == "textSelection"
            let isInherited = (changesEnvironment || isStyle) && !Self.exceptions.contains(name)
            if registry.isInherited(first.modifier) != isInherited {
                wrong.append("\(name) \(isInherited ? "needs" : "does not need") `registerInheritedModifier`.")
            }
        }
        #expect(unknown.isEmpty, "`styles` has to say how a page writes \(unknown).")
        #expect(wrong.isEmpty, "\(wrong)")
        await page.close()
    }

    /// The modifier with each argument that it takes, or `nil` if it is not for every view.
    private static func modifiers(named name: String, in registry: FyreElementRegistry) -> [AnyRuntimeViewModifier]? {
        var found: [AnyRuntimeViewModifier] = []
        for style in styles.filter({ $0.hasPrefix("\(name)(") }) + arguments.map({ name + $0 }) {
            guard let call = ModifierSyntaxParser.parseChains(from: style, maxModifiers: 1).calls.first else { continue }
            let result = registry.resolveViewModifierWithDiagnostic(named: name, syntax: call)
            if result.modifier == nil, result.lastError == nil { return nil }
            result.modifier.map { found.append($0) }
        }
        return found
    }

    /// What many modifiers take.
    private static let arguments = [
        "()", "(true)", "(2)", "('a')", "(a)", "(.red)", "(:slot)", "(content: :slot)", "(perform: a)", "(action: a)",
        "(id: 'a', in: b)", "(isPresented: attr(on), content: :slot)", "(edge: .top, content: :slot)", "(.automatic)", "(.hidden)",
        "(.top)", "(.leading)", "(.center)", "(.horizontal)", "(.circle)", "(.large)", "(.high)", "(.disabled)", "(.enabled)",
        "(.dark)", "(.plain)", "(.inline)", "(.fill)", "(.hidden, for: .automatic)", "(.red, for: .automatic)",
        "(.dark, for: .automatic)", "(.automatic, for: .automatic)",
    ]

    /// The styles of all others.
    private static let styles = [
        "accessibility(label: 'a')", "accessibilityAddTraits(.isButton)", "accessibilityChildren(children: :slot)",
        "accessibilityDefaultFocus(attr(text), 'a')", "accessibilityDragPoint(.top, description: 'a')",
        "accessibilityDropPoint(.top, description: 'a')", "accessibilityFocused(attr(on))", "accessibilityHeading(.h1)",
        "accessibilityInputLabels(['a'])", "accessibilityLabeledPair(role: .label, id: 'a', in: b)",
        "accessibilityQuickAction(style: .outline, content: :slot)", "accessibilityRemoveTraits(.isButton)",
        "accessibilityRepresentation(representation: :slot)", "accessibilityRotor('a', entries: 'b')",
        "alert('a', isPresented: attr(on), actions: :slot)", "alignmentGuide(.leading, computeValue: 2)",
        "aspectRatio(contentMode: .fit)", "aspectRatio3D(contentMode: .fit)", "assistiveAccessNavigationIcon(systemImage: 'star')",
        "autocapitalization(.words)", "badgeProminence(.increased)", "blendMode(.multiply)", "blur(radius: 2)",
        "breakthroughEffect(.subtle)", "colorEffect(ShaderLibrary.a())",
        "confirmationDialog('a', isPresented: attr(on), actions: :slot)", "containerBackground(.red, for: .navigation)",
        "contentToolbar(for: .tabViewSidebar, content: :slot)", "contentTransition(.opacity)",
        "continuityDevicePicker(isPresented: attr(on))", "coordinateSpace(.scrollView)", "defaultFocus(attr(text), 'a')",
        "defersSystemGestures(on: .top)", "dialogSuppressionToggle(isSuppressed: attr(on))", "digitalCrownRotation(attr(number))",
        "disabledCustomizationBehavior(.resize)",
        "dismissalConfirmationDialog('a', shouldPresent: false, actions: :slot)",
        "distortionEffect(ShaderLibrary.a(), maxSampleOffset: CGSize(width: 2, height: 2))", "dragContainerSelection(['a'])",
        "dragPreviewsFormation(.pile)", "dropConfiguration(operation: .move)", "dropPreviewsFormation(.pile)",
        "environment(\\.colorScheme, .dark)", "exportsItemProviders([.plainText], onExport: 'a')",
        "fileDialogBrowserOptions(.includeHiddenFiles)", "fileExporter(isPresented: attr(on), item: 'a', onCompletion: b)",
        "fileImporter(isPresented: attr(on), allowedContentTypes: [.plainText], onCompletion: b)",
        "fileMover(isPresented: attr(on), onCompletion: b)", "findNavigator(isPresented: attr(on))", "focused(attr(on))",
        "font(.title)", "fontDesign(.serif)", "fontWeight(.heavy)", "fontWidth(.compressed)", "gesture(TapGesture())",
        "glassEffectID('a', in: b)", "glassEffectTransition(.identity)", "glassEffectUnion(id: 'a', namespace: b)",
        "handGestureShortcut(.primaryAction)", "handPointerBehavior(.drawing)", "headerProminence(.increased)",
        "highPriorityGesture(TapGesture())", "hueRotation(.degrees(2))", "importsItemProviders([.png], onImport: b)",
        "indexViewStyle(.page)", "keyboardType(.URL)", "keyframeAnimator(.jellyBounce, trigger: attr(number))",
        "layerEffect(ShaderLibrary.a(), maxSampleOffset: CGSize(width: 2, height: 2))", "layoutDirectionBehavior(.mirrors)",
        "lineHeight(.loose)", "manipulationGesture(updating: handle)", "materialActiveAppearance(.active)",
        "modifierKeyAlternate(.option, :slot)", "navigationBarItems(leading: :slot)",
        "navigationDestination(isPresented: attr(on), destination: :slot)", "navigationDocument(URL(string: 'https://a.example'))",
        "onChange(of: on, perform: a)", "onDrop(of: [.plainText], perform: a)", "onGeometryChange(for: .size, action: a)",
        "onInsert(of: [.plainText], perform: a)", "onPasteCommand(of: [.plainText], perform: a)",
        "ornament(attachmentAnchor: .scene(.bottom), ornament: :slot)", "pageCommand(value: attr(number), in: 0...9)",
        "perspectiveRotationEffect(.degrees(2), axis: (0, 1, 0))", "phaseAnimator(.pulse)",
        "photosPicker(isPresented: attr(on), selection: attr(text))", "photosPickerAspectRatio(PHPickerAspectRatio(1.5))",
        "photosPickerButtonType(primary: .done, secondary: .back)", "photosPickerDisabledCapabilities([.search])",
        "photosPickerMetadataOptions(.removeLocation)", "pointerStyle(.default)", "prefersDefaultFocus(in: b)",
        "presentationBreakthroughEffect(.prominent)", "projectionEffect(.identity)", "realityViewCameraControls(.orbit)",
        "realityViewLayoutBehavior(.fixedSize)", "redacted(reason: .placeholder)", "rotation3DEffect(.degrees(2), axis: (1, 0, 0))",
        "rotation3DLayout(.degrees(2), axis: .y)", "rotationEffect(.degrees(2))", "scrollEdgeEffectStyle(.hard, for: .all)",
        "scrollIndicatorsFlash(onAppear: true)", "scrollInputBehavior(.disabled, for: .handGestureShortcut)",
        "scrollInputBehavior(.enabled, for: .look)", "scrollPosition(id: attr(text))", "scrollTargetBehavior(.paging)",
        "search(text: attr(text))", "searchable(text: attr(text))", "searchFocused(attr(on))",
        "searchScopes(attr(text), scopes: :slot)", "searchSelection(attr(list))", "sensoryFeedback(.success, trigger: on)",
        "shadow(radius: 2)", "signInWithAppleButtonStyle(.white)", "simultaneousGesture(TapGesture())", "statusBar(hidden: true)",
        "submitLabel(.send)", "supportedVolumeViewpoints(.all)", "symbolEffect(.pulse)",
        "textInputFormattingControlVisibility(.hidden, for: .all)", "textScale(.secondary)", "touchBarItemPresence(.default('a'))",
        "transform3DEffect(.identity)", "transformEffect(.identity)", "transition(.opacity)", "truncationMode(.head)",
        "writingDirection(strategy: .layoutBased)",
    ]

    // MARK: - The page

    /// An element that no window shows.
    @MainActor
    private final class Page {
        let engine = FyreEngine(host: ProgrammaticMockHost())
        private let session: FyreTabSession
        private let node: FyreNode

        init() async throws {
            session = try await engine.openTab()
            var nextID: FyreNodeID = 1
            node = FyreNode(subtree: try LocalVMLParser.parse(
                #"<VStack on="false" number="5" text="a" list="[]"><Text template="slot">Slot</Text></VStack>"#,
                manifest: .standard, startingNodeID: &nextID
            ))
        }

        /// The names of all values that are in the environment inside of `modifier`, without those of the client. It is empty if the
        /// modifier does not show what is inside.
        func environment(inside modifier: AnyRuntimeViewModifier?) -> [String] {
            var names: [String] = []
            let view = Names { names = $0 }
                .modifier(ModifierCollection(modifiers: modifier.map { [$0] } ?? []))
                .environment(node)
                .fyreSessionEnvironment(session)
            ImageRenderer(content: view).render { _, _ in }
            return names
        }

        private struct Names: View {
            let report: ([String]) -> Void
            @Environment(\.self) private var values

            var body: some View {
                // As a text, the environment is a list of them all, with `(FontKey "…")` or, on older systems, with
                // `EnvironmentPropertyKey<FontKey> = …`.
                let names = "\(values)".matches(of: /\([A-Za-z_.]+ "|EnvironmentPropertyKey<.+?>/).map { String($0.output) }
                let _ = report(names.filter { !$0.contains("Key_fyre") })
                SwiftUI.Color.clear
            }
        }

        func close() async { await engine.shutdown() }
    }
}
