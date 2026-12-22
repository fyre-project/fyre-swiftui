import SwiftUI
import Spatial

#if os(visionOS)

@available(visionOS 26.0, *)
extension Size3D: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        guard let call = syntax.callValue,
              call.callee == .identifier("Size3D") || call.callee.memberName(allowingBase: "Size3D") == "init",
              call.arguments.map(\.label) == ["width", "height", "depth"]
        else { return nil }
        let numbers = call.arguments.compactMap { CGFloat(syntax: $0.expression) }
        guard numbers.count == 3, numbers.allSatisfy(\.isFinite) else { return nil }
        self.init(width: numbers[0], height: numbers[1], depth: numbers[2])
    }
}

@available(visionOS 26.0, *)
extension RotationAxis3D: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "RotationAxis3D") {
        case "x": self = .x
        case "y": self = .y
        case "z": self = .z
        default: return nil
        }
    }
}

@available(visionOS 26.0, *)
extension BreakthroughEffect: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "BreakthroughEffect") {
        case "automatic": self = .automatic
        case "subtle": self = .subtle
        case "prominent": self = .prominent
        case "none": self = .none
        default: return nil
        }
    }
}

@available(visionOS 26.0, *)
extension Edge3D.Set: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        if case .array(let elements) = syntax {
            let edges = elements.compactMap(Edge3D.Set.init(syntax:))
            guard edges.count == elements.count else { return nil }
            self = edges.reduce(into: []) { $0.formUnion($1) }
            return
        }
        switch syntax.memberName(allowingBase: "Edge3D.Set") {
        case "top": self = .top
        case "bottom": self = .bottom
        case "leading": self = .leading
        case "trailing": self = .trailing
        case "front": self = .front
        case "back": self = .back
        case "horizontal": self = .horizontal
        case "vertical": self = .vertical
        case "all": self = .all
        default: return nil
        }
    }
}

@available(visionOS 26.0, *)
extension Alignment3D: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "Alignment3D"), let alignment = Self.names[name] else {
            return nil
        }
        self = alignment
    }

    private static var names: [String: Alignment3D] {
        [
            "center": .center, "front": .front, "back": .back,
            "top": .top, "topFront": .topFront, "topBack": .topBack,
            "topLeading": .topLeading, "topLeadingFront": .topLeadingFront, "topLeadingBack": .topLeadingBack,
            "topTrailing": .topTrailing, "topTrailingFront": .topTrailingFront, "topTrailingBack": .topTrailingBack,
            "bottom": .bottom, "bottomFront": .bottomFront, "bottomBack": .bottomBack,
            "bottomLeading": .bottomLeading, "bottomLeadingFront": .bottomLeadingFront,
            "bottomLeadingBack": .bottomLeadingBack, "bottomTrailing": .bottomTrailing,
            "bottomTrailingFront": .bottomTrailingFront, "bottomTrailingBack": .bottomTrailingBack,
            "leading": .leading, "leadingFront": .leadingFront, "leadingBack": .leadingBack,
            "trailing": .trailing, "trailingFront": .trailingFront, "trailingBack": .trailingBack,
        ]
    }
}

@available(visionOS 26.0, *)
extension Manipulable.Operation.Set: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        if case .array(let elements) = syntax {
            let operations = elements.compactMap(Manipulable.Operation.Set.init(syntax:))
            guard operations.count == elements.count else { return nil }
            self = operations.reduce(into: []) { $0.formUnion($1) }
            return
        }
        switch syntax.memberName(allowingBase: "Manipulable.Operation.Set") {
        case "translate": self = .translate
        case "scale": self = .scale
        case "primaryRotation": self = .primaryRotation
        case "secondaryRotation": self = .secondaryRotation
        case "all": self = .all
        default: return nil
        }
    }
}

@available(visionOS 26.0, *)
extension Manipulable.Inertia: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "Manipulable.Inertia") {
        case "none": self = .none
        case "low": self = .low
        case "medium": self = .medium
        case "high": self = .high
        default: return nil
        }
    }
}
#endif
