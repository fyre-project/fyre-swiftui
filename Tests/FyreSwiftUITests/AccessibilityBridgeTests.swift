import Foundation
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

@Suite("Accessibility Bridge", .oneAtATime)
struct AccessibilityBridgeTests {
    @Test("FyreAccessibilitySpec maps all ARIA roles, labels, hints, values, headings, hidden, and live regions")
    func parsesARIASpecAccurately() {
        #expect(FyreAccessibilitySpec.parse(from: [:]) == .empty)
        #expect(FyreAccessibilitySpec.parse(from: ["id": "foo", "style": "padding(8)"]) == .empty)

        let heading = FyreAccessibilitySpec.parse(from: [
            "role": "HEADING",
            "aria-level": "2",
            "aria-label": "Account Summary",
            "aria-description": "Displays current balances",
        ])
        #expect(heading.hasExplicitSemantics)
        #expect(heading.resolvedTraits.contains(.isHeader))
        #expect(heading.resolvedHeadingLevel == .h2)
        #expect(heading.label == "Account Summary")
        #expect(heading.hint == "Displays current balances")

        let checkbox = FyreAccessibilitySpec.parse(from: [
            "role": "checkbox",
            "aria-checked": "mixed",
            "aria-selected": "true",
            "aria-label": "Select all",
            "aria-hint": "Not an ARIA attribute",
        ])
        #expect(checkbox.toggleState == "mixed")
        #expect(checkbox.resolvedTraits.contains(.isSelected))
        #expect(checkbox.hint == nil)
        #expect(checkbox.childBehavior == .combine)

        let alert = FyreAccessibilitySpec.parse(from: ["role": "alert"])
        #expect(alert.livePoliteness == .assertive)

        let status = FyreAccessibilitySpec.parse(from: ["role": "status"])
        #expect(status.livePoliteness == .polite)

        let hidden = FyreAccessibilitySpec.parse(from: ["aria-hidden": "true"])
        #expect(hidden.hidden == true)

        let region = FyreAccessibilitySpec.parse(from: ["role": "navigation", "aria-label": "Main Menu"])
        #expect(region.childBehavior == .contain)
    }

    @Test("FyreNode separately tracks accessibilitySpec and flattens liveRegionAnnouncementText skipping aria-hidden")
    @MainActor
    func nodeTracksAccessibilitySpecAndLiveRegionText() {
        let hiddenChild = FyreNode(
            id: 3,
            kind: .element,
            tagName: "Text",
            attributes: ["aria-hidden": "true"],
            children: [FyreNode(id: 4, kind: .text, textValue: "Decorative")]
        )
        let visibleChild = FyreNode(
            id: 5,
            kind: .element,
            tagName: "Text",
            children: [FyreNode(id: 6, kind: .text, textValue: "3 items saved")]
        )
        let region = FyreNode(
            id: 2,
            kind: .element,
            tagName: "HStack",
            attributes: ["aria-live": "polite"],
            children: [hiddenChild, visibleChild]
        )

        #expect(region.accessibilitySpec.livePoliteness == .polite)
        #expect(region.liveRegionAnnouncementText == "3 items saved")

        region.setAttribute("aria-label", value: "Explicit status label")
        #expect(region.liveRegionAnnouncementText == "Explicit status label")

        region.removeAttribute("aria-label")
        region.setAttribute("aria-live", value: "assertive")
        #expect(region.accessibilitySpec.livePoliteness == .assertive)
        #expect(region.liveRegionAnnouncementText == "3 items saved")
    }

    @Test("FyreDynamicTypeScale covers all 12 DynamicTypeSize cases monotonically around .large == 1.0")
    func dynamicTypeScaleMonotonicMapping() {
        #expect(FyreDynamicTypeScale.scaleFactor(for: .large) == 1.0)
        let ordered: [DynamicTypeSize] = [
            .xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge,
            .accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5,
        ]
        let scales = ordered.map { FyreDynamicTypeScale.scaleFactor(for: $0) }
        for index in 1..<scales.count {
            #expect(scales[index] > scales[index - 1])
        }
        #expect(scales.first! > 0.7 && scales.first! < 1.0)
        #expect(scales.last! > 3.0)
    }

