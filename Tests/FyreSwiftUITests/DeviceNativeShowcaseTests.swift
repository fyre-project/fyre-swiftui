import Foundation
import SwiftUI
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
@testable import FyreShowcaseKit
import FyreTestSupport

@Suite("Device Native Accept Negotiation & Showcase Tests", .oneAtATime)
@MainActor
struct DeviceNativeShowcaseTests {
    @Test("Negotiates tailored VML for all 6 Apple device families and parses every XML document cleanly")
    func negotiatesTailoredVMLForAllSixTargets() async throws {
        let host = LocalVMLMockHost()
        try await host.start()
        let tabID = try await host.createTab(initialURL: nil, geometry: GeometrySnapshot())

        let expectations: [(target: FyreTargetPlatform, expectedTokens: [String])] = [
            (.visionos, ["<RealityView", "<Box", "<Sphere", "<Cylinder", "<Cone", "ornament(", "glassBackgroundEffect(", "spatial=window"]),
            (.macos, ["<HSplitView", "<VSplitView", "<PasteButton", "<Table", "keyboardShortcut(", "target=macos"]),
            (.ipados, ["<EditButton", "<MultiDatePicker", "<ColorPicker", "iPadOS Adaptive Canvas", "target=ipados"]),
            (.ios, ["<EditButton", "<MultiDatePicker", "<ColorPicker", "iOS Native Canvas", "target=ios"]),
            (.watchos, ["tabViewStyle(.verticalPage)", "digitalCrownRotation(attr(crownValue))", "<TextFieldLink", "target=watchos"]),
            (.tvos, ["focusSection()", "buttonStyle(.card)", "target=tvos"]),
        ]

        for entry in expectations {
            var profile = FyreClientProfile.currentSystemDefault(target: entry.target)
            if entry.target == .ios {
                profile.horizontalSizeClass = .compact
                profile.orientation = .portrait
            } else if entry.target == .ipados {
                profile.horizontalSizeClass = .regular
                profile.orientation = .landscape
            }
            let header = profile.acceptHeaderValue
            let parsed = try #require(FyreAcceptHeader.parse(header))
            #expect(parsed.profile.target == entry.target)

            let vml = ShowcaseFixtures.deviceNativeVML(acceptHeader: header, parsed: parsed)
            for token in entry.expectedTokens {
                #expect(vml.contains(token), "Expected \(entry.target.rawValue) VML to contain '\(token)'")
            }

            // Every negotiated document must be strictly valid XML for LocalVMLMockHost.
            let commit = try #require(host.loadVML(vml, into: tabID))
            #expect(!commit.ops.isEmpty)
        }

        // Also validate visionOS volumetric & immersive scene VML documents.
        let volProfile = FyreClientProfile.currentSystemDefault(target: .visionos, spatial: .volume)
        let volHeader = volProfile.acceptHeaderValue
        let volParsed = try #require(FyreAcceptHeader.parse(volHeader))
        let volVML = ShowcaseFixtures.visionVolumeVML(acceptHeader: volHeader, parsed: volParsed)
        #expect(volVML.contains("<RealityView"))
        #expect(volVML.contains("spatial=volume"))
        _ = try #require(host.loadVML(volVML, into: tabID))

        let immProfile = FyreClientProfile.currentSystemDefault(target: .visionos, spatial: .immersive)
        let immHeader = immProfile.acceptHeaderValue
        let immParsed = try #require(FyreAcceptHeader.parse(immHeader))
        let immVML = ShowcaseFixtures.visionImmersiveVML(acceptHeader: immHeader, parsed: immParsed)
        #expect(immVML.contains("<RealityView"))
        _ = try #require(host.loadVML(immVML, into: tabID))

        await host.shutdown()
    }

