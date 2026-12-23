import SwiftUI

public struct AnyPrimitiveButtonStyle: PrimitiveButtonStyle, SyntaxConvertible, Sendable {
    private enum Kind: Sendable {
        case automatic
        case bordered
        case borderedProminent
        case borderless
        #if os(macOS)
        case accessoryBar
        case accessoryBarAction
        case link
        #endif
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
        self.init(syntax: syntax, hasGlass: FyreElementRegistry.isNativeLiquidGlassAvailable)
    }

    /// `hasGlass` says whether the system has Liquid Glass, which starts with OS 26.
    nonisolated init?(syntax: ModifierExpr, hasGlass: Bool) {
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
        #if os(macOS)
        case "accessoryBar":
            self.kind = .accessoryBar
        case "accessoryBarAction":
            self.kind = .accessoryBarAction
        case "link":
            self.kind = .link
        #endif
        #if os(tvOS)
        case "card":
            self.kind = .card
        #endif
        #if !os(visionOS)
        case "glass" where hasGlass:
            self.kind = .glass
        case "glassProminent" where hasGlass:
            self.kind = .glassProminent
        #endif
        case "plain":
            self.kind = .plain
        default:
            return nil
        }
    }

    /// Each style is set on a button of its own. `makeBody` of `.borderedProminent` has other colors on
    /// visionOS (FB26086687).
    public func makeBody(configuration: Configuration) -> some View {
        let button = SwiftUI.Button(configuration)
        switch kind {
        case .automatic:
            button.buttonStyle(.automatic)
        case .bordered:
            button.buttonStyle(.bordered)
        case .borderedProminent:
            button.buttonStyle(.borderedProminent)
        case .borderless:
            button.buttonStyle(.borderless)
        #if os(macOS)
        case .accessoryBar:
            button.buttonStyle(.accessoryBar)
        case .accessoryBarAction:
            button.buttonStyle(.accessoryBarAction)
        case .link:
            button.buttonStyle(.link)
        #endif
        #if os(tvOS)
        case .card:
            button.buttonStyle(.card)
        #endif
        #if !os(visionOS)
        case .glass:
            if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *) {
                button.buttonStyle(.glass)
            } else {
                button
            }
        case .glassProminent:
            if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *) {
                button.buttonStyle(.glassProminent)
            } else {
                button
            }
        #endif
        case .plain:
            button.buttonStyle(.plain)
        }
    }
}
