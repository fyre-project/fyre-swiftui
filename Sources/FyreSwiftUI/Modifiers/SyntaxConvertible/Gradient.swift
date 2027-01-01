import SwiftUI

extension Gradient: SyntaxConvertible {
    /// Parses `Gradient(colors: [.red, .blue])` or `.init(stops: [.init(color: .red, location: 0)])`.
    init?(syntax: ModifierExpr) {
        guard case .call(let call) = syntax,
              call.isInitializerCall(for: "Gradient"),
              call.arguments.count == 1 else {
            return nil
        }
        if let colors = call.argument(named: "colors").flatMap({ [Color](syntax: $0.expression) }) {
            self.init(colors: colors)
        } else if let stops = call.argument(named: "stops").flatMap({ [Stop](syntax: $0.expression) }) {
            self.init(stops: stops)
        } else {
            return nil
        }
    }
}

extension AnyGradient: SyntaxConvertible {
    /// Parses `.red.gradient` or `AnyGradient(Gradient(colors: [.red, .blue]))`, and `.colorSpace(.perceptual)` after one.
    init?(syntax: ModifierExpr) {
        if let call = syntax.callValue, case .member(let base?, "colorSpace") = call.callee {
            guard call.arguments.count == 1,
                  let space = call.unlabeledArgument(at: 0).flatMap({ Gradient.ColorSpace(syntax: $0.expression) }) else {
                return nil
            }
            if let gradient = AnyGradient(syntax: base) {
                self = gradient.colorSpace(space)
            } else if let baseCall = base.callValue,
                      baseCall.isInitializerCall(for: "Gradient", allowImplicitInit: false),
                      let gradient = Gradient(syntax: base) {
                self = gradient.colorSpace(space)
            } else {
                return nil
            }
        } else if case .member(let base?, "gradient") = syntax, let color = Color(syntax: base) {
            self = color.gradient
        } else if case .call(let call) = syntax,
                  call.isInitializerCall(for: "AnyGradient", allowImplicitInit: false),
                  call.arguments.count == 1,
                  let gradient = call.unlabeledArgument(at: 0).flatMap({ Gradient(syntax: $0.expression) }) {
            self.init(gradient)
        } else {
            return nil
        }
    }
}

extension Gradient.ColorSpace: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBases: ["Gradient.ColorSpace", "ColorSpace"]) {
        case "perceptual": self = .perceptual
        case "device": self = .device
        default: return nil
        }
    }
}

extension SIMD2: SyntaxConvertible where Scalar == Float {
    init?(syntax: ModifierExpr) {
        if let name = syntax.memberName(allowingBases: ["SIMD2", "Swift.SIMD2"]), name == "zero" {
            self = .zero
            return
        }
        if case .array(let elements) = syntax,
           elements.count == 2,
           let x = Float(syntax: elements[0]),
           let y = Float(syntax: elements[1]) {
            self = SIMD2<Float>(x, y)
            return
        }
        if case .call(let call) = syntax,
           call.isInitializerCall(for: ["SIMD2", "Swift.SIMD2"]),
           call.arguments.count == 2 {
            if let xArg = call.unlabeledArgument(at: 0),
               let yArg = call.unlabeledArgument(at: 1),
               let x = Float(syntax: xArg.expression),
               let y = Float(syntax: yArg.expression) {
                self = SIMD2<Float>(x, y)
                return
            }
            if (try? call.validateArguments(allowedLabels: ["x", "y"], maxUnlabeled: 0, modifier: "")) != nil,
               let xArg = call.argument(named: "x"),
               let yArg = call.argument(named: "y"),
               let x = Float(syntax: xArg.expression),
               let y = Float(syntax: yArg.expression) {
                self = SIMD2<Float>(x, y)
                return
            }
        }
        return nil
    }
}

extension MeshGradient.BezierPoint: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard case .call(let call) = syntax,
              call.isInitializerCall(for: ["MeshGradient.BezierPoint", "BezierPoint"]),
              (try? call.validateArguments(
                  allowedLabels: [
                      "position", "leadingControlPoint", "topControlPoint",
                      "trailingControlPoint", "bottomControlPoint",
                  ],
                  maxUnlabeled: 0,
                  modifier: ""
              )) != nil,
              let position = call.argument(named: "position").flatMap({ SIMD2<Float>(syntax: $0.expression) }),
              let leading = call.argument(named: "leadingControlPoint").flatMap({ SIMD2<Float>(syntax: $0.expression) }),
              let top = call.argument(named: "topControlPoint").flatMap({ SIMD2<Float>(syntax: $0.expression) }),
              let trailing = call.argument(named: "trailingControlPoint").flatMap({ SIMD2<Float>(syntax: $0.expression) }),
              let bottom = call.argument(named: "bottomControlPoint").flatMap({ SIMD2<Float>(syntax: $0.expression) }) else {
            return nil
        }
        self.init(
            position: position,
            leadingControlPoint: leading,
            topControlPoint: top,
            trailingControlPoint: trailing,
            bottomControlPoint: bottom
        )
    }
}

