import SwiftUI
/// Puts the middle of an element at a point, measured from the upper left corner of the area that it gets. `position(CGPoint(x: 150, y: 40))` is the
/// same.
///
/// ```vml
/// <ZStack style="frame(width: 200, height: 200)">
///     <Circle style="fill(.red).frame(width: 20, height: 20).position(x: 150, y: 40)" />
/// </ZStack>
/// ```
enum PositionModifier: @unchecked Sendable {
    case positionPoint(CGPoint)
    case position(x: CGFloat, y: CGFloat)
}

extension PositionModifier: RuntimeViewModifier {
    static var baseName: String { "position" }

    init(syntax: ModifierCall) throws {
        if let firstUnlabeled = syntax.unlabeledArgument(at: 0) {
            try syntax.validateArguments(
                allowedLabels: [],
                maxUnlabeled: 1,
                modifier: "PositionModifier"
            )
            guard let point = CGPoint(syntax: firstUnlabeled.expression),
                  point.x.isFinite, point.y.isFinite else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "PositionModifier",
                    argument: "position",
                    reason: "expected a finite CGPoint"
                )
            }
            self = .positionPoint(point)
            return
        }

        try syntax.validateArguments(
            allowedLabels: ["x", "y"],
            maxUnlabeled: 0,
            modifier: "PositionModifier"
        )
        let x: CGFloat = try syntax.parseDefaultArgument(named: "x", default: 0, modifier: "PositionModifier")
        let y: CGFloat = try syntax.parseDefaultArgument(named: "y", default: 0, modifier: "PositionModifier")
        guard x.isFinite else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "PositionModifier",
                argument: "x",
                reason: "x coordinate must be finite"
            )
        }
        guard y.isFinite else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "PositionModifier",
                argument: "y",
                reason: "y coordinate must be finite"
            )
        }
        self = .position(x: x, y: y)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .positionPoint(let point):
            _content.position(point)
        case .position(let x, let y):
            _content.position(x: x, y: y)
        }
    }
}
