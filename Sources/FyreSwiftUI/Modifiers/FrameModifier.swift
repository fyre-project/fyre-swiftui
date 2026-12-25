import SwiftUI

/// SwiftUI's `frame`. On a Vision Pro, it also sizes a view in depth: `frame(depth: 20, alignment: .back)`.
public enum FrameModifier: @unchecked Sendable {
    #if os(visionOS)
    case depth(CGFloat?, alignment: DepthAlignment)
    case flexibleDepth(min: CGFloat?, ideal: CGFloat?, max: CGFloat?, alignment: DepthAlignment)
    #endif
    case frameWithCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalSwiftUICoreAlignment(width: CoreFoundation.CGFloat?, height: CoreFoundation.CGFloat?, alignment: SwiftUICore.Alignment)
    case frame
    case frameWithCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalSwiftUICoreAlignment(minWidth: CoreFoundation.CGFloat?, idealWidth: CoreFoundation.CGFloat?, maxWidth: CoreFoundation.CGFloat?, minHeight: CoreFoundation.CGFloat?, idealHeight: CoreFoundation.CGFloat?, maxHeight: CoreFoundation.CGFloat?, alignment: SwiftUICore.Alignment)
}

extension FrameModifier: RuntimeViewModifier {
    public static var baseName: String { "frame" }

    private static let fixedLabels: Set<String> = ["width", "height"]
    private static let flexibleLabels: Set<String> = ["minWidth", "idealWidth", "maxWidth", "minHeight", "idealHeight", "maxHeight"]
    private static let allAllowedLabels: Set<String> = fixedLabels.union(flexibleLabels).union(["alignment"])
    #if os(visionOS)
    private static let depthLabels: Set<String> = ["depth", "minDepth", "idealDepth", "maxDepth"]
    #endif

    public init(syntax: ModifierCall) throws {
        #if os(visionOS)
        if Self.depthLabels.contains(where: { syntax.argument(named: $0) != nil }) {
            self = try Self.inDepth(syntax)
            return
        }
        #endif
        try syntax.validateArguments(allowedLabels: Self.allAllowedLabels, maxUnlabeled: 0, modifier: "FrameModifier")

        let hasFixed = syntax.argument(named: "width") != nil || syntax.argument(named: "height") != nil
        let hasFlexible = syntax.argument(named: "minWidth") != nil
            || syntax.argument(named: "idealWidth") != nil
            || syntax.argument(named: "maxWidth") != nil
            || syntax.argument(named: "minHeight") != nil
            || syntax.argument(named: "idealHeight") != nil
            || syntax.argument(named: "maxHeight") != nil
        let hasAlignment = syntax.argument(named: "alignment") != nil

        if hasFixed && hasFlexible {
            throw ModifierParseError.invalidArguments(
                modifier: "FrameModifier",
                variant: "frame",
                expectedTypes: "cannot combine fixed width/height with min/ideal/max width/height"
            )
        }

        if hasFlexible {
            let rawMinWidth: CoreFoundation.CGFloat? = try syntax.parseOptionalArgument(named: "minWidth", modifier: "FrameModifier")
            let rawIdealWidth: CoreFoundation.CGFloat? = try syntax.parseOptionalArgument(named: "idealWidth", modifier: "FrameModifier")
            let rawMaxWidth: CoreFoundation.CGFloat? = try syntax.parseOptionalArgument(named: "maxWidth", modifier: "FrameModifier")
            let rawMinHeight: CoreFoundation.CGFloat? = try syntax.parseOptionalArgument(named: "minHeight", modifier: "FrameModifier")
            let rawIdealHeight: CoreFoundation.CGFloat? = try syntax.parseOptionalArgument(named: "idealHeight", modifier: "FrameModifier")
            let rawMaxHeight: CoreFoundation.CGFloat? = try syntax.parseOptionalArgument(named: "maxHeight", modifier: "FrameModifier")
            let widthAxis = Self.sanitizeFlexibleAxis(min: rawMinWidth, ideal: rawIdealWidth, max: rawMaxWidth)
            let heightAxis = Self.sanitizeFlexibleAxis(min: rawMinHeight, ideal: rawIdealHeight, max: rawMaxHeight)
            let alignment: SwiftUICore.Alignment = try syntax.parseDefaultArgument(named: "alignment", default: .center, modifier: "FrameModifier")
            self = .frameWithCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalSwiftUICoreAlignment(
                minWidth: widthAxis.min,
                idealWidth: widthAxis.ideal,
                maxWidth: widthAxis.max,
                minHeight: heightAxis.min,
                idealHeight: heightAxis.ideal,
                maxHeight: heightAxis.max,
                alignment: alignment
            )
            return
        }

        // Preserve width/height AND standalone `.frame(alignment:)`
        if hasFixed || hasAlignment {
            let rawWidth: CoreFoundation.CGFloat? = try syntax.parseOptionalArgument(named: "width", modifier: "FrameModifier")
            let rawHeight: CoreFoundation.CGFloat? = try syntax.parseOptionalArgument(named: "height", modifier: "FrameModifier")
            let width = Self.sanitizeFixedDimension(rawWidth)
            let height = Self.sanitizeFixedDimension(rawHeight)
            let alignment: SwiftUICore.Alignment = try syntax.parseDefaultArgument(named: "alignment", default: .center, modifier: "FrameModifier")
            self = .frameWithCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalSwiftUICoreAlignment(
                width: width,
                height: height,
                alignment: alignment
            )
            return
        }

        // No arguments - empty frame
        self = .frame
    }

