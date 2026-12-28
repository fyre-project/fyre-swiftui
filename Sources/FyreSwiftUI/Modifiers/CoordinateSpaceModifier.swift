import SwiftUI

/// Gives an element a name, so that what is inside can say where something is in it.
///
/// ```vml
/// <ZStack style="coordinateSpace(.named('board'))">
///     <Circle style="fill(.red).frame(width: 40, height: 40).gesture(DragGesture(coordinateSpace: .named('board')).onEnded(moved))" />
/// </ZStack>
/// ```
enum CoordinateSpaceModifier: @unchecked Sendable {
    case coordinateSpace(NamedCoordinateSpace)
}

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
