#if os(visionOS)
import SwiftUI

extension DepthAlignment: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "DepthAlignment") {
        case "front": self = .front
        case "center": self = .center
        case "back": self = .back
        default: return nil
        }
    }
}

extension UnitPoint3D: SyntaxConvertible {
    private static let named: [String: UnitPoint3D] = [
        "zero": .zero, "origin": .origin, "center": .center, "front": .front, "back": .back,
        "top": .top, "topFront": .topFront, "topBack": .topBack,
        "topLeading": .topLeading, "topLeadingFront": .topLeadingFront, "topLeadingBack": .topLeadingBack,
        "topTrailing": .topTrailing, "topTrailingFront": .topTrailingFront, "topTrailingBack": .topTrailingBack,
        "bottom": .bottom, "bottomFront": .bottomFront, "bottomBack": .bottomBack,
        "bottomLeading": .bottomLeading, "bottomLeadingFront": .bottomLeadingFront, "bottomLeadingBack": .bottomLeadingBack,
        "bottomTrailing": .bottomTrailing, "bottomTrailingFront": .bottomTrailingFront, "bottomTrailingBack": .bottomTrailingBack,
        "leading": .leading, "leadingFront": .leadingFront, "leadingBack": .leadingBack,
        "trailing": .trailing, "trailingFront": .trailingFront, "trailingBack": .trailingBack,
    ]

    /// A named point, or `UnitPoint3D(x:y:z:)`.
    public init?(syntax: ModifierExpr) {
        if let name = syntax.memberName(allowingBase: "UnitPoint3D"), let point = Self.named[name] {
            self = point
            return
        }
        guard case .call(let call) = syntax, call.arguments.count == 3,
              call.callee.memberName(allowingBase: "UnitPoint3D") == "init" || call.callee.identifierName == "UnitPoint3D" else {
            return nil
        }
        let numbers = ["x", "y", "z"].compactMap { label in
            call.argument(named: label).flatMap { CGFloat(syntax: $0.expression) }.flatMap { $0.isFinite ? $0 : nil }
        }
        guard numbers.count == 3 else { return nil }
        self.init(x: numbers[0], y: numbers[1], z: numbers[2])
    }
}
#endif