    #if os(visionOS)
    /// The two forms for depth. SwiftUI has no form that also takes a width or a height.
    private static func inDepth(_ syntax: ModifierCall) throws -> Self {
        let modifier = "FrameModifier"
        try syntax.validateArguments(allowedLabels: depthLabels.union(["alignment"]), maxUnlabeled: 0, modifier: modifier)
        let alignment: DepthAlignment = try syntax.parseDefaultArgument(named: "alignment", default: .center, modifier: modifier)
        func length(_ name: String) throws -> CGFloat? {
            try syntax.parseOptionalArgument(named: name, modifier: modifier)
        }
        if syntax.argument(named: "depth") != nil {
            let isFlexible = ["minDepth", "idealDepth", "maxDepth"].contains { syntax.argument(named: $0) != nil }
            if isFlexible {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: modifier, argument: "depth", reason: "SwiftUI does not take it with minDepth, idealDepth or maxDepth"
                )
            }
            return .depth(sanitizeFixedDimension(try length("depth")), alignment: alignment)
        }
        let axis = sanitizeFlexibleAxis(min: try length("minDepth"), ideal: try length("idealDepth"), max: try length("maxDepth"))
        return .flexibleDepth(min: axis.min, ideal: axis.ideal, max: axis.max, alignment: alignment)
    }
    #endif

    static func sanitizeFixedDimension(_ value: CoreFoundation.CGFloat?) -> CoreFoundation.CGFloat? {
        guard let value, value.isFinite else { return nil }
        return Swift.max(0, value)
    }

    static func sanitizeFlexibleAxis(
        min minVal: CoreFoundation.CGFloat?,
        ideal idealVal: CoreFoundation.CGFloat?,
        max maxVal: CoreFoundation.CGFloat?
    ) -> (min: CoreFoundation.CGFloat?, ideal: CoreFoundation.CGFloat?, max: CoreFoundation.CGFloat?) {
        let sMin: CoreFoundation.CGFloat? = minVal.flatMap { $0.isFinite ? Swift.max(0, $0) : nil }
        var sIdeal: CoreFoundation.CGFloat? = idealVal.flatMap { $0.isFinite ? Swift.max(0, $0) : nil }
        var sMax: CoreFoundation.CGFloat? = maxVal.flatMap { value in
            if value == .infinity { return .infinity }
            return value.isFinite ? Swift.max(0, value) : nil
        }
        if let lo = sMin, let hi = sMax, lo > hi {
            sMax = lo
        }
        if let ideal = sIdeal {
            var clamped = ideal
            if let lo = sMin { clamped = Swift.max(clamped, lo) }
            if let hi = sMax { clamped = Swift.min(clamped, hi) }
            sIdeal = clamped
        }
        return (sMin, sIdeal, sMax)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .frameWithCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalSwiftUICoreAlignment(width: let width, height: let height, alignment: let alignment):
            _content.frame(
                width: Self.sanitizeFixedDimension(width),
                height: Self.sanitizeFixedDimension(height),
                alignment: alignment
            )
        case .frame:
            _content
        #if os(visionOS)
        case .depth(let depth, let alignment):
            _content.frame(depth: depth, alignment: alignment)
        case .flexibleDepth(let minimum, let ideal, let maximum, let alignment):
            _content.frame(minDepth: minimum, idealDepth: ideal, maxDepth: maximum, alignment: alignment)
        #endif
        case .frameWithCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalSwiftUICoreAlignment(minWidth: let minWidth, idealWidth: let idealWidth, maxWidth: let maxWidth, minHeight: let minHeight, idealHeight: let idealHeight, maxHeight: let maxHeight, alignment: let alignment):
            let w = Self.sanitizeFlexibleAxis(min: minWidth, ideal: idealWidth, max: maxWidth)
            let h = Self.sanitizeFlexibleAxis(min: minHeight, ideal: idealHeight, max: maxHeight)
            _content.frame(minWidth: w.min, idealWidth: w.ideal, maxWidth: w.max, minHeight: h.min, idealHeight: h.ideal, maxHeight: h.max, alignment: alignment)
        }
    }
}
