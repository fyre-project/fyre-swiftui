import SwiftUI

/// Type-erased WindowStyle for runtime parsing.
#if os(macOS)
struct AnyWindowStyle: SyntaxConvertible, Sendable {
    enum Style: Sendable {
        case automatic
        case plain
        case hiddenTitleBar
        case titleBar
    }

    let style: Style

    init?(syntax: ModifierExpr) {
        guard case .member(let base, let name) = syntax,
              base == nil else { return nil }

        switch name {
        case "automatic":
            self.style = .automatic
        case "plain":
            self.style = .plain
        case "hiddenTitleBar":
            self.style = .hiddenTitleBar
        case "titleBar":
            self.style = .titleBar
        default:
            return nil
        }
    }
}

@MainActor
private func _unboxWindowStyle(style: some WindowStyle, on view: some View) -> AnyView {
    AnyView(view.presentedWindowStyle(style))
}

extension View {
    @MainActor
    func presentedWindowStyle(_ style: AnyWindowStyle) -> AnyView {
        switch style.style {
        case .automatic:
            return _unboxWindowStyle(style: .automatic, on: self)
        case .plain:
            return _unboxWindowStyle(style: .plain, on: self)
        case .hiddenTitleBar:
            return _unboxWindowStyle(style: .hiddenTitleBar, on: self)
        case .titleBar:
            return _unboxWindowStyle(style: .titleBar, on: self)
        }
    }
}
#endif
