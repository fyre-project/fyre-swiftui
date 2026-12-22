import SwiftUI

#if os(visionOS)
import Spatial

/// Keeps the proportions of a view in three dimensions: `aspectRatio3D(contentMode: .fit)`, or with
/// `Size3D(width: 2, height: 1, depth: 1)` before it.
@available(visionOS 26.0, *)
public enum AspectRatio3DModifier: Sendable {
    case aspectRatio3D(Size3D?, contentMode: ContentMode)
}

@available(visionOS 26.0, *)
extension AspectRatio3DModifier: RuntimeViewModifier {
    public static var baseName: String { "aspectRatio3D" }

    public init(syntax: ModifierCall) throws {
        let modifier = "AspectRatio3DModifier"
        try syntax.validateArguments(allowedLabels: ["contentMode"], maxUnlabeled: 1, modifier: modifier)
        let ratio: Size3D? = try syntax.parseOptionalUnlabeledArgument(at: 0, name: "aspectRatio", modifier: modifier)
        guard let contentMode: ContentMode = try syntax.parseOptionalArgument(named: "contentMode", modifier: modifier) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "contentMode")
        }
        self = .aspectRatio3D(ratio, contentMode: contentMode)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .aspectRatio3D(let ratio, let contentMode):
            content.aspectRatio3D(ratio, contentMode: contentMode)
        }
    }
}
#endif
