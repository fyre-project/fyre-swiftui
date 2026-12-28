import SwiftUI

extension AnyTransition: SyntaxConvertible {
    private static let maxNestingDepth = 16

    init?(syntax: ModifierExpr) {
        guard let parsed = Self.parse(syntax, depth: 0) else { return nil }
        self = parsed
    }

    private static func parse(_ syntax: ModifierExpr, depth: Int) -> AnyTransition? {
        guard depth < Self.maxNestingDepth else { return nil }

        // Handle chained `.combined(with:)` calls, e.g. `.move(edge: .bottom).combined(with: .opacity)`
        if case .call(let call) = syntax,
           case .member(let base?, "combined") = call.callee,
           base.identifierName != "AnyTransition" {
            guard call.arguments.count == 1,
                  let withArg = call.argument(named: "with"),
                  let lhs = Self.parse(base, depth: depth + 1),
                  let rhs = Self.parse(withArg.expression, depth: depth + 1) else {
                return nil
            }
            return lhs.combined(with: rhs)
        }

        if case .call(let call) = syntax, case .member(let base?, "animation") = call.callee, base.identifierName != "AnyTransition" {
            guard call.arguments.count == 1, let argument = call.unlabeledArgument(at: 0),
                  let animation = Animation?(syntax: argument.expression) else { return nil }
            return Self.parse(base, depth: depth + 1)?.animation(animation)
        }

        // Handle simple member access like `.opacity`, `.slide`, `.scale`
        if let name = syntax.memberName(allowingBase: "AnyTransition") {
            switch name {
            case "identity": return .identity
            case "opacity": return .opacity
            case "slide": return .slide
            case "scale": return .scale
            case "blurReplace": return blurReplace(.downUp)
            case "symbolEffect": return symbolEffect(nil, options: .default)
            default: return nil
            }
        }

        // Handle parameterized transitions: `.move(edge:)`, `.push(from:)`, `.scale(scale:anchor:)`,
        // `.offset(x:y:)`, `.asymmetric(insertion:removal:)`
        if case .call(let call) = syntax,
           let name = call.callee.memberName(allowingBase: "AnyTransition") {
            switch name {
            case "move":
                guard call.arguments.count == 1,
                      let edgeArg = call.argument(named: "edge"),
                      let edge = Edge(syntax: edgeArg.expression) else {
                    return nil
                }
                return .move(edge: edge)

            case "push":
                guard call.arguments.count == 1,
                      let fromArg = call.argument(named: "from"),
                      let edge = Edge(syntax: fromArg.expression) else {
                    return nil
                }
                return .push(from: edge)

            case "scale":
                var scaleValue: CGFloat = 0
                var anchorValue: UnitPoint = .center
                for arg in call.arguments {
                    switch arg.label {
                    case "scale", nil:
                        guard let parsed = CGFloat(nonNegativeFiniteSyntax: arg.expression) else { return nil }
                        scaleValue = parsed
                    case "anchor":
                        guard let parsed = UnitPoint(syntax: arg.expression) else { return nil }
                        anchorValue = parsed
                    default:
                        return nil
                    }
                }
                return .scale(scale: scaleValue, anchor: anchorValue)

            case "offset":
                if call.arguments.count == 1, let argument = call.unlabeledArgument(at: 0) {
                    return CGSize(syntax: argument.expression).flatMap { $0.width.isFinite && $0.height.isFinite ? .offset($0) : nil }
                }
                var x: CGFloat = 0
                var y: CGFloat = 0
                for arg in call.arguments {
                    switch arg.label {
                    case "x":
                        guard let parsed = CGFloat(finiteSyntax: arg.expression) else { return nil }
                        x = parsed
                    case "y":
                        guard let parsed = CGFloat(finiteSyntax: arg.expression) else { return nil }
                        y = parsed
                    default:
                        return nil
                    }
                }
                return .offset(x: x, y: y)

            case "asymmetric":
                guard call.arguments.count == 2,
                      let insertionArg = call.argument(named: "insertion"),
                      let removalArg = call.argument(named: "removal"),
                      let insertion = Self.parse(insertionArg.expression, depth: depth + 1),
                      let removal = Self.parse(removalArg.expression, depth: depth + 1) else {
                    return nil
                }
                return .asymmetric(insertion: insertion, removal: removal)

            case "blurReplace":
                guard call.arguments.count <= 1 else { return nil }
                guard let argument = call.arguments.first else { return blurReplace(.downUp) }
                guard argument.label == nil else { return nil }
                return BlurReplaceTransition.Configuration(syntax: argument.expression).flatMap(blurReplace)

            case "symbolEffect":
                guard (try? call.validateArguments(allowedLabels: ["options"], maxUnlabeled: 1, modifier: "")) != nil,
                      let effect = call.unlabeledArgument(at: 0) else { return nil }
                let written = call.argument(named: "options").map { SymbolEffectOptions(syntax: $0.expression) }
                guard let options = written ?? .default else { return nil }
                if effect.expression.memberName(allowingBase: "AutomaticSymbolEffect") == "automatic" {
                    return symbolEffect(nil, options: options)
                }
                return AnySymbolEffect(syntax: effect.expression).flatMap { symbolEffect($0, options: options) }

            default:
                return nil
            }
        }

        return nil
    }

    // These transitions of SwiftUI belong to the main actor, as does the parser of styles.
    private static func blurReplace(_ configuration: BlurReplaceTransition.Configuration) -> AnyTransition? {
        nonisolated(unsafe) var transition: AnyTransition?
        MainActor.assumeIsolated { transition = AnyTransition(.blurReplace(configuration)) }
        return transition
    }

    /// `nil` stands for the automatic effect.
    private static func symbolEffect(_ effect: AnySymbolEffect?, options: SymbolEffectOptions) -> AnyTransition? {
        nonisolated(unsafe) var transition: AnyTransition?
        MainActor.assumeIsolated {
            transition = effect.map { $0.transition(options: options) } ?? AnyTransition(.symbolEffect(.automatic, options: options))
        }
        return transition
    }
}

extension BlurReplaceTransition.Configuration: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "BlurReplaceTransition.Configuration") {
        case "downUp": self = .downUp
        case "upUp": self = .upUp
        default: return nil
        }
    }
}
