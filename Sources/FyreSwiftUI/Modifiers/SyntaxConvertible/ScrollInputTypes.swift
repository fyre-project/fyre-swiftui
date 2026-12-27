import SwiftUI

// MARK: - ScrollInputBehavior

#if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
extension ScrollInputBehavior: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard case .member(let base, let name) = syntax,
              base == nil else {
            return nil
        }

        switch name {
        case "enabled": self = .enabled
        case "disabled": self = .disabled
        default: return nil
        }
    }
}
#endif

// MARK: - ScrollInputKind

#if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
extension ScrollInputKind: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        #if os(watchOS) || os(visionOS)
        // Handle member access (e.g., .look, .handGestureShortcut)
        if case .member(let base, let name) = syntax,
           base == nil {
            switch name {
            #if os(watchOS)
            case "handGestureShortcut":
                self = .handGestureShortcut
                return
            #endif
            #if os(visionOS)
            case "look":
                self = .look
                return
            #endif
            default:
                return nil
            }
        }
        #endif

        #if os(visionOS)
        // Handle function call (e.g., .look(axes: .vertical))
        if case .call(let funcCall) = syntax,
           case .member(let base, let name) = funcCall.callee,
           base == nil {
            switch name {
            case "look":
                let axes: Axis.Set = funcCall.argument(named: "axes", default: [.vertical])
                self = .look(axes: axes)
                return
            default:
                return nil
            }
        }
        #endif

        return nil
    }
}
#endif
