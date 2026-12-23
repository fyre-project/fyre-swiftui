import SwiftUI

#if os(iOS) || os(macOS)
import RealityKit

/// How the person can move the camera of a `<RealityView>`: `realityViewCameraControls(.orbit)`,
/// or `.pan`, `.tilt`, `.dolly` or `.none`.
public enum RealityViewCameraControlsModifier: Sendable {
    case realityViewCameraControls(CameraControls)
}

extension RealityViewCameraControlsModifier: RuntimeViewModifier {
    public static var baseName: String { "realityViewCameraControls" }

    public init(syntax: ModifierCall) throws {
        let modifier = "RealityViewCameraControlsModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .realityViewCameraControls(
            try syntax.parseUnlabeledArgument(at: 0, name: "controls", modifier: modifier)
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .realityViewCameraControls(let controls):
            content.realityViewCameraControls(controls)
        }
    }
}

extension CameraControls: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "CameraControls") {
        case "none": self = CameraControls.none
        case "orbit": self = .orbit
        case "pan": self = .pan
        case "tilt": self = .tilt
        case "dolly": self = .dolly
        default: return nil
        }
    }
}
#endif