    #if os(macOS)
    /// Most texts have no layer for any of this around them. When one comes or goes, the page must not hear of that.
    @Test("A text appears once, also if it is disabled later, and a live region says the same only once")
    @MainActor
    func textKeepsItsView() async throws {
        @MainActor final class Heard {
            var appeared = 0
            var announced: [String] = []
        }
        struct Counted: ViewModifier {
            let heard: Heard
            func body(content: Content) -> some View { content.onAppear { heard.appeared += 1 } }
        }
        let heard = Heard()
        FyreAccessibilityAnnouncementDispatcher.onAnnounce = { text, _ in heard.announced.append(text) }
        defer { FyreAccessibilityAnnouncementDispatcher.onAnnounce = nil }
        let registry = FyreElementRegistry.standard()
        registry.registerViewModifier("counted") { _ in Counted(heard: heard) }
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<VStack><Text id='text' style='counted()'>One</Text><Text id='live' aria-live='polite'>Saved</Text></VStack>")
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 200))
        #expect(await waitUntil { session.hasRenderedBody && window.hasAppeared && heard.appeared == 1 && heard.announced == ["Saved"] })
        let nodes = try #require(session.store.root).nodesOfPage.values
        let text = try #require(nodes.first { $0.explicitID == "text" }), live = try #require(nodes.first { $0.explicitID == "live" })

        for isDisabled in [true, false] {
            host.emitOps(tabID: session.id, ops: [
                isDisabled ? .setAttribute(nodeID: text.id, name: "disabled", value: "") : .removeAttribute(nodeID: text.id, name: "disabled"),
                .setAttribute(nodeID: live.id, name: "aria-live", value: isDisabled ? "off" : "polite"),
            ])
            #expect(await waitUntil { text.isDisabled == isDisabled })
            // Only when SwiftUI has shown the change, the elements say where they are.
            await session.measurement.measure()
            window.layout()
            #expect(heard.appeared == 1, "disabled: \(isDisabled)")
            #expect(heard.announced == ["Saved"], "disabled: \(isDisabled)")
        }
        window.close()
        await engine.shutdown()
    }

    @Test("Live FyreView announces aria-live mutations, propagates Dynamic Type to CSS env, and tracks DOM focus")
    @MainActor
    func liveFyreViewAccessibilityIntegration() async throws {
        var announcements: [(text: String, politeness: FyreAriaLivePoliteness)] = []
        let previousHook = FyreAccessibilityAnnouncementDispatcher.onAnnounce
        FyreAccessibilityAnnouncementDispatcher.onAnnounce = { text, politeness in
            announcements.append((text, politeness))
        }
        defer {
            FyreAccessibilityAnnouncementDispatcher.onAnnounce = previousHook
        }

        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/a11y")!)

        let doc = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [
                FyreSubtreeNode(
                    id: 2,
                    kind: .element,
                    tagName: "VStack",
                    attributes: ["role": "main", "aria-label": "Checkout"],
                    children: [
                        FyreSubtreeNode(
                            id: 3,
                            kind: .element,
                            tagName: "Text",
                            attributes: ["role": "heading", "aria-level": "1"],
                            children: [FyreSubtreeNode(id: 4, kind: .text, textValue: "Order Review")]
                        ),
                        FyreSubtreeNode(
                            id: 5,
                            kind: .element,
                            tagName: "Text",
                            attributes: ["id": "live-status", "aria-live": "polite"],
                            children: [FyreSubtreeNode(id: 6, kind: .text, textValue: "Cart ready")]
                        ),
                        FyreSubtreeNode(
                            id: 7,
                            kind: .element,
                            tagName: "Button",
                            attributes: ["aria-label": "Place Order", "aria-description": "Charges your card"],
                            children: [FyreSubtreeNode(id: 8, kind: .text, textValue: "Submit")]
                        ),
                    ]
                ),
            ]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: doc)])

        let window = HostedWindow(
            FyreView(session: session)
                .environment(\.dynamicTypeSize, .accessibility2)
                .frame(width: 360, height: 280),
            size: CGSize(width: 360, height: 280)
        )
        defer { window.close() }

        // 1. Physical TRBL safe-area & keyboard CSSEnv propagates to host.cssEnv
        let envSynced = await waitUntil {
            guard let env = host.cssEnv(for: session.id) else { return false }
            return env.safeAreaTop >= 0
                && env.safeAreaRight >= 0
                && env.safeAreaBottom >= 0
                && env.safeAreaLeft >= 0
                && env.keyboardHeight >= 0
        }
        #expect(envSynced == true)

        // 2. Refresh rate reported dynamically (> 0)
        let viewportSynced = await waitUntil {
            (host.viewport(for: session.id)?.refreshRateHz ?? 0) >= 60
        }
        #expect(viewportSynced == true)

        // 3. Initial aria-live="polite" region announces on appear
        let initialAnnounced = await waitUntil {
            announcements.contains { $0.text == "Cart ready" && $0.politeness == .polite }
        }
        #expect(initialAnnounced == true)

        // 4. Updating live-region text triggers a new announcement
        host.emitOps(tabID: session.id, ops: [
            .setAttribute(nodeID: 5, name: "aria-live", value: "assertive"),
            .setText(nodeID: 6, text: "Payment succeeded"),
        ])
        let updatedAnnounced = await waitUntil {
            announcements.contains { $0.text == "Payment succeeded" && $0.politeness == .assertive }
        }
        #expect(updatedAnnounced == true)

        // 5. Programmatic DOM focus updates store.focusedNodeID cleanly with zero diagnostics
        host.emitOps(tabID: session.id, ops: [.setFocus(nodeID: 7)])
        let focusSynced = await waitUntil {
            session.store.focusedNodeID == 7
        }
        #expect(focusSynced == true)
        #expect(session.debugDiagnostics.isEmpty)

        await engine.shutdown()
    }
    #endif

    // VoiceOver does not run in a test, so SwiftUI never moves its focus here. This checks what goes to SwiftUI and what
    // comes back from it.
    @Test("A page moves VoiceOver with an attribute, and hears where the user moves it")
    @MainActor
    func voiceOverFocus() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .element, tagName: "Text", attributes: ["focus": "name"])),
        ])
        #expect(await waitUntil { session.store.root != nil })
        let node = try #require(session.store.root)

        let reference = NodeAttributeReference<String?>(attributeName: "focus")
        let focus = reference.focusBinding(equals: "error", node: node, session: session)
        #expect(focus.wrappedValue == nil)
        // The user leaves another element. This one has nothing to tell.
        focus.wrappedValue = nil
        focus.wrappedValue = "error"
        #expect(node.attributes["focus"] == "name")

        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: 1, name: "focus", value: "error")])
        #expect(await waitUntil { focus.wrappedValue == "error" })
        // VoiceOver has gone where the page wanted it. That is no news.
        focus.wrappedValue = "error"
        focus.wrappedValue = nil

        #expect(await waitUntil { host.recordedInputs.count == 2 })
        #expect(host.recordedInputs.map(\.event) == [#""error""#, "null"].map {
            .customEvent(nodeID: 1, name: "change", detailJSON: #"{"attribute":"focus","value":\#($0)}"#)
        })
        await engine.shutdown()
    }
}
