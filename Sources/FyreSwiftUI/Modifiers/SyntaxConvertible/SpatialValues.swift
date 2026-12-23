import SwiftUI
import Spatial

#if os(visionOS)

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

extension EdgeInsets3D: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        let edges = ["top", "leading", "bottom", "trailing", "front", "back"]
        guard let numbers = syntax.numbers(of: "EdgeInsets3D", labels: edges) else { return nil }
        self.init(
            top: numbers["top"] ?? 0, leading: numbers["leading"] ?? 0, bottom: numbers["bottom"] ?? 0,
            trailing: numbers["trailing"] ?? 0, front: numbers["front"] ?? 0, back: numbers["back"] ?? 0
        )
    }
}

extension Vector3D: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        guard let numbers = syntax.numbers(of: "Vector3D", labels: ["x", "y", "z"]) else { return nil }
        self.init(x: numbers["x"] ?? 0, y: numbers["y"] ?? 0, z: numbers["z"] ?? 0)
    }
}

extension Rotation3D: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        guard let call = syntax.callValue, call.isInitializerCall(for: "Rotation3D"),
              call.arguments.map(\.label) == ["angle", "axis"],
              let angle = Angle(syntax: call.arguments[0].expression), angle.degrees.isFinite,
              let axis = RotationAxis3D(syntax: call.arguments[1].expression)
        else { return nil }
        self.init(angle: Angle2D(degrees: angle.degrees), axis: axis)
    }
}

/// `AffineTransform3D(scale:rotation:translation:)`, where each argument can be left out, or `.identity`.
extension AffineTransform3D: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        if syntax.memberName(allowingBase: "AffineTransform3D") == "identity" {
            self = .identity
            return
        }
        guard let call = syntax.callValue, call.isInitializerCall(for: "AffineTransform3D") else { return nil }
        var scale = Size3D(width: 1, height: 1, depth: 1)
        var rotation = Rotation3D.identity
        var translation = Vector3D.zero
        for argument in call.arguments {
            switch argument.label {
            case "scale":
                guard let value = Size3D(syntax: argument.expression) else { return nil }
                scale = value
            case "rotation":
                guard let value = Rotation3D(syntax: argument.expression) else { return nil }
                rotation = value
            case "translation":
                guard let value = Vector3D(syntax: argument.expression) else { return nil }
                translation = value
            default:
                return nil
            }
        }
        self.init(scale: scale, rotation: rotation, translation: translation)
    }
}

extension ModifierExpr {
    /// The numbers of an initializer such as `Vector3D(x: 1, z: 2)`, by their label.
    fileprivate func numbers(of type: String, labels: [String]) -> [String: Double]? {
        guard let call = callValue, call.isInitializerCall(for: type) else { return nil }
        var numbers: [String: Double] = [:]
        for argument in call.arguments {
            guard let label = argument.label, labels.contains(label), numbers[label] == nil,
                  let number = Double(syntax: argument.expression), number.isFinite
            else { return nil }
            numbers[label] = number
        }
        return numbers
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