extension MeshGradient.Locations: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard case .call(let call) = syntax,
              let name = call.callee.memberName(allowingBases: ["MeshGradient.Locations", "Locations"]),
              call.arguments.count == 1,
              let firstArg = call.unlabeledArgument(at: 0) else {
            return nil
        }
        switch name {
        case "points":
            guard let points = [SIMD2<Float>](syntax: firstArg.expression) else { return nil }
            self = .points(points)
        case "bezierPoints":
            guard let points = [MeshGradient.BezierPoint](syntax: firstArg.expression) else { return nil }
            self = .bezierPoints(points)
        default:
            return nil
        }
    }
}

extension MeshGradient.Colors: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard case .call(let call) = syntax,
              let name = call.callee.memberName(allowingBases: ["MeshGradient.Colors", "Colors"]),
              call.arguments.count == 1,
              let firstArg = call.unlabeledArgument(at: 0),
              name == "colors",
              let colors = [Color](syntax: firstArg.expression) else {
            return nil
        }
        self = .colors(colors)
    }
}

extension MeshGradient: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard case .call(let call) = syntax,
              call.isInitializerCall(for: "MeshGradient", allowImplicitInit: false),
              (try? call.validateArguments(
                  allowedLabels: [
                      "width", "height", "points", "bezierPoints", "locations",
                      "colors", "background", "smoothsColors", "colorSpace",
                  ],
                  maxUnlabeled: 0,
                  modifier: ""
              )) != nil,
              let width = call.argument(named: "width").flatMap({ Int(syntax: $0.expression) }),
              let height = call.argument(named: "height").flatMap({ Int(syntax: $0.expression) }),
              width > 0, height > 0 else {
            return nil
        }
        let (needed, isTooLarge) = width.multipliedReportingOverflow(by: height)
        guard !isTooLarge else { return nil }

        let background: Color
        if let arg = call.argument(named: "background") {
            guard let parsed = Color(syntax: arg.expression) else { return nil }
            background = parsed
        } else {
            background = .clear
        }

        let smoothsColors: Bool
        if let arg = call.argument(named: "smoothsColors") {
            guard let parsed = Bool(syntax: arg.expression) else { return nil }
            smoothsColors = parsed
        } else {
            smoothsColors = true
        }

        let colorSpace: Gradient.ColorSpace
        if let arg = call.argument(named: "colorSpace") {
            guard let parsed = Gradient.ColorSpace(syntax: arg.expression) else { return nil }
            colorSpace = parsed
        } else {
            colorSpace = .device
        }

        let pointsArg = call.argument(named: "points")
        let bezierPointsArg = call.argument(named: "bezierPoints")
        let locationsArg = call.argument(named: "locations")
        guard let colorsArg = call.argument(named: "colors") else { return nil }

        let locationSourceCount = (pointsArg != nil ? 1 : 0)
            + (bezierPointsArg != nil ? 1 : 0)
            + (locationsArg != nil ? 1 : 0)
        guard locationSourceCount == 1 else { return nil }

        if let pointsArg {
            guard let points = [SIMD2<Float>](syntax: pointsArg.expression),
                  let colors = [Color](syntax: colorsArg.expression),
                  points.count == needed, colors.count == needed else {
                return nil
            }
            self.init(
                width: width,
                height: height,
                points: points,
                colors: colors,
                background: background,
                smoothsColors: smoothsColors,
                colorSpace: colorSpace
            )
            return
        }

        if let bezierPointsArg {
            guard let bezierPoints = [MeshGradient.BezierPoint](syntax: bezierPointsArg.expression),
                  let colors = [Color](syntax: colorsArg.expression),
                  bezierPoints.count == needed, colors.count == needed else {
                return nil
            }
            self.init(
                width: width,
                height: height,
                bezierPoints: bezierPoints,
                colors: colors,
                background: background,
                smoothsColors: smoothsColors,
                colorSpace: colorSpace
            )
            return
        }

        if let locationsArg {
            guard let locations = MeshGradient.Locations(syntax: locationsArg.expression),
                  let colors = MeshGradient.Colors(syntax: colorsArg.expression) else {
                return nil
            }
            let pointCount = switch locations {
            case .points(let points): points.count
            case .bezierPoints(let points): points.count
            @unknown default: -1
            }
            let colorCount = switch colors {
            case .colors(let list): list.count
            case .resolvedColors(let list): list.count
            @unknown default: -1
            }
            guard pointCount == needed, colorCount == needed else { return nil }
            self.init(
                width: width,
                height: height,
                locations: locations,
                colors: colors,
                background: background,
                smoothsColors: smoothsColors,
                colorSpace: colorSpace
            )
            return
        }

        return nil
    }
}
