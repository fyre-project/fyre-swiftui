import SwiftUI

/// Modifier for SwiftUI's alignmentGuide(_:computeValue:).
/// Since closures cannot be parsed from syntax, this accepts a fixed CGFloat value
/// that will be returned by the closure.
enum AlignmentGuideModifier: @unchecked Sendable {
    case horizontal(HorizontalAlignment, computeValue: CGFloat)
    case vertical(VerticalAlignment, computeValue: CGFloat)
    #if os(visionOS)
    case depth(DepthAlignment, computeValue: CGFloat)
    #endif
}

extension AlignmentGuideModifier: RuntimeViewModifier {
    static var baseName: String { "alignmentGuide" }

    init(syntax: ModifierCall) throws {
        var errors: [Error] = []

        try syntax.validateArguments(allowedLabels: ["computeValue"], maxUnlabeled: 1, modifier: "AlignmentGuideModifier")

        #if os(visionOS)
        // Without the name of the type, `.center` is the horizontal one.
        if let depth = syntax.unlabeledArgument(at: 0)?.expression, HorizontalAlignment(syntax: depth) == nil,
           let alignment = DepthAlignment(syntax: depth), let value = syntax.argument(named: "computeValue").flatMap({
               CGFloat(finiteSyntax: $0.expression)
           }) {
            self = .depth(alignment, computeValue: value)
            return
        }
        #endif

        // Try parsing as HorizontalAlignment
        do {
            guard let alignment = syntax.unlabeledArgument(at: 0).flatMap({ HorizontalAlignment(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "AlignmentGuideModifier", argument: "alignment")
            }
            guard let computeValueArg = syntax.argument(named: "computeValue") else {
                throw ModifierParseError.missingRequiredArgument(modifier: "AlignmentGuideModifier", argument: "computeValue")
            }
            guard let computeValue = CGFloat(finiteSyntax: computeValueArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "AlignmentGuideModifier",
                    argument: "computeValue",
                    reason: "computeValue must be a finite number"
                )
            }
            self = .horizontal(alignment, computeValue: computeValue)
            return
        } catch {
            errors.append(error)
        }

        // Try parsing as VerticalAlignment
        do {
            guard let alignment = syntax.unlabeledArgument(at: 0).flatMap({ VerticalAlignment(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "AlignmentGuideModifier", argument: "alignment")
            }
            guard let computeValueArg = syntax.argument(named: "computeValue") else {
                throw ModifierParseError.missingRequiredArgument(modifier: "AlignmentGuideModifier", argument: "computeValue")
            }
            guard let computeValue = CGFloat(finiteSyntax: computeValueArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "AlignmentGuideModifier",
                    argument: "computeValue",
                    reason: "computeValue must be a finite number"
                )
            }
            self = .vertical(alignment, computeValue: computeValue)
            return
        } catch {
            errors.append(error)
        }

        throw ModifierParseError.noMatchingVariant(modifier: "AlignmentGuideModifier", errors: errors)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .horizontal(let alignment, computeValue: let value):
            if value.isFinite {
                _content.alignmentGuide(alignment) { _ in value }
            } else {
                _content
            }
        case .vertical(let alignment, computeValue: let value):
            if value.isFinite {
                _content.alignmentGuide(alignment) { _ in value }
            } else {
                _content
            }
        #if os(visionOS)
        case .depth(let alignment, computeValue: let value):
            _content.alignmentGuide(alignment) { _ in value }
        #endif
        }
    }
}
