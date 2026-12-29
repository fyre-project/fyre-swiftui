import Foundation
import Testing
import FyreBridge
@testable import FyreSwiftUI
@testable import FyreShowcaseKit
import FyreTestSupport

@Suite("Device Native Showcase Smoke Tests", .oneAtATime)
@MainActor
struct DeviceNativeShowcaseTests {
    @Test("ShowcaseController reloads /device-native cleanly on runtime profile change")
    func reloadsDeviceNativeOnProfileChange() async throws {
        let controller = ShowcaseController()
        controller.selectedRoute = .deviceNative
        await controller.ensureStartedAndOpenActive()

        let session = try #require(controller.sessionsByRoute[.deviceNative])
        #expect(session.store.root != nil)
        #expect(session.debugDiagnostics.isEmpty)

        var updated = session.clientProfile
        updated.colorScheme = (updated.colorScheme == .dark) ? .light : .dark

        controller.engine.setClientProfile(updated)

        #expect(await waitUntil {
            controller.vmlSource(for: .deviceNative).contains("color-scheme=\(updated.colorScheme.rawValue)")
        })
        #expect(session.debugDiagnostics.isEmpty)

        await controller.shutdown()
    }

    /// The engine also names the profile with which a tab opens. On a busy Mac, the showcase only hears of it when the page is
    /// there, and the user may have chosen something.
    @Test("The page does not come a second time for the profile that it has been made for")
    func keepsPageForSameProfile() async throws {
        let controller = ShowcaseController()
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
}
