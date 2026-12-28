import SwiftUI

#if os(macOS)
/// Type-erased wrapper for WindowToolbarStyle that can be parsed from syntax.
struct AnyWindowToolbarStyle: SyntaxConvertible, Sendable {
    enum Style: Sendable {
        case automatic
        case expanded
        case unified(showsTitle: Bool)
        case unifiedCompact(showsTitle: Bool)
    }

    let style: Style

    init?(syntax: ModifierExpr) {
        if let call = syntax.callValue {
            guard call.arguments.count == 1, let showsTitle: Bool = call.argument(named: "showsTitle") else { return nil }
            switch call.callee.memberName(allowingBase: "WindowToolbarStyle") {
            case "unified": style = .unified(showsTitle: showsTitle)
            case "unifiedCompact": style = .unifiedCompact(showsTitle: showsTitle)
            default: return nil
            }
            return
        }

        switch syntax.memberName(allowingBase: "WindowToolbarStyle") {
        case "automatic":
            self.style = .automatic
        case "expanded":
            self.style = .expanded
        case "unified":
            self.style = .unified(showsTitle: true)
        case "unifiedCompact":
            self.style = .unifiedCompact(showsTitle: true)
        default:
            return nil
        }
    }
}

@MainActor
private func _unboxWindowToolbarStyle(style: some WindowToolbarStyle, on view: some View) -> AnyView {
    AnyView(view.presentedWindowToolbarStyle(style))
}

extension View {
    @MainActor
    func presentedWindowToolbarStyle(_ style: AnyWindowToolbarStyle) -> AnyView {
        switch style.style {
        case .automatic:
            return _unboxWindowToolbarStyle(style: .automatic, on: self)
        case .expanded:
            return _unboxWindowToolbarStyle(style: .expanded, on: self)
        case .unified(let showsTitle):
            return _unboxWindowToolbarStyle(style: .unified(showsTitle: showsTitle), on: self)
        case .unifiedCompact(let showsTitle):
            return _unboxWindowToolbarStyle(style: .unifiedCompact(showsTitle: showsTitle), on: self)
        }
    }
}
#endif
