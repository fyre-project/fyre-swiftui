#if os(visionOS)
import SwiftUI
/// Says on which sides of a volume its bar and its ornaments can be, when people walk around it: `.all`, or some of `.front`, `.back`, `.left` and
/// `.right`.
///
/// ```vml
/// <VStack style="supportedVolumeViewpoints([.front, .left, .right])">
///     <Text>The harbor, seen from the sea</Text>
/// </VStack>
/// ```
@MainActor
enum SupportedVolumeViewpointsModifier: @unchecked Sendable {
    case supportedVolumeViewpoints(SquareAzimuth.Set)
}

extension SupportedVolumeViewpointsModifier: RuntimeViewModifier {
    static var baseName: String { "supportedVolumeViewpoints" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "SupportedVolumeViewpointsModifier"
        )
        guard let arg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SupportedVolumeViewpointsModifier", argument: "viewpoints")
        }
        guard let value0 = SquareAzimuth.Set(syntax: arg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "SupportedVolumeViewpointsModifier",
                argument: "viewpoints",
                reason: "could not parse '\(arg.expression.boundedDescription())' as SquareAzimuth.Set"
            )
        }
        self = .supportedVolumeViewpoints(value0)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .supportedVolumeViewpoints(let viewpoints):
            _content.supportedVolumeViewpoints(viewpoints)
        }
    }
}
#endif
