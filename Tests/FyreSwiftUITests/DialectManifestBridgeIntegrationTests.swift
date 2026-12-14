import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI

@Suite("DialectManifest, Custom Form Inference & JS->Native Bridge Integration Tests", .serialized)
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

    @MainActor
    private static func waitUntil(
        maxAttempts: Int = 200,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        if condition() { return true }
        for attempt in 0..<maxAttempts {
            await Task.yield()
            if condition() { return true }
            if attempt >= 10 {
                try? await Task.sleep(for: .milliseconds(5))
                if condition() { return true }
            }
        }
        return condition()
    }

    // MARK: - Registry Descriptor & DialectManifest Completeness

    @Test("FyreElementRegistry.standard().makeDialectManifest() captures all built-in elements, rich descriptors, modifiers, functions, and capabilities")
    @MainActor
    func standardRegistryManifestCompleteness() throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView(
            "StarRating",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["value", "min", "max", "step"],
                formAssociated: true,
                controlStateSchema: .numeric,
                defaultAriaRole: "slider",
                templateSlots: ["star"],
                jsProperties: ["value"],
                jsMethods: ["reset"],
                dispatchedEvents: ["input", "change"]
            )
        ) { _ in SwiftUI.EmptyView() }
        registry.registerFunction("scrollToSection") { _, _, _ in "{\"scrolled\":true}" }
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
        #expect(manifest.modifiers.count >= 390)
        #expect(!manifest.modifiers.contains("fileExporter"))
        #expect(manifest.nativeFunctions == ["scrollToSection"])
        #expect(manifest.capabilityIDs == [FyreCapabilityID.clipboard])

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

        // Built-in form-associated controls carry exact ControlStateSchema.
        #expect(byTag["TextField"]?.formAssociated == true)
        #expect(byTag["TextField"]?.controlStateSchema == .text)
        #expect(byTag["SecureField"]?.formAssociated == true)
        #expect(byTag["SecureField"]?.controlStateSchema == .text)
        #expect(byTag["TextEditor"]?.formAssociated == true)
        #expect(byTag["TextEditor"]?.controlStateSchema == .text)
        #expect(byTag["Toggle"]?.formAssociated == true)
        #expect(byTag["Toggle"]?.controlStateSchema == .checked)
        #expect(byTag["Picker"]?.formAssociated == true)
        #expect(byTag["Picker"]?.controlStateSchema == .selection)
        #expect(byTag["Slider"]?.formAssociated == true)
        #expect(byTag["Slider"]?.controlStateSchema == .numeric)
        #expect(byTag["Stepper"]?.formAssociated == true)
        #expect(byTag["Stepper"]?.controlStateSchema == .numeric)
        #expect(byTag["DatePicker"]?.formAssociated == true)
        #expect(byTag["DatePicker"]?.controlStateSchema == .date)
        #expect(byTag["MultiDatePicker"]?.formAssociated == true)
        #expect(byTag["MultiDatePicker"]?.controlStateSchema == .multiDate)
        #expect(byTag["ColorPicker"]?.formAssociated == true)
        #expect(byTag["ColorPicker"]?.controlStateSchema == .color)

        // Built-in interactive, slot, and context-specific views carry rich metadata.
        #expect(byTag["Button"]?.defaultAriaRole == "button")
        #expect(byTag["Link"]?.defaultAriaRole == "link")
        #expect(byTag["AsyncImage"]?.templateSlots == ["phase.empty", "phase.success", "phase.failure"])
        #expect(byTag["AsyncImage"]?.contextSpecificModifiers == true)
        #expect(byTag["Text"]?.contextSpecificModifiers == true)
        #expect(byTag["Image"]?.contextSpecificModifiers == true)
        #expect(byTag["ScrollView"]?.jsMethods.contains("scrollTo") == true)

        // Custom registered view carries full descriptor.
        let star = try #require(byTag["StarRating"])
        #expect(star.formAssociated == true)
        #expect(star.controlStateSchema == .numeric)
        #expect(star.templateSlots == ["star"])
        #expect(star.jsMethods == ["reset"])
    }

    // MARK: - FyreEngine.start() Manifest Sync & Custom Form Inference

    @Test("FyreEngine.start() publishes DialectManifest to crane-mock and drives manifest-based custom form control inference")
    @MainActor
    func enginePublishesManifestAndInfersCustomFormControlState() async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView(
            "StarRating",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["value", "min", "max", "step"],
                formAssociated: true,
                controlStateSchema: .numeric,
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
        #expect(queried.elements.contains { $0.tagName == "StarRating" && $0.formAssociated && $0.controlStateSchema == .numeric })

        let session = try await engine.openTab(url: URL(string: "https://fyre.local/rating")!)
        #expect(await Self.waitUntil { session.store.root != nil } == true)

        let starsNode = try #require(Self.findNode(withElementID: "stars", in: session.store.root))
        #expect(starsNode.tagName == "StarRating")
        #expect(starsNode.controlState == .numeric(value: 4.5, min: 0.0, max: 5.0, step: 0.5))

        await engine.closeTab(session)
        await engine.shutdown()
    }

    // MARK: - End-to-End JS->Native Capability & Native Function Round-Trips

    @Test("End-to-end invokeCapability (fyre.clipboard & fyre.haptics) and invokeNativeFunction dispatch through crane-mock without deadlock")
    @MainActor
    func endToEndCapabilityAndNativeFunctionRoundTrips() async throws {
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
        registry.registerFunction("measureNode") { session, node, argJSON in
            let tag = node.tagName
            let idAttr = node.attributeValue(for: "id") ?? ""
            let arg = argJSON ?? "null"
            return "{\"tab\":\(session.id),\"nodeID\":\(node.id),\"tag\":\"\(tag)\",\"id\":\"\(idAttr)\",\"arg\":\(arg)}"
        }

        let host = LocalVMLMockHost()
        host.registerRoute(
            "https://fyre.local/bridge",
            vml: """
            <VStack id="root-stack">
              <Text id="headline">Bridge Ready</Text>
            </VStack>
            """
        )

        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/bridge")!)
        #expect(await Self.waitUntil { Self.findNode(withElementID: "headline", in: session.store.root) != nil } == true)

        // 1. Read initial clipboard via crane-mock capability hook (called from @MainActor!).
        let initialReadData = try await host.invokeCapability(
            id: FyreCapabilityID.clipboard,
            method: "readText",
            payloadJSON: Data("{}".utf8)
        )
        let initialReadJSON = try #require(
            try JSONSerialization.jsonObject(with: initialReadData) as? [String: Any]
        )
        #expect(initialReadJSON["value"] as? String == "initial-pasteboard")

        // 2. Write clipboard via crane-mock capability hook, then read back.
        let writeData = try await host.invokeCapability(
            id: FyreCapabilityID.clipboard,
            method: "writeText",
            payloadJSON: Data("{\"text\":\"copied-from-js\"}".utf8)
        )
        let writeJSON = try #require(
            try JSONSerialization.jsonObject(with: writeData) as? [String: Any]
        )
        #expect(writeJSON["ok"] as? Bool == true)

        let secondReadData = try await host.invokeCapability(
            id: FyreCapabilityID.clipboard,
            method: "readString",
            payloadJSON: Data("{}".utf8)
        )
        let secondReadJSON = try #require(
            try JSONSerialization.jsonObject(with: secondReadData) as? [String: Any]
        )
        #expect(secondReadJSON["value"] as? String == "copied-from-js")

        // 3. Trigger haptics capability via crane-mock.
        let hapticData = try await host.invokeCapability(
            id: FyreCapabilityID.haptics,
            method: "trigger",
            payloadJSON: Data("{\"kind\":\"success\"}".utf8)
        )
        let hapticJSON = try #require(
            try JSONSerialization.jsonObject(with: hapticData) as? [String: Any]
        )
        #expect(hapticJSON["ok"] as? Bool == true)
        #expect(hapticCalls.withLock { $0 } == [.success])

        // 4. Invoke registered native function on live FyreNode through crane-mock.
        let headlineNode = try #require(Self.findNode(withElementID: "headline", in: session.store.root))
        let fnData = try await host.invokeNativeFunction(
            tabID: session.id,
            nodeID: headlineNode.id,
            name: "measureNode",
            argumentJSON: Data("{\"scale\":2}".utf8)
        )
        let fnJSON = try #require(
            try JSONSerialization.jsonObject(with: fnData) as? [String: Any]
        )
        #expect(fnJSON["tag"] as? String == "Text")
        #expect(fnJSON["id"] as? String == "headline")
        #expect((fnJSON["nodeID"] as? NSNumber)?.uint64Value == headlineNode.id)
        #expect((fnJSON["arg"] as? [String: Any])?["scale"] as? Int == 2)

        await engine.closeTab(session)
        await engine.shutdown()
    }

    @Test("FyreEngine with wired manifest, capability, and native function hooks leaves zero retained objects after shutdown")
    @MainActor
    func zeroLeaksWithHooksWired() async throws {
        weak var weakEngine: FyreEngine?
        weak var weakSession: FyreTabSession?

        do {
            let registry = FyreElementRegistry.standard()
            registry.registerCapability(FyreClipboardProvider(read: { "x" }, write: { _ in true }))
            registry.registerFunction("ping") { _, _, _ in "{\"pong\":true}" }

            let host = LocalVMLMockHost()
            host.registerRoute("https://fyre.local/leak", vml: "<Text id=\"t\">Hi</Text>")

            let engine = FyreEngine(host: host, registry: registry)
            weakEngine = engine
            let session = try await engine.openTab(url: URL(string: "https://fyre.local/leak")!)
            weakSession = session
            #expect(await Self.waitUntil { Self.findNode(withElementID: "t", in: session.store.root) != nil } == true)

            _ = try await host.invokeCapability(id: FyreCapabilityID.clipboard, method: "readText", payloadJSON: Data())
            let node = try #require(Self.findNode(withElementID: "t", in: session.store.root))
            _ = try await host.invokeNativeFunction(tabID: session.id, nodeID: node.id, name: "ping", argumentJSON: Data())

            await engine.closeTab(session)
            await engine.shutdown()
        }

        #expect(await Self.waitUntil { weakSession == nil && weakEngine == nil } == true)
        #expect(weakSession == nil)
        #expect(weakEngine == nil)
    }
}
