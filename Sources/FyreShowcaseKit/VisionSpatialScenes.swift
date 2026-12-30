#if os(visionOS)
import Foundation
import Observation
import SwiftUI
import Synchronization
import FyreBridge
import FyreCraneMock
import FyreSwiftUI

/// Isolated controller backing a dedicated visionOS volumetric or immersive Slate stage scene,
/// demonstrating live `spatial=volume` / `spatial=immersive` RFC 9110 `Accept` negotiation.
@Observable
@MainActor
private final class VisionSpatialSceneController {
    let host: LocalVMLMockHost
    let engine: FyreEngine
    let initialURL: URL
    let spatialMode: FyreSpatialMode

    private final class StageStateBox: Sendable {
        private let lock: Mutex<SlateStageState>

        init(initialState: SlateStageState) {
            self.lock = Mutex(initialState)
        }

        func read() -> SlateStageState {
            lock.withLock { $0 }
        }

        func mutate(_ body: (inout SlateStageState) -> Void) {
            lock.withLock { body(&$0) }
        }
    }

    private final class ToggleImmersiveBox: Sendable {
        private let lock = Mutex<(@MainActor @Sendable () -> Void)?>(nil)

        func set(_ handler: (@MainActor @Sendable () -> Void)?) {
            lock.withLock { $0 = handler }
        }

        func invoke() {
            let handler = lock.withLock { $0 }
            guard let handler else { return }
            Task { @MainActor in
                handler()
            }
        }
    }

    @ObservationIgnored
    private let stageState: StageStateBox

    @ObservationIgnored
    private let toggleImmersiveBox = ToggleImmersiveBox()

    init(spatialMode: FyreSpatialMode) {
        self.spatialMode = spatialMode
        let localHost = LocalVMLMockHost()
        let url = (spatialMode == .volume)
            ? SlateCatalog.url(path: "/vision/volume")
            : SlateCatalog.url(path: "/vision/immersive")
        self.initialURL = url

        var initialStage = SlateStageState()
        initialStage.isImmersiveOpen = (spatialMode == .immersive)
        let stateBox = StageStateBox(initialState: initialStage)
        let immersiveBox = self.toggleImmersiveBox
        self.stageState = stateBox

        SlateStylesheets.registerRoutes(on: localHost)
        SlateAssets.registerRoutes(on: localHost) {
            var appState = SlateAppState()
            appState.stage = stateBox.read()
            return appState
        }

        localHost.registerDynamicRoute(url.path) { request in
            let snapshot = stateBox.read()
            return switch spatialMode {
            case .volume:
                .vml(ComposerAndOnSetPages.visionVolumePage(request: request, state: snapshot))
            case .immersive, .window:
                .vml(ComposerAndOnSetPages.visionImmersivePage(request: request, state: snapshot))
            }
        }

        localHost.onInput { host, tabID, event in
            guard case let .activate(nodeID) = event,
                  let root = host.currentRoot(for: tabID),
                  let tapped = SlateCatalog.findNode(withID: nodeID, in: root),
                  let elementID = tapped.attributes["id"] else {
                return
            }

            switch elementID {
            case "btn-stage-rotate":
                stateBox.mutate { $0.cameraAngleDegrees = ($0.cameraAngleDegrees + 45) % 360 }
                Task { await host.reload(tabID: tabID) }
            case "btn-stage-preset":
                stateBox.mutate { $0.presetIndex = ($0.presetIndex + 1) % 4 }
                Task { await host.reload(tabID: tabID) }
            case "btn-stage-toggle-immersive":
                immersiveBox.invoke()
            case "stage-rig-camera":
                stateBox.mutate { $0.selectedRig = "Camera Dolly A · 40mm Anamorphic" }
                Task { await host.reload(tabID: tabID) }
            case "stage-rig-light":
                stateBox.mutate { $0.selectedRig = "Skypanel S60 Key · 4200K" }
                Task { await host.reload(tabID: tabID) }
            case "stage-rig-mark-a":
                stateBox.mutate { $0.selectedRig = "Mark A · Maren Pier Entrance" }
                Task { await host.reload(tabID: tabID) }
            case "stage-rig-mark-b":
                stateBox.mutate { $0.selectedRig = "Mark B · Lantern Counter-Shot" }
                Task { await host.reload(tabID: tabID) }
            default:
                break
            }
        }

        self.host = localHost
        self.engine = FyreEngine(host: localHost, registry: .standard())
    }

    func setOnToggleImmersive(_ handler: (@MainActor @Sendable () -> Void)?) {
        toggleImmersiveBox.set(handler)
    }

    func setImmersiveOpen(_ isOpen: Bool) async {
        stageState.mutate { $0.isImmersiveOpen = isOpen }
        if let rootSession = engine.session(for: 1) {
            await host.reload(tabID: rootSession.id)
        }
    }
}

/// Interactive visionOS Volumetric Window (`WindowGroup(.volumetric)`) rendered purely from
/// VML negotiated with `Accept: text/swiftui+vml; target=visionos; ...; spatial=volume`.
@MainActor
public struct VisionVolumeShowcaseView: View {
    @State private var controller = VisionSpatialSceneController(spatialMode: .volume)
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @State private var isImmersiveOpen: Bool = false

    public init() {}

    public var body: some View {
        FyreView(url: controller.initialURL, engine: controller.engine)
            .environment(\.fyreSpatialMode, .volume)
            .task {
                controller.setOnToggleImmersive {
                    Task { @MainActor in
                        if isImmersiveOpen {
                            await dismissImmersiveSpace()
                            isImmersiveOpen = false
                            await controller.setImmersiveOpen(false)
                        } else if case .opened = await openImmersiveSpace(id: "fyre-immersive") {
                            isImmersiveOpen = true
                            await controller.setImmersiveOpen(true)
                        }
                    }
                }
            }
    }
}

/// Interactive visionOS `ImmersiveSpace` scene rendered purely from VML negotiated with
/// `Accept: text/swiftui+vml; target=visionos; ...; spatial=immersive`.
@MainActor
public struct VisionImmersiveShowcaseView: View {
    @State private var controller = VisionSpatialSceneController(spatialMode: .immersive)

    public init() {}

    public var body: some View {
        FyreView(url: controller.initialURL, engine: controller.engine)
            .environment(\.fyreSpatialMode, .immersive)
    }
}
#endif
