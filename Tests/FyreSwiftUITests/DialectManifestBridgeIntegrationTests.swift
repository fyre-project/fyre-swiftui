import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

@Suite("DialectManifest, Custom Form Inference & Calls From a Page", .oneAtATime)
struct DialectManifestBridgeIntegrationTests {
    @MainActor
    private static func findNode(withElementID elementID: String, in root: FyreNode?) -> FyreNode? {
        guard let root else { return nil }
        var stack: [FyreNode] = [root]
        while let node = stack.popLast() {
            if node.attributeValue(for: "id") == elementID {
                return node
            }
            for child in node.children.reversed() {
                stack.append(child)
            }
        }
        return nil
    }

    // MARK: - Arguments That Take the Name of an Attribute

    /// For every argument that takes the name of an attribute, a style that uses it.
    static let stylesWithAttributes = [
        "accessibilityDefaultFocus.0": "accessibilityDefaultFocus(attr(text), 'name')",
        "accessibilityFocused.0": "accessibilityFocused(attr(on))",
        "accessibilityQuickAction.isActive": "accessibilityQuickAction(style: .outline, isActive: attr(on), content: :slot)",
        "alert.isPresented": "alert('Title', isPresented: attr(on), actions: :slot)",
        "confirmationDialog.isPresented": "confirmationDialog('Title', isPresented: attr(on), actions: :slot)",
        "continuityDevicePicker.isPresented": "continuityDevicePicker(isPresented: attr(on))",
        "defaultFocus.0": "defaultFocus(attr(text), 'name')",
        "dialogSuppressionToggle.isSuppressed": "dialogSuppressionToggle(isSuppressed: attr(on))",
        "digitalCrownRotation.0": "digitalCrownRotation(attr(number))",
        "digitalCrownRotation.detent": "digitalCrownRotation(detent: attr(number), from: 0, through: 10, by: 1)",
        "fileExporter.isPresented": "fileExporter(isPresented: attr(on), item: 'a', onCompletion: 'saved')",
        "fileImporter.isPresented": "fileImporter(isPresented: attr(on), allowedContentTypes: [.plainText], onCompletion: 'picked')",
        "fileMover.isPresented": "fileMover(isPresented: attr(on), onCompletion: 'moved')",
        "findNavigator.isPresented": "findNavigator(isPresented: attr(on type(boolean), false))",
        "focused.0": "focused(attr(on))",
        "fullScreenCover.isPresented": "fullScreenCover(isPresented: attr(on), content: :slot)",
        "inspector.isPresented": "inspector(isPresented: attr(on), content: :slot)",
        "keyframeAnimator.trigger": "keyframeAnimator(.jellyBounce, trigger: attr(number))",
        "navigationDestination.isPresented": "navigationDestination(isPresented: attr(on), destination: :slot)",
        "navigationTitle.editing": "navigationTitle(editing: attr(text))",
        "onDrop.isTargeted": "onDrop(of: [.plainText], isTargeted: attr(on), perform: 'dropped')",
        "pageCommand.value": "pageCommand(value: attr(number), in: 0...9)",
        "phaseAnimator.trigger": "phaseAnimator(.float, trigger: attr(number))",
        "photosPicker.isPresented": "photosPicker(isPresented: attr(on), selection: attr(text))",
        "photosPicker.selection": "photosPicker(isPresented: attr(on), selection: attr(list))",
        "popover.isPresented": "popover(isPresented: attr(on), content: :slot)",
        "presentationDetents.selection": "presentationDetents([.medium, .large], selection: attr(text))",
        "scrollPosition.id": "scrollPosition(id: attr(text))",
        "search.text": "search(text: attr(text))",
        "searchFocused.0": "searchFocused(attr(on))",
        "searchScopes.0": "searchScopes(attr(text), scopes: :slot)",
        "searchSelection.0": "searchSelection(attr(list))",
        "searchable.isPresented": "searchable(text: attr(text), isPresented: attr(on))",
        "searchable.suggestedTokens": "searchable(text: attr(text), tokens: attr(list), suggestedTokens: attr(list), token: :slot)",
        "searchable.text": "searchable(text: attr(text))",
        "searchable.tokens": "searchable(text: attr(text), tokens: attr(list), token: :slot)",
        "sheet.isPresented": "sheet(isPresented: attr(on), content: :slot)",
        "symbolEffect.isActive": "symbolEffect(.bounce, isActive: attr(on))",
        "symbolEffect.value": "symbolEffect(.bounce, value: attr(number))",
        "tabViewCustomization.0": "tabViewCustomization(attr(text))",
    ]

