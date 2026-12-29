import Foundation
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
@testable import FyreShowcaseKit
import FyreTestSupport

@Suite("Device Native Showcase Smoke Tests", .oneAtATime)
@MainActor
struct DeviceNativeShowcaseTests {
    @Test("ShowcaseController reloads Slate cleanly on runtime FyreClientProfile colorScheme and target changes with zero diagnostics")
    func reloadsSlateOnProfileChange() async throws {
        // 1. Light <-> Dark runtime profile flip reloads /on-set cleanly with updated Accept telemetry.
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: "/on-set"), initialTheme: .editorial)
        await controller.ensureStartedAndOpenActive()

        let session = try #require(controller.activeSession)
        let initialRoot = try #require(session.store.root)
        #expect(session.debugDiagnostics.isEmpty)

        var flippedScheme = session.clientProfile
        flippedScheme.colorScheme = (flippedScheme.colorScheme == .dark) ? .light : .dark
        controller.engine.setClientProfile(flippedScheme)

        #expect(await waitUntil {
            session.store.root != nil
                && session.store.root !== initialRoot
                && controller.displayedVMLSource.contains("color-scheme=\(flippedScheme.colorScheme.rawValue)")
        })
        #expect(session.debugDiagnostics.isEmpty)

        await controller.shutdown()

        // 2. Runtime target change on / swaps the 6-OS adaptive shell (macOS split view -> iOS TabView) with zero diagnostics.
        let adaptiveController = ShowcaseController(initialURL: SlateCatalog.url(path: "/"), initialTheme: .editorial)
        adaptiveController.engine.setClientProfile(.currentSystemDefault(target: .macos))
        await adaptiveController.ensureStartedAndOpenActive()

        let adaptiveSession = try #require(adaptiveController.activeSession)
        let macRoot = try #require(adaptiveSession.store.root)
        #expect(macRoot.descendant(withID: "slate-split") != nil)
        #expect(adaptiveSession.debugDiagnostics.isEmpty)

        adaptiveController.engine.setClientProfile(.currentSystemDefault(target: .ios))
        #expect(await waitUntil {
            adaptiveSession.store.root != nil
                && adaptiveSession.store.root !== macRoot
                && adaptiveSession.store.root?.descendant(withID: "slate-tabs") != nil
        })
        #expect(adaptiveSession.debugDiagnostics.isEmpty)

        await adaptiveController.shutdown()
    }

    /// The engine also names the profile with which a tab opens. On a busy Mac, the showcase only hears of it when the page is
    /// there, and the user may have chosen something.
    @Test("The page does not come a second time for the profile that it has been made for")
    func keepsPageForSameProfile() async throws {
        // 1. Composer edits stay intact and the document root is never replaced when setClientProfile fires with the same profile
        //    or flips and returns before reloading.
        let composerController = ShowcaseController(initialURL: SlateCatalog.url(path: "/composer"), initialTheme: .editorial)
        composerController.engine.setClientProfile(.currentSystemDefault(target: .ios))
        await composerController.ensureStartedAndOpenActive()

        let session = try #require(composerController.activeSession)
        let page = try #require(session.store.root)
        let tintPicker = try #require(page.descendant(withID: "scene-tint"))
        let takesStepper = try #require(page.descendant(withID: "scene-takes"))

        // The showcase hears of both. When it looks, the tab has the first profile again.
        let profile = session.clientProfile
        var otherProfile = profile
        otherProfile.colorScheme = (profile.colorScheme == .dark) ? .light : .dark
        session.setClientProfile(profile)
        session.setClientProfile(otherProfile)
        session.setClientProfile(profile)

        session.editControl(tintPicker.id, state: .color(cssValue: "#FF2D55"))
        session.editControl(takesStepper.id, state: .numeric(value: 7, min: 1, max: 24, step: 1))

        let editsApplied = await waitUntil {
            session.store.root?.descendant(withID: "scene-tint")?.attributes["selection"] == "#FF2D55"
                && session.store.root?.descendant(withID: "scene-takes-label")?.textContent == "Takes Logged: 7"
        }
        #expect(editsApplied)
        #expect(session.store.root === page)
        #expect(session.debugDiagnostics.isEmpty)

        // A late duplicate host profile notification matching the rendered profile also keeps the root & edits intact.
        await composerController.host.setClientProfile(profile, tabID: session.id)
        await Task.yield()
        await Task.yield()
        #expect(session.store.root === page)
        #expect(session.store.root?.descendant(withID: "scene-tint")?.attributes["selection"] == "#FF2D55")
        #expect(session.store.root?.descendant(withID: "scene-takes-label")?.textContent == "Takes Logged: 7")

        await composerController.shutdown()

        // 2. Selecting a Production schedule row stays intact across same-profile and flip-and-return notifications.
        let productionController = ShowcaseController(initialURL: SlateCatalog.url(path: "/production"), initialTheme: .editorial)
        productionController.engine.setClientProfile(.currentSystemDefault(target: .macos))
        await productionController.ensureStartedAndOpenActive()

        let productionSession = try #require(productionController.activeSession)
        let scheduleTable = try #require(productionSession.store.root?.descendant(withID: "schedule-table"))
        productionSession.editControl(scheduleTable.id, state: .selection(values: ["SC-16A"]))

        let rowSelected = await waitUntil {
            productionSession.store.root?.descendant(withID: "schedule-selection-readout")?.textContent == "Selected: SC-16A"
        }
        #expect(rowSelected)

        let selectedPage = try #require(productionSession.store.root)
        let productionProfile = productionSession.clientProfile
        var flippedProductionProfile = productionProfile
        flippedProductionProfile.colorScheme = (productionProfile.colorScheme == .dark) ? .light : .dark

        productionSession.setClientProfile(flippedProductionProfile)
        productionSession.setClientProfile(productionProfile)
        await productionController.host.setClientProfile(productionProfile, tabID: productionSession.id)
        await Task.yield()
        await Task.yield()

        #expect(productionSession.store.root === selectedPage)
        #expect(productionSession.store.root?.descendant(withID: "schedule-selection-readout")?.textContent == "Selected: SC-16A")
        #expect(productionSession.debugDiagnostics.isEmpty)

        await productionController.shutdown()
    }
}
