import SwiftUI

// MARK: - ScrollIndicatorVisibility

extension ScrollIndicatorVisibility: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "ScrollIndicatorVisibility") else {
            return nil
        }

        switch name {
        case "automatic":
            self = .automatic
        case "visible":
            self = .visible
        case "hidden":
            self = .hidden
        case "never":
            self = .never
        default:
            return nil
        }
    }
}

// MARK: - ScrollDismissesKeyboardMode

#if os(iOS) || os(macOS) || os(tvOS) || os(watchOS)
extension ScrollDismissesKeyboardMode: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "ScrollDismissesKeyboardMode") else {
            return nil
        }

        switch name {
        case "automatic":
            self = .automatic
        case "immediately":
            self = .immediately
        case "interactively":
            self = .interactively
        case "never":
            self = .never
        default:
            return nil
        }
    }
}
#endif

// MARK: - ScrollTargetBehavior

/// Where scrolling stops: `.paging`, `.viewAligned` or `.viewAligned(limitBehavior: .alwaysByOne, anchor: .center)`.
enum AnyScrollTargetBehavior: SyntaxConvertible {
    case paging
    case viewAligned(ViewAlignedScrollTargetBehavior)

    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ScrollTargetBehavior") {
        case "paging": self = .paging
        case "viewAligned": self = .viewAligned(.viewAligned)
        default:
            guard let call = syntax.callValue, call.callee.memberName(allowingBase: "ScrollTargetBehavior") == "viewAligned",
                  (try? call.validateArguments(allowedLabels: ["limitBehavior", "anchor"], maxUnlabeled: 0, modifier: "")) != nil
            else { return nil }
            var limit = ViewAlignedScrollTargetBehavior.LimitBehavior.automatic
            if let argument = call.argument(named: "limitBehavior") {
                guard let written = ViewAlignedScrollTargetBehavior.LimitBehavior(syntax: argument.expression) else { return nil }
                limit = written
            }
            guard let argument = call.argument(named: "anchor") else {
                self = .viewAligned(.viewAligned(limitBehavior: limit))
                return
            }
            guard let anchor = UnitPoint?(syntax: argument.expression) else { return nil }
            self = .viewAligned(.viewAligned(limitBehavior: limit, anchor: anchor))
        }
    }
}

extension ViewAlignedScrollTargetBehavior.LimitBehavior: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBases: ["ViewAlignedScrollTargetBehavior.LimitBehavior", "LimitBehavior"]) {
        case "automatic": self = .automatic
        case "always": self = .always
        case "alwaysByFew": self = .alwaysByFew
        case "alwaysByOne": self = .alwaysByOne
        case "never": self = .never
        default: return nil
        }
    }
}

// MARK: - ScrollEdgeEffectStyle

extension ScrollEdgeEffectStyle: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "ScrollEdgeEffectStyle") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        case "soft": self = .soft
        case "hard": self = .hard
        default: return nil
        }
    }
}
