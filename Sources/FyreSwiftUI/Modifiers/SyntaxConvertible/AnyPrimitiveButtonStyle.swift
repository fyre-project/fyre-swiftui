import SwiftUI

struct AnyPrimitiveButtonStyle: PrimitiveButtonStyle, SyntaxConvertible, Sendable {
    // Swift 6.4.4 crashes with "Broken module found" if this is private: `ButtonStyleModifier` needs its layout because of `Glass`.
    enum Kind: Sendable {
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
        case glass(Glass?)
        case glassProminent
        #endif
        case plain
    }

    private let kind: Kind

    nonisolated init?(syntax: ModifierExpr) {
        let types = ["PrimitiveButtonStyle", "ButtonStyle"]
        #if !os(visionOS)
        // `.glass(.regular.tint(.red))`
        if let call = syntax.callValue {
            guard call.callee.memberName(allowingBases: types) == "glass", call.arguments.count == 1,
                  let glass = call.unlabeledArgument(at: 0).flatMap({ Glass(syntax: $0.expression) }) else { return nil }
            kind = .glass(glass)
            return
        }
        #endif

        switch syntax.memberName(allowingBases: types) {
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
        case "glass":
            self.kind = .glass(nil)
        case "glassProminent":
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
    func makeBody(configuration: Configuration) -> some View {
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
        case .glass(let glass?):
            button.buttonStyle(.glass(glass))
        case .glass(nil):
            button.buttonStyle(.glass)
        case .glassProminent:
            button.buttonStyle(.glassProminent)
        #endif
        case .plain:
            button.buttonStyle(.plain)
        }
    }
}
