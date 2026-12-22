import SwiftUI

public struct AnyFormStyle: SyntaxConvertible, Sendable {
    enum Style: Sendable {
        case automatic
        case columns
        case grouped
    }

    let style: Style

    public init?(syntax: ModifierExpr) {
        guard case .member(let base, let name) = syntax,
              base == nil else { return nil }

        switch name {
        case "automatic":
            self.style = .automatic
        case "columns":
            self.style = .columns
        case "grouped":
            self.style = .grouped
        default:
            return nil
        }
    }
}

extension EnvironmentValues {
    /// Whether a `<Form>` scrolls. One with the columns style does not, and that is the default on a Mac.
    #if os(macOS)
    @Entry var fyreFormScrolls = false
    #else
    @Entry var fyreFormScrolls = true
    #endif
}

@MainActor
private func _unboxFormStyle(style: some FormStyle, on view: some View) -> AnyView {
    AnyView(view.formStyle(style))
}

extension View {
    @MainActor
    func formStyle(_ style: AnyFormStyle) -> AnyView {
        switch style.style {
        case .automatic:
            return _unboxFormStyle(style: AutomaticFormStyle(), on: self)
        case .columns:
            return _unboxFormStyle(style: ColumnsFormStyle(), on: environment(\.fyreFormScrolls, false))
        case .grouped:
            return _unboxFormStyle(style: GroupedFormStyle(), on: environment(\.fyreFormScrolls, true))
        }
    }
}
