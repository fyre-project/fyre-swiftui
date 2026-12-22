import SwiftUI

/// Where a sheet is on a wide screen: `style="presentationPlacement(.trailing)"` on what the sheet shows.
/// `.leading`, `.center` and `.trailing` are only on iOS.
@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
public enum PresentationPlacementModifier: @unchecked Sendable {
    case presentationPlacement(PresentationPlacement)
}

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension PresentationPlacementModifier: RuntimeViewModifier {
    public static var baseName: String { "presentationPlacement" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PresentationPlacementModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .presentationPlacement(try syntax.parseUnlabeledArgument(at: 0, name: "placement", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .presentationPlacement(let value):
            content.presentationPlacement(value)
        }
    }
}