    @Test("ShowcaseController dynamically renegotiates /device-native on runtime color-scheme and orientation updates")
    func showcaseControllerRenegotiatesOnRuntimeProfileChanges() async throws {
        let controller = ShowcaseController(usesDiskCache: false)
        controller.selectedRoute = .deviceNative
        await controller.ensureStartedAndOpenActive()

        let session = try #require(controller.sessionsByRoute[.deviceNative])
        #expect(session.store.root != nil)
        #expect(session.debugDiagnostics.isEmpty, "Unexpected diagnostics: \(session.debugDiagnostics.map(\.message))")

        // Verify the mock host captured a real RFC 9110 Accept header for this tab.
        let initialHeader = try #require(controller.host.lastRequestAcceptHeader(for: session.id))
        #expect(initialHeader.hasPrefix("text/swiftui+vml; target="))

        // Simulate a runtime update (dark mode + portrait + increased contrast + custom locale/tz).
        var updated = session.clientProfile
        updated.colorScheme = (updated.colorScheme == .dark) ? .light : .dark
        updated.orientation = (updated.orientation == .portrait) ? .landscape : .portrait
        updated.contrast = .increased
        updated.locale = "fr-FR"
        updated.timeZone = "Europe/Paris"

        let initialSeq = session.store.lastSequence
        controller.engine.setClientProfile(updated)

        // Wait for async FIFO profile sync and renegotiated reload commit.
        #expect(await waitUntil { session.store.lastSequence > initialSeq } == true)
        let refreshedSource = controller.vmlSource(for: .deviceNative)
        #expect(refreshedSource.contains("color-scheme=\(updated.colorScheme.rawValue)"))
        #expect(refreshedSource.contains("orientation=\(updated.orientation.rawValue)"))
        #expect(refreshedSource.contains("contrast=increased"))
        #expect(refreshedSource.contains("locale=fr-FR"))
        #expect(refreshedSource.contains("tz=&quot;Europe/Paris&quot;"))
        #expect(session.clientProfile.acceptHeaderValue.contains(#"tz="Europe/Paris""#))
        #expect(session.debugDiagnostics.isEmpty)

        await controller.shutdown()
    }

    @Test("macOS Device Native interactions handle Cmd shortcuts, Table selection, and PasteButton custom events")
    func macOSDeviceNativeInteractions() async throws {
        let controller = ShowcaseController(usesDiskCache: false)
        controller.engine.setClientProfile(.currentSystemDefault(target: .macos))
        controller.selectedRoute = .deviceNative
        await controller.ensureStartedAndOpenActive()

        let session = try #require(controller.sessionsByRoute[.deviceNative])
        let root = try #require(session.store.root)

        func findNode(elementID: String, in node: FyreNode) -> FyreNode? {
            if node.explicitID == elementID || node.attributes["id"] == elementID {
                return node
            }
            for child in node.children {
                if let found = findNode(elementID: elementID, in: child) {
                    return found
                }
            }
            return nil
        }

        // Trigger Cmd+2 (Inspector mode button)
        let inspectorBtn = try #require(findNode(elementID: "btn-dn-mac-mode-inspector", in: root))
        let seqBefore = session.store.lastSequence
        session.activate(inspectorBtn.id)

        #expect(await waitUntil { session.store.lastSequence > seqBefore } == true)
        #expect(controller.vmlSource(for: .deviceNative).contains("Mode: Inspector"))

        // Trigger PasteButton custom event
        let refreshedRoot = try #require(session.store.root)
        let pasteNode = try #require(findNode(elementID: "dn-mac-paste", in: refreshedRoot))
        let seqBeforePaste = session.store.lastSequence
        session.dispatchCustomEvent(pasteNode.id, name: "paste", detail: ["text": ["Hello from Fyre Clipboard"]])

        #expect(await waitUntil { session.store.lastSequence > seqBeforePaste } == true)
        let postPasteRoot = try #require(session.store.root)
        let updatedStatus = try #require(findNode(elementID: "dn-mac-paste-status", in: postPasteRoot))
        let statusText = updatedStatus.children.filter { $0.kind == .text }.map(\.textValue).joined()
        #expect(statusText.contains("Hello from Fyre Clipboard"))

        await controller.shutdown()
    }

