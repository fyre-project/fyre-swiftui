import SwiftUI

public struct AnyMenuStyle: SyntaxConvertible, Sendable {
    enum Style: Sendable {
        case automatic
        case button
        case borderlessButton
        #if os(macOS)
        case borderedButton
        #endif
    }

    let style: Style

    public init?(syntax: ModifierExpr) {
        guard case .member(let base, let name) = syntax,
              base == nil else { return nil }

        switch name {
        case "automatic":
            self.style = .automatic
        case "button":
            self.style = .button
        case "borderlessButton":
            self.style = .borderlessButton
        #if os(macOS)
        case "borderedButton":
            self.style = .borderedButton
        #endif
        default:
            return nil
        }
    }
}

#if !os(watchOS)
@MainActor
private func _unboxMenuStyle(style: some MenuStyle, on view: some View) -> AnyView {
    AnyView(view.menuStyle(style))
}
#endif

extension View {
    @MainActor
    func menuStyle(_ style: AnyMenuStyle) -> AnyView {
        #if !os(watchOS)
        switch style.style {
        case .automatic:
            return _unboxMenuStyle(style: DefaultMenuStyle(), on: self)
        case .button:
            return _unboxMenuStyle(style: ButtonMenuStyle(), on: self)
        case .borderlessButton:
            return _unboxMenuStyle(style: BorderlessButtonMenuStyle(), on: self)
        #if os(macOS)
        case .borderedButton:
            return _unboxMenuStyle(style: BorderedButtonMenuStyle(), on: self)
        #endif
        }
        #else
        return AnyView(self)
        #endif
    }
}
