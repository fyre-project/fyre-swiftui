import SwiftUI

extension ContentTransition: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        if let name = syntax.memberName(allowingBase: "ContentTransition") {
            switch name {
            case "identity": self = .identity
            case "opacity": self = .opacity
            case "interpolate": self = .interpolate
            case "symbolEffect": self = .symbolEffect
            case "numericText": self = .numericText()
            default: return nil
            }
            return
        }

        if let call = syntax.callValue, call.callee.memberName(allowingBase: "ContentTransition") == "symbolEffect" {
            guard (try? call.validateArguments(allowedLabels: ["options"], maxUnlabeled: 1, modifier: "")) != nil,
                  let effect = call.unlabeledArgument(at: 0)?.expression else { return nil }
            let written = call.argument(named: "options").map { SymbolEffectOptions(syntax: $0.expression) }
            guard let options = written ?? .default else { return nil }
            if effect.memberName(allowingBase: "AutomaticSymbolEffect") == "automatic" {
                self = .symbolEffect(.automatic, options: options)
            } else if let effect = ReplaceSymbolEffect(syntax: effect) {
                self = .symbolEffect(effect, options: options)
            } else if let effect = ReplaceSymbolEffect.MagicReplace(syntax: effect) {
                self = .symbolEffect(effect, options: options)
            } else {
                return nil
            }
            return
        }

        if case .call(let call) = syntax,
           let name = call.callee.memberName(allowingBase: "ContentTransition"),
           name == "numericText" {
            if call.arguments.isEmpty {
                self = .numericText()
                return
            }
            if call.arguments.count == 1,
               let countsDownArg = call.argument(named: "countsDown"),
               let countsDown = Bool(syntax: countsDownArg.expression) {
                self = .numericText(countsDown: countsDown)
                return
            }
            if call.arguments.count == 1,
               let value = call.argument(named: "value").flatMap({ Double(finiteSyntax: $0.expression) }) {
                self = .numericText(value: value)
                return
            }
            return nil
        }

        return nil
    }
}

/// How one symbol takes the place of another: `.replace`, `.replace.downUp`, `.replace.offUp.byLayer` and the like.
extension ReplaceSymbolEffect: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax {
        case .member(let base?, let name) where base.identifierName != "ReplaceSymbolEffect":
            guard let effect = ReplaceSymbolEffect(syntax: base) else { return nil }
            switch name {
            case "downUp": self = effect.downUp
            case "upUp": self = effect.upUp
            case "offUp": self = effect.offUp
            case "byLayer": self = effect.byLayer
            case "wholeSymbol": self = effect.wholeSymbol
            default: return nil
            }
        default:
            switch syntax.memberName(allowingBase: "ReplaceSymbolEffect") {
            case "replace": self = .replace
            case "downUp": self = .downUp
            case "upUp": self = .upUp
            case "offUp": self = .offUp
            default: return nil
            }
        }
    }
}

/// `.replace.magic(fallback: .downUp)`: only what the symbols do not have in common changes.
extension ReplaceSymbolEffect.MagicReplace: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let call = syntax.callValue, case .member(let base?, "magic") = call.callee, call.arguments.count == 1,
              let effect = ReplaceSymbolEffect(syntax: base),
              let fallback: ReplaceSymbolEffect = call.argument(named: "fallback") else { return nil }
        self = effect.magic(fallback: fallback)
    }
}
