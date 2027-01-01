import Foundation
import Synchronization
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
    @Test(
        "The page does not come a second time for the profile that it has been made for",
        arguments: [("/on-set", .macos), ("/composer", .ios), ("/production", .macos)] as [(String, FyreTargetPlatform)]
    )
    func keepsPageForSameProfile(path: String, target: FyreTargetPlatform) async throws {
        let controller = ShowcaseController(initialURL: SlateCatalog.url(path: path), initialTheme: .editorial)
        controller.engine.setClientProfile(.currentSystemDefault(target: target))
        await controller.ensureStartedAndOpenActive()

        let session = try #require(controller.activeSession)
        var page = try #require(session.store.root)

        if path == "/composer" {
            let tintPicker = try #require(page.descendant(withID: "scene-tint"))
            let takesStepper = try #require(page.descendant(withID: "scene-takes"))
            session.editControl(tintPicker.id, state: .color(cssValue: "#FF2D55"))
            session.editControl(takesStepper.id, state: .numeric(value: 7, min: 1, max: 24, step: 1))
            #expect(await waitUntil {
                session.store.root?.descendant(withID: "scene-tint")?.attributes["selection"] == "#FF2D55"
                    && session.store.root?.descendant(withID: "scene-takes-label")?.textContent == "Takes Logged: 7"
            })
            #expect(session.store.root === page)
        } else if path == "/production" {
            let scheduleTable = try #require(page.descendant(withID: "schedule-table"))
            session.editControl(scheduleTable.id, state: .selection(values: ["SC-16A"]))
            #expect(await waitUntil {
                session.store.root?.descendant(withID: "schedule-selection-readout")?.textContent == "Selected: SC-16A"
            })
            page = try #require(session.store.root)
        }

        // From here on, record every profile delivered to the host and every reload the showcase asks for.
        let sessionID = session.id
        let delivered = Mutex<[FyreClientProfile]>([])
        controller.host.onClientProfileChanged { _, tabID, updated in
            if tabID == sessionID { delivered.withLock { $0.append(updated) } }
        }
        let requests = Mutex<[FyreTargetPlatform]>([])
        controller.host.registerDynamicRoute(path) { request in
            requests.withLock { $0.append(request.accept.profile.target) }
            return .vml("<Text>Next</Text>")
        }

        // Same-profile and flip-and-return notifications through the session and directly on the host must not reload.
        let profile = session.clientProfile
        var otherProfile = profile
        otherProfile.colorScheme = (profile.colorScheme == .dark) ? .light : .dark
        session.setClientProfile(profile)
        session.setClientProfile(otherProfile)
        session.setClientProfile(profile)
        #expect(await waitUntil { delivered.withLock(\.self) == [otherProfile, profile] })

        await controller.host.setClientProfile(otherProfile, tabID: session.id)
        await controller.host.setClientProfile(profile, tabID: session.id)

        #expect(session.store.root === page)
        if path == "/composer" {
            #expect(session.store.root?.descendant(withID: "scene-tint")?.attributes["selection"] == "#FF2D55")
            #expect(session.store.root?.descendant(withID: "scene-takes-label")?.textContent == "Takes Logged: 7")
        } else if path == "/production" {
            #expect(session.store.root?.descendant(withID: "schedule-selection-readout")?.textContent == "Selected: SC-16A")
        }

        // Drain the showcase's FIFO profile queue with two distinct target changes: each must trigger exactly one reload,
        // and nothing from the notifications above may have reloaded before them.
        let sentinels = [FyreTargetPlatform.ios, .macos, .tvos].filter { $0 != target }
        for sentinelTarget in sentinels {
            var prepared = profile
            prepared.target = sentinelTarget
            var sentinel = prepared
            sentinel.contrast = (profile.contrast == .increased) ? .standard : .increased
            // Put the new target in the host first so any queued notification reloads with the new target,
            // then send a distinct profile with the same target through the session so onClientProfileChanged fires.
            await controller.host.setClientProfile(prepared, tabID: session.id)
            session.setClientProfile(sentinel)
            #expect(await waitUntil {
                delivered.withLock(\.last) == sentinel && requests.withLock(\.last) == sentinelTarget
            })
        }

        #expect(requests.withLock(\.self) == sentinels)
        #expect(session.debugDiagnostics.isEmpty)
        await controller.shutdown()
    }
}
