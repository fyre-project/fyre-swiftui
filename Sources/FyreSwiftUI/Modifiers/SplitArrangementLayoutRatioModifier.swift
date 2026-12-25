import SwiftUI

#if canImport(SwiftUI, _version: 8.1)
/// How much of a split arrangement a part takes: `style="splitArrangementLayoutRatio(0.3)"`, or for each direction,
/// `splitArrangementLayoutRatio(idealHorizontal: 0.3, idealVertical: 0.5)`, with `min` and `max` in the same way.
@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
public enum SplitArrangementLayoutRatioModifier: Sendable {
    case splitArrangementLayoutRatio(CGFloat?)
    case splitArrangementLayoutRatios(
        minHorizontal: CGFloat?, idealHorizontal: CGFloat?, maxHorizontal: CGFloat?,
        minVertical: CGFloat?, idealVertical: CGFloat?, maxVertical: CGFloat?
    )
}

@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
extension SplitArrangementLayoutRatioModifier: RuntimeViewModifier {
    public static var baseName: String { "splitArrangementLayoutRatio" }

    public init(syntax: ModifierCall) throws {
        let modifier = "SplitArrangementLayoutRatioModifier"
        if syntax.unlabeledArgument(at: 0) != nil {
            try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
            let ratio: CGFloat? = try syntax.parseOptionalUnlabeledArgument(at: 0, name: "ratio", modifier: modifier)
            self = .splitArrangementLayoutRatio(FrameModifier.sanitizeFixedDimension(ratio))
            return
        }
        try syntax.validateArguments(
            allowedLabels: [
                "minHorizontal", "idealHorizontal", "maxHorizontal", "minVertical", "idealVertical", "maxVertical",
            ],
            modifier: modifier
        )
        func value(_ name: String) throws -> CGFloat? {
            try syntax.parseOptionalArgument(named: name, modifier: modifier)
        }
        let horizontal = FrameModifier.sanitizeFlexibleAxis(
            min: try value("minHorizontal"), ideal: try value("idealHorizontal"), max: try value("maxHorizontal")
        )
        let vertical = FrameModifier.sanitizeFlexibleAxis(
            min: try value("minVertical"), ideal: try value("idealVertical"), max: try value("maxVertical")
        )
        self = .splitArrangementLayoutRatios(
            minHorizontal: horizontal.min, idealHorizontal: horizontal.ideal, maxHorizontal: horizontal.max,
            minVertical: vertical.min, idealVertical: vertical.ideal, maxVertical: vertical.max
        )
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        switch self {
        case .splitArrangementLayoutRatio(let ratio):
            content.splitArrangementLayoutRatio(ratio)
        case let .splitArrangementLayoutRatios(
            minHorizontal, idealHorizontal, maxHorizontal, minVertical, idealVertical, maxVertical
        ):
            content.splitArrangementLayoutRatio(
                minHorizontal: minHorizontal, idealHorizontal: idealHorizontal, maxHorizontal: maxHorizontal,
                minVertical: minVertical, idealVertical: idealVertical, maxVertical: maxVertical
            )
        }
    }
}
#endif