    /// The engine also names the profile with which a tab opens. On a busy Mac, the showcase only hears of it when the page is
    /// there, and the user may have chosen something.
    @Test("The page does not come a second time for the profile that it has been made for")
    func keepsPageForSameProfile() async throws {
        let controller = ShowcaseController(usesDiskCache: false)
        controller.engine.setClientProfile(.currentSystemDefault(target: .ios))
        controller.selectedRoute = .deviceNative
        await controller.ensureStartedAndOpenActive()
        let session = try #require(controller.sessionsByRoute[.deviceNative])
        let page = try #require(session.store.root)
        let picker = try #require(page.descendant(withID: "dn-ios-colorpicker"))

        // The showcase hears of both. When it looks, the tab has the first profile again.
        let profile = session.clientProfile
        var otherProfile = profile
        otherProfile.colorScheme = profile.colorScheme == .dark ? .light : .dark
        session.setClientProfile(otherProfile)
        session.setClientProfile(profile)
        session.editControl(picker.id, state: .color(cssValue: "#FF2D55"))

        let hasColor = await waitUntil {
            session.store.root?.descendant(withID: "dn-ios-card")?.style?.contains("tint(#FF2D55)") == true
        }
        #expect(hasColor)
        #expect(session.store.root === page)
        await controller.shutdown()
    }

    @Test("iOS Device Native ColorPicker applies incremental tint without resetting document, and EditButton List handles delete/move")
    func iOSDeviceNativeColorPickerIncrementalAndEditableList() async throws {
        let controller = ShowcaseController(usesDiskCache: false)
        var iosProfile = FyreClientProfile.currentSystemDefault(target: .ios)
        iosProfile.horizontalSizeClass = .compact
        iosProfile.orientation = .portrait
        controller.engine.setClientProfile(iosProfile)
        controller.selectedRoute = .deviceNative
        await controller.ensureStartedAndOpenActive()

        let session = try #require(controller.sessionsByRoute[.deviceNative])

        func findNode(elementID: String, in node: FyreNode?) -> FyreNode? {
            guard let node else { return nil }
            if node.explicitID == elementID || node.attributes["id"] == elementID {
                return node
            }
            for child in node.children {
                if let found = findNode(elementID: elementID, in: child) {
                    return found
                }
            }
            return nil
        }

        // Wait until the iOS negotiated document is mounted.
        #expect(await waitUntil { findNode(elementID: "dn-ios-colorpicker", in: session.store.root) != nil } == true)

        let initialRoot = try #require(session.store.root)
        let initialRootInstanceID = initialRoot.instanceID
        let pickerNode = try #require(findNode(elementID: "dn-ios-colorpicker", in: initialRoot))
        let editableSection = try #require(findNode(elementID: "dn-ios-editable-section", in: initialRoot))
        #expect(editableSection.style?.contains("onDelete(perform: delete)") == true)
        #expect(editableSection.style?.contains("onMove(perform: move)") == true)

        // 1. ColorPicker drag updates card tint & label incrementally WITHOUT replacing the root (no .resetDocument).
        session.editControl(pickerNode.id, state: .color(cssValue: "#FF2D55"))

        let tinted = await waitUntil {
            findNode(elementID: "dn-ios-card", in: session.store.root)?.style?.contains("tint(#FF2D55)") == true
        }
        #expect(tinted == true)

        let postColorRoot = try #require(session.store.root)
        #expect(postColorRoot.instanceID == initialRootInstanceID, "ColorPicker tick must NOT emit .resetDocument")
        let cardNode = try #require(findNode(elementID: "dn-ios-card", in: postColorRoot))
        #expect(cardNode.style?.contains("tint(#FF2D55)") == true)
        let headerNode = try #require(findNode(elementID: "dn-ios-card-header", in: postColorRoot))
        #expect(headerNode.style?.contains("foregroundStyle(#FF2D55)") == true)
        let labelNode = try #require(findNode(elementID: "dn-ios-colorpicker-label", in: postColorRoot))
        #expect(labelNode.textContent.contains("#FF2D55"))

        // 2. Editable List section handles `move` and `delete` custom events cleanly.
        session.dispatchCustomEvent(editableSection.id, name: "move", detail: ["fromOffsets": [0], "toOffset": 3])
        let moved = await waitUntil {
            findNode(elementID: "dn-ios-row-0", in: session.store.root)?.textContent.contains("ProMotion 120Hz Diffs") == true
        }
        #expect(moved == true)

        let refreshedSection = try #require(findNode(elementID: "dn-ios-editable-section", in: session.store.root))
        session.dispatchCustomEvent(refreshedSection.id, name: "delete", detail: ["indices": [0]])
        #expect(await waitUntil { controller.vmlSource(for: .deviceNative).contains("Capabilities (3)") } == true)
        #expect(session.debugDiagnostics.isEmpty)

        await controller.shutdown()
    }
}
