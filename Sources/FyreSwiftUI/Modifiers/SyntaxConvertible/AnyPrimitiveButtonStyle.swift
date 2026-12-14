import SwiftUI

public struct AnyPrimitiveButtonStyle: PrimitiveButtonStyle, SyntaxConvertible, Sendable {
    private enum Kind: Sendable {
        case automatic
        case bordered
        case borderedProminent
        case borderless
        #if os(tvOS)
        case card
        #endif
        #if !os(visionOS)
        case glass
        case glassProminent
        #endif
        case plain
    }

    private let kind: Kind

    public nonisolated init?(syntax: ModifierExpr) {
        guard case .member(let base, let name) = syntax,
              base == nil else { return nil }

        switch name {
        case "automatic":
            self.kind = .automatic
        case "bordered":
            self.kind = .bordered
        case "borderedProminent":
            self.kind = .borderedProminent
        case "borderless":
            self.kind = .borderless
        #if os(tvOS)
        case "card":
            self.kind = .card
        #endif
        #if !os(visionOS)
        case "glass":
            self.kind = .glass
        case "glassProminent":
            self.kind = .glassProminent
        #endif
        case "plain":
            self.kind = .plain
        default:
            return nil
        }
    }

    public func makeBody(configuration: Configuration) -> some View {
        switch kind {
        case .automatic:
            AnyView(DefaultButtonStyle.automatic.makeBody(configuration: configuration))
        case .bordered:
            AnyView(BorderedButtonStyle.bordered.makeBody(configuration: configuration))
        case .borderedProminent:
            AnyView(BorderedProminentButtonStyle.borderedProminent.makeBody(configuration: configuration))
        case .borderless:
            AnyView(BorderlessButtonStyle.borderless.makeBody(configuration: configuration))
        #if os(tvOS)
        case .card:
            AnyView(CardButtonStyle.card.makeBody(configuration: configuration))
        #endif
        #if !os(visionOS)
        case .glass:
            if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *) {
                AnyView(GlassButtonStyle.glass.makeBody(configuration: configuration))
            } else {
                AnyView(BorderedButtonStyle.bordered.makeBody(configuration: configuration))
            }
        case .glassProminent:
            if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *) {
                AnyView(GlassProminentButtonStyle.glassProminent.makeBody(configuration: configuration))
            } else {
                AnyView(BorderedProminentButtonStyle.borderedProminent.makeBody(configuration: configuration))
            }
        #endif
        case .plain:
            AnyView(PlainButtonStyle.plain.makeBody(configuration: configuration))
        }
    }
}
