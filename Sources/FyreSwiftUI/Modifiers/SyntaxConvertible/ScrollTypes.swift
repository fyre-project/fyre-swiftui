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

// MARK: - ScrollTargetBehavior wrapper

/// A type-erased scroll target behavior for use in modifiers
struct AnyScrollTargetBehavior: ScrollTargetBehavior, SyntaxConvertible {
    private let _updateTarget: (inout ScrollTarget, ScrollTargetBehaviorContext) -> Void

    init<T: ScrollTargetBehavior>(_ behavior: T) {
        self._updateTarget = behavior.updateTarget
    }

    func updateTarget(_ target: inout ScrollTarget, context: ScrollTargetBehaviorContext) {
        _updateTarget(&target, context)
    }

    init?(syntax: ModifierExpr) {
        guard case .member(let base, let name) = syntax,
              base == nil else {
            return nil
        }

        switch name {
        case "paging":
            self.init(PagingScrollTargetBehavior())
        case "viewAligned":
            self.init(ViewAlignedScrollTargetBehavior())
        default:
            return nil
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
