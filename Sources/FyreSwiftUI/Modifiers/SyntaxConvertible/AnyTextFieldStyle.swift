import SwiftUI

public struct AnyTextFieldStyle: SyntaxConvertible, Sendable {
    enum Style: Sendable {
        case automatic
        case plain
        case bordered
        #if !os(tvOS) && !os(watchOS)
        case roundedBorder
        #endif
        #if os(macOS)
        case squareBorder
        #endif
    }

    let style: Style

    public init?(syntax: ModifierExpr) {
        guard case .member(let base, let name) = syntax,
              base == nil else {
            return nil
        }

        switch name {
        case "automatic":
            self.style = .automatic
        case "plain":
            self.style = .plain
        case "bordered":
            guard #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) else { return nil }
            self.style = .bordered
        #if !os(tvOS) && !os(watchOS)
        case "roundedBorder":
            self.style = .roundedBorder
        #endif
        #if os(macOS)
        case "squareBorder":
            self.style = .squareBorder
        #endif
        default:
            return nil
        }
    }
}

extension View {
    @MainActor
    @ViewBuilder
    func textFieldStyle(_ style: AnyTextFieldStyle) -> some View {
        switch style.style {
        case .automatic:
            self.textFieldStyle(.automatic)
        case .plain:
            self.textFieldStyle(.plain)
        case .bordered:
            if #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
                self.textFieldStyle(.bordered)
            } else {
                self
            }
        #if !os(tvOS) && !os(watchOS)
        case .roundedBorder:
            self.textFieldStyle(.roundedBorder)
        #endif
        #if os(macOS)
        case .squareBorder:
            self.textFieldStyle(.squareBorder)
        #endif
        }
    }
}