    @Test("A modifier that reads an attribute by itself still gets its name, and every other one its value")
    @MainActor
    func argumentsThatTakeAName() async throws {
        let styles = Self.stylesWithAttributes
        let registry = FyreElementRegistry.standard()
        // Some of these modifiers only exist on other platforms.
        let references = styles.keys.sorted().filter { registry.hasAnyModifier(named: $0.components(separatedBy: ".")[0]) }
        #expect(registry.makeDialectManifest().attributeReferences == references)
        let host = LocalVMLMockHost()
        let elements = try references.map { reference in
            let style = try #require(styles[reference], "\(reference)")
            return #"<Text on="true" number="5" text="Ada" list="[]" style="\#(style); opacity(attr(number))"/>"#
        }
        host.registerRoute("/", vml: "<VStack>\(elements.joined())</VStack>")
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.store.root != nil })

        let parser = ModifierParser(registry: registry)
        let nodes = try #require(session.store.root?.children.first).children
        #expect(nodes.count == references.count)
        for (reference, node) in zip(references, nodes) {
            let statements = try #require(node.resolvedStyleStatements, "\(reference)")
            #expect(statements.count == 2 && statements[0].contains("attr("), "\(reference): \(statements)")
            #expect(statements.last == "opacity(5)", "\(reference)")
            let parsed = parser.parse(statements[0], resolvingAttributesOf: node)
            #expect(!parsed.hasIssues, "\(reference): \(parsed.issues)")
        }
        await engine.shutdown()
    }

    /// The test above only knows the arguments that somebody has listed.
    @Test("Every modifier that reads an attribute by itself lists exactly the arguments that it reads")
    @MainActor
    func sourcesListTheirReferences() throws {
        let modifiers = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/FyreSwiftUI/Modifiers")
        let argument = /syntax\.(?:argument\(named: "(\w+)"\)|unlabeledArgument\(at: (\d+)\))/
        let variable = /let (\w+) = syntax\.(?:argument\(named: "(\w+)"\)|unlabeledArgument\(at: (\d+)\))/
        let read = /NodeAttributeReference<.+?>\(syntax: (\$0|\w+)\.expression\)|case \.attr\(.+\) = (\w+)\.expression/
        let list = /static var attributeReferences: \[String\] \{ \[(.+)\] \}/
        var count = 0
        for file in try FileManager.default.contentsOfDirectory(at: modifiers, includingPropertiesForKeys: nil)
        where file.lastPathComponent.hasSuffix("Modifier.swift") && file.lastPathComponent != "RuntimeViewModifier.swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            let names = source.matches(of: variable).map { (String($0.1), String($0.2 ?? $0.3 ?? "")) }
            let labels = Dictionary(names) { first, _ in first }
            let arguments = try source.matches(of: read).map { match in
                let name = String(match.1 ?? match.2 ?? "")
                // A closure reads the argument that it was called on.
                let last = source[..<match.range.lowerBound].matches(of: argument).last
                let label = name == "$0" ? last.map { String($0.1 ?? $0.2 ?? "") } : labels[name]
                return try #require(label, "\(file.lastPathComponent): \(match.0)")
            }
            let listed = source.firstMatch(of: list)?.1.matches(of: /\w+/).map { String($0.0) } ?? []
            #expect(Set(arguments) == Set(listed), "\(file.lastPathComponent)")
            count += listed.isEmpty ? 0 : 1
        }
        #expect(count >= 27)
    }

    @Test("A modifier of the app can read an attribute by itself, too", arguments: [false, true])
    @MainActor
    func appModifierTakesAName(isInStylesheet: Bool) async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerViewModifier(AppModifier.self)
        #expect(registry.makeDialectManifest().attributeReferences.contains("appModifier.isOn"))
        let host = LocalVMLMockHost()
        let style = "appModifier(isOn: attr(on, false), size: attr(size))"
        let page = isInStylesheet
            ? #"<vml><head><style type="text/swiftui+vss">Text { \#(style); }</style></head><body><Text on="1" size="5"/></body></vml>"#
            : #"<vml><body><Text on="1" size="5" style="\#(style)"/></body></vml>"#
        host.registerRoute("/", vml: page)
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.store.root != nil })
        var node = try #require(session.store.root)
        while node.tagName != "Text", let next = node.children.last { node = next }
        #expect(node.resolvedStyleStatements == ["appModifier(isOn: attr(on, false), size: 5)"])
        await engine.shutdown()
    }

    private struct AppModifier: RuntimeViewModifier {
        nonisolated static var baseName: String { "appModifier" }
        nonisolated static var attributeReferences: [String] { ["isOn"] }

        nonisolated init(syntax: ModifierCall) throws {}

        func body(content: Content) -> some View { content }
    }

    // MARK: - Registry Descriptor & DialectManifest Completeness

    #if !os(tvOS)
    @Test("FyreElementRegistry.standard().makeDialectManifest() captures all built-in elements, rich descriptors, modifiers, functions, and capabilities")
    @MainActor
    func standardRegistryManifestCompleteness() throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView(
            "StarRating",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["value", "min", "max", "step"],
                formRole: .control,
                controlStateSchema: .numeric,
                defaultAriaRole: "slider",
                templateSlots: ["star"],
                jsProperties: ["value"],
                jsMethods: ["reset"],
                dispatchedEvents: ["input", "change"]
            )
        ) { _ in SwiftUI.EmptyView() }
        registry.registerFunction("scrollToSection") { _ in }
        registry.registerCapability(
            FyreClipboardProvider(read: { "ok" }, write: { _ in true })
        )

        let manifest = registry.makeDialectManifest(dialect: "swiftui")
        #expect(manifest.dialect == "swiftui")
        #expect(manifest.contentType == "text/swiftui+vml")
        #expect(manifest.vssMediaType == "text/swiftui+vss")
        #expect(manifest.elements.count == registry.registeredViewCount)
        #expect(manifest.elements.count >= 69)
        #expect(manifest.modifiers.count == registry.registeredModifierNames.count)
        #expect(manifest.modifiers.count >= 300)
        #expect(manifest.modifiers.contains("fileExporter"))
        #expect(manifest.nativeFunctions == ["scrollToSection"])
        // An iPad and a Vision Pro cannot do it.
        let haptics = FyreHapticsProvider().isAvailable ? [FyreCapabilityID.haptics] : []
        #expect(manifest.capabilityIDs == [FyreCapabilityID.clipboard, FyreCapabilityID.filePicker, FyreCapabilityID.files]
            + haptics + [FyreCapabilityID.share])

        let byTag = Dictionary(uniqueKeysWithValues: manifest.elements.map { ($0.tagName, $0) })

        // Descriptor observedAttributes match actual SwiftUI view attributes 1:1.
        #expect(byTag["TextField"]?.observedAttributes.contains("prompt") == true)
        #expect(byTag["TextField"]?.observedAttributes.contains("placeholder") == false)
        #expect(byTag["SecureField"]?.observedAttributes.contains("prompt") == true)
        #expect(byTag["SecureField"]?.observedAttributes.contains("placeholder") == false)
        #expect(byTag["GroupBox"]?.observedAttributes.contains("title") == true)
        #expect(byTag["GroupBox"]?.observedAttributes.contains("label") == false)
        #expect(byTag["RoundedRectangle"]?.observedAttributes.contains("cornerStyle") == true)
        #expect(byTag["RoundedRectangle"]?.observedAttributes.contains("style") == false)
        #expect(byTag["Capsule"]?.observedAttributes.contains("cornerStyle") == true)
        #expect(byTag["Capsule"]?.observedAttributes.contains("style") == false)
        #expect(byTag["List"]?.observedAttributes.contains("selectionMode") == true)
        #expect(byTag["List"]?.observedAttributes.contains("allowsMultipleSelection") == true)
        #expect(byTag["List"]?.observedAttributes.contains("multiple") == false)
        #expect(byTag["Table"]?.observedAttributes.contains("selectionMode") == true)
        #expect(byTag["Table"]?.observedAttributes.contains("allowsMultipleSelection") == true)
        #expect(byTag["FontFace"]?.observedAttributes.contains("fontStyle") == true)
        #expect(byTag["FontFace"]?.observedAttributes.contains("style") == false)

        // The controls that a form sends say what kind of value they have.
        #expect(byTag["TextField"]?.formRole == .control)
        #expect(byTag["TextField"]?.controlStateSchema == .text)
        #expect(byTag["SecureField"]?.formRole == .control)
        #expect(byTag["SecureField"]?.controlStateSchema == .text)
        #expect(byTag["TextEditor"]?.formRole == .control)
        #expect(byTag["TextEditor"]?.controlStateSchema == .text)
        #expect(byTag["Toggle"]?.formRole == .control)
        #expect(byTag["Toggle"]?.controlStateSchema == .checked)
        #expect(byTag["Picker"]?.formRole == .control)
        #expect(byTag["Picker"]?.controlStateSchema == .selection)
        #expect(byTag["Slider"]?.formRole == .control)
        #expect(byTag["Slider"]?.controlStateSchema == .numeric)
        #expect(byTag["Stepper"]?.formRole == .control)
        #expect(byTag["Stepper"]?.controlStateSchema == .numeric)
        #expect(byTag["DatePicker"]?.formRole == .control)
        #expect(byTag["DatePicker"]?.controlStateSchema == .date)
        #if os(iOS) || os(visionOS)
        #expect(byTag["MultiDatePicker"]?.formRole == .control)
        #expect(byTag["MultiDatePicker"]?.controlStateSchema == .multiDate)
        #endif
        #expect(byTag["ColorPicker"]?.formRole == .control)
        #expect(byTag["ColorPicker"]?.controlStateSchema == .color)

        // Built-in interactive, slot, and context-specific views carry rich metadata.
        #expect(byTag["Button"]?.defaultAriaRole == "button")
        #expect(byTag["Link"]?.defaultAriaRole == "link")
        #expect(byTag["AsyncImage"]?.templateSlots == ["phase.empty", "phase.success", "phase.failure"])
        #expect(byTag["AsyncImage"]?.contextSpecificModifiers == true)
        #expect(byTag["Text"]?.contextSpecificModifiers == true)
        #expect(byTag["Image"]?.contextSpecificModifiers == true)
        for tag in ["ScrollView", "List", "Table", "Form"] {
            #expect(byTag[tag]?.jsMethods == ["scrollTo", "scrollIntoView"])
            #expect(byTag[tag]?.jsProperties.contains("scrollTop") == true)
        }

        // Custom registered view carries full descriptor.
        let star = try #require(byTag["StarRating"])
        #expect(star.formRole == .control)
        #expect(star.controlStateSchema == .numeric)
        #expect(star.templateSlots == ["star"])
        #expect(star.jsMethods == ["reset"])
    }
    #endif

    // MARK: - FyreEngine.start() Manifest Sync & Custom Form Inference

    @Test("FyreEngine.start() publishes DialectManifest to crane-mock and drives manifest-based custom form control inference")
    @MainActor
    func enginePublishesManifestAndInfersCustomFormControlState() async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView(
            "StarRating",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["value", "min", "max", "step"],
                formRole: .control,
                controlStateSchema: .numeric,
                valueAttributes: ["value"],
                minAttributes: ["min"],
                maxAttributes: ["max"],
                stepAttributes: ["step"],
                defaultAriaRole: "slider"
            )
        ) { _ in SwiftUI.EmptyView() }

        let host = LocalVMLMockHost()
        host.registerRoute(
            "https://fyre.local/rating",
            vml: """
            <VStack>
              <Link href="https://fyre.dev">Docs</Link>
              <StarRating id="stars" value="4.5" min="0" max="5" step="0.5" />
            </VStack>
            """
        )

        let engine = FyreEngine(host: host, registry: registry)
        try await engine.start()

        let queried = try #require(await host.queryDialectManifest())
        #expect(queried == registry.makeDialectManifest())
        #expect(queried.elements.contains { $0.tagName == "Link" })
        #expect(queried.elements.contains { $0.tagName == "StarRating" && $0.formRole == .control && $0.controlStateSchema == .numeric })

        let session = try await engine.openTab(url: URL(string: "https://fyre.local/rating")!)
        #expect(await waitUntil { session.store.root != nil } == true)

        let starsNode = try #require(Self.findNode(withElementID: "stars", in: session.store.root))
        #expect(starsNode.tagName == "StarRating")
        #expect(starsNode.controlState == .numeric(value: 4.5, min: 0.0, max: 5.0, step: 0.5))

        await engine.closeTab(session)
        await engine.shutdown()
    }

    // MARK: - Calls From a Page

    @Test("A page can call the capabilities and the native functions of the app")
    @MainActor
    func callsFromAPage() async throws {
        let clipboardStore = Mutex<String?>("initial-pasteboard")
        let hapticCalls = Mutex<[FyreHapticKind]>([])

        let registry = FyreElementRegistry.standard()
        registry.registerCapability(
            FyreClipboardProvider(
                read: { clipboardStore.withLock { $0 } },
                write: { newValue in
                    clipboardStore.withLock { $0 = newValue }
                    return true
                }
            )
        )
        registry.registerCapability(
            FyreHapticsProvider(perform: { kind in
                hapticCalls.withLock { $0.append(kind) }
            })
        )
        registry.registerFunction("measureNode") { call in
            [call.element?.tagName, call.element?.attributeValue(for: "id"), call.argumentJSON]
        }

        let host = LocalVMLMockHost()
        host.registerRoute(
            "https://app.example/bridge",
            vml: """
            <VStack id="root-stack">
              <Text id="headline">Bridge Ready</Text>
            </VStack>
            """
        )

        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://app.example/bridge")!)
        #expect(await waitUntil { Self.findNode(withElementID: "headline", in: session.store.root) != nil } == true)

        let page = CallingPage(host: host, tabID: session.id)
        #expect(await page.call("fyre.clipboard", "read") == .value(json: #"{"text":"initial-pasteboard"}"#))
        #expect(await page.call("fyre.clipboard", "write", #"{"text":"copied-from-js"}"#) == .value(json: #"{"ok":true}"#))
        #expect(await page.call("fyre.clipboard", "read") == .value(json: #"{"text":"copied-from-js"}"#))

        #expect(await page.call("fyre.haptics", "trigger", #"{"style":"success"}"#) == .value(json: #"{"ok":true}"#))
        #expect(hapticCalls.withLock { $0 } == [.success])

        let headlineNode = try #require(Self.findNode(withElementID: "headline", in: session.store.root))
        #expect(await page.call("measureNode", "", "2", nodeID: headlineNode.id) == .value(json: #"["Text","headline","2"]"#))

        await engine.closeTab(session)
        await engine.shutdown()
    }

    @Test("FyreEngine with a manifest and answered calls leaves zero retained objects after shutdown")
    @MainActor
    func zeroLeaksAfterCalls() async throws {
        weak var weakEngine: FyreEngine?
        weak var weakSession: FyreTabSession?

        do {
            let registry = FyreElementRegistry.standard()
            registry.registerCapability(FyreClipboardProvider(read: { "x" }, write: { _ in true }))
            registry.registerFunction("ping") { _ in }

            let host = LocalVMLMockHost()
            host.registerRoute("https://app.example/leak", vml: "<Text id=\"t\">Hi</Text>")

            let engine = FyreEngine(host: host, registry: registry)
            weakEngine = engine
            let session = try await engine.openTab(url: URL(string: "https://app.example/leak")!)
            weakSession = session
            #expect(await waitUntil { Self.findNode(withElementID: "t", in: session.store.root) != nil } == true)

            let page = CallingPage(host: host, tabID: session.id)
            #expect(await page.call("fyre.clipboard", "read") == .value(json: #"{"text":"x"}"#))
            #expect(await page.call("ping") == .value(json: "null"))

            await engine.closeTab(session)
            await engine.shutdown()
        }

        #expect(await waitUntil { weakSession == nil && weakEngine == nil } == true)
        #expect(weakSession == nil)
        #expect(weakEngine == nil)
    }
}
