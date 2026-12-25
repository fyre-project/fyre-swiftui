import SwiftUI

/// Modifier for setting the coordinate space name.
///
/// Usage:
/// ```html
/// <scrollview modifiers='coordinateSpace(.named("list"))'>...</scrollview>
/// ```
@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
enum CoordinateSpaceModifier: @unchecked Sendable {
    case coordinateSpace(NamedCoordinateSpace)
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension CoordinateSpaceModifier: RuntimeViewModifier {
    static var baseName: String { "coordinateSpace" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "CoordinateSpaceModifier")
        guard let space = syntax.unlabeledArgument(at: 0).flatMap({ NamedCoordinateSpace(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "CoordinateSpaceModifier", argument: "name")
        }
        self = .coordinateSpace(space)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .coordinateSpace(let space):
            _content.coordinateSpace(space)
        }
    }
}
