import SwiftUI

#if canImport(SwiftUI, _version: 8.1)
/// The size of a part of a split arrangement: `style="splitArrangementLayoutSize(idealWidth: 300)"`, with `minWidth`,
/// `maxWidth`, `minHeight`, `idealHeight` and `maxHeight` in the same way.
@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
public enum SplitArrangementLayoutSizeModifier: Sendable {
    case splitArrangementLayoutSize(
        minWidth: CGFloat?, idealWidth: CGFloat?, maxWidth: CGFloat?,
        minHeight: CGFloat?, idealHeight: CGFloat?, maxHeight: CGFloat?
    )
}

@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
extension SplitArrangementLayoutSizeModifier: RuntimeViewModifier {
    public static var baseName: String { "splitArrangementLayoutSize" }

    public init(syntax: ModifierCall) throws {
        let modifier = "SplitArrangementLayoutSizeModifier"
        try syntax.validateArguments(
            allowedLabels: ["minWidth", "idealWidth", "maxWidth", "minHeight", "idealHeight", "maxHeight"],
            modifier: modifier
        )
        func value(_ name: String) throws -> CGFloat? {
            try syntax.parseOptionalArgument(named: name, modifier: modifier)
        }
        let width = FrameModifier.sanitizeFlexibleAxis(
            min: try value("minWidth"), ideal: try value("idealWidth"), max: try value("maxWidth")
        )
        let height = FrameModifier.sanitizeFlexibleAxis(
            min: try value("minHeight"), ideal: try value("idealHeight"), max: try value("maxHeight")
        )
        self = .splitArrangementLayoutSize(
            minWidth: width.min, idealWidth: width.ideal, maxWidth: width.max,
            minHeight: height.min, idealHeight: height.ideal, maxHeight: height.max
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case let .splitArrangementLayoutSize(minWidth, idealWidth, maxWidth, minHeight, idealHeight, maxHeight):
            content.splitArrangementLayoutSize(
                minWidth: minWidth, idealWidth: idealWidth, maxWidth: maxWidth,
                minHeight: minHeight, idealHeight: idealHeight, maxHeight: maxHeight
            )
        }
    }
}
#endif
