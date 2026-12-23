import SwiftUI

#if os(visionOS)
import AVKit

/// Marks the view that a capture of the camera belongs to: `cameraAnchor()` or `cameraAnchor(isActive: false)`.
public enum CameraAnchorModifier: Sendable {
    case cameraAnchor(isActive: Bool)
}

extension CameraAnchorModifier: RuntimeViewModifier {
    public static var baseName: String { "cameraAnchor" }

    public init(syntax: ModifierCall) throws {
        let modifier = "CameraAnchorModifier"
        try syntax.validateArguments(allowedLabels: ["isActive"], maxUnlabeled: 0, modifier: modifier)
        self = .cameraAnchor(
            isActive: try syntax.parseDefaultArgument(named: "isActive", default: true, modifier: modifier)
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .cameraAnchor(let isActive):
            content.cameraAnchor(isActive: isActive)
        }
    }
}
#endif
