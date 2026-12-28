import SwiftUI

extension SensoryFeedback: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        // Handle member access like .success, .warning, SensoryFeedback.impact, etc.
        if let name = syntax.memberName(allowingBase: "SensoryFeedback") {
            switch name {
            // Standard feedback types
            case "success": self = .success
            case "warning": self = .warning
            case "error": self = .error
            case "selection": self = .selection
            case "increase": self = .increase
            case "decrease": self = .decrease
            case "start": self = .start
            case "stop": self = .stop
            case "alignment": self = .alignment
            case "levelChange": self = .levelChange
            case "impact": self = .impact
            case "pathComplete": self = .pathComplete
            default: return nil
            }
            return
        }

        // `.selection(.on)`, `.press(.button)` or `.release(.slider)`
        if let call = syntax.callValue, let argument = call.unlabeledArgument(at: 0), call.arguments.count == 1 {
            switch call.callee.memberName(allowingBase: "SensoryFeedback") {
            case "selection":
                guard let selection = SelectionFeedback(syntax: argument.expression) else { return nil }
                self = .selection(selection)
            case "press":
                guard let press = PressFeedback(syntax: argument.expression) else { return nil }
                self = .press(press)
            case "release":
                guard argument.expression.memberName(allowingBase: "SensoryFeedback.ReleaseFeedback") == "slider" else { return nil }
                self = .release(.slider)
            default: return nil
            }
            return
        }

        // Handle function calls like .impact(flexibility:intensity:) or .impact(weight:intensity:)
        if case .call(let functionCall) = syntax,
           functionCall.callee.memberName(allowingBase: "SensoryFeedback") == "impact" {
            if functionCall.arguments.isEmpty {
                self = .impact
                return
            }

            var flexibility: SensoryFeedback.Flexibility?
            var weight: SensoryFeedback.Weight?
            var intensity: Double?

            for arg in functionCall.arguments {
                switch arg.label {
                case "flexibility":
                    guard flexibility == nil,
                          let parsed = SensoryFeedback.Flexibility(syntax: arg.expression) else {
                        return nil
                    }
                    flexibility = parsed
                case "weight":
                    guard weight == nil,
                          let parsed = SensoryFeedback.Weight(syntax: arg.expression) else {
                        return nil
                    }
                    weight = parsed
                case "intensity":
                    guard intensity == nil,
                          let parsed = Double(finiteSyntax: arg.expression) else {
                        return nil
                    }
                    intensity = parsed
                default:
                    return nil
                }
            }

            if let flexibility {
                guard weight == nil else { return nil }
                self = .impact(flexibility: flexibility, intensity: intensity ?? 1.0)
                return
            }
            if let weight {
                self = .impact(weight: weight, intensity: intensity ?? 1.0)
                return
            }
            return nil
        }

        return nil
    }
}

extension SensoryFeedback.SelectionFeedback: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "SensoryFeedback.SelectionFeedback") {
        case "on": self = .on
        case "off": self = .off
        case "minimum": self = .minimum
        case "maximum": self = .maximum
        default: return nil
        }
    }
}

extension SensoryFeedback.PressFeedback: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "SensoryFeedback.PressFeedback") {
        case "button": self = .button
        case "buttonIconOnly": self = .buttonIconOnly
        case "slider": self = .slider
        case "tab": self = .tab
        case "toggle": self = .toggle
        default: return nil
        }
    }
}

// MARK: - SensoryFeedback.Flexibility

extension SensoryFeedback.Flexibility: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBases: ["SensoryFeedback.Flexibility", "Flexibility"]) else {
            return nil
        }

        switch name {
        case "rigid": self = .rigid
        case "solid": self = .solid
        case "soft": self = .soft
        default: return nil
        }
    }
}

// MARK: - SensoryFeedback.Weight

extension SensoryFeedback.Weight: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBases: ["SensoryFeedback.Weight", "Weight"]) else {
            return nil
        }

        switch name {
        case "light": self = .light
        case "medium": self = .medium
        case "heavy": self = .heavy
        default: return nil
        }
    }
}
