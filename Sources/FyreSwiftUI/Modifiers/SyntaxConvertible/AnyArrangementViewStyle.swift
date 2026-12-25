import SwiftUI

#if canImport(SwiftUI, _version: 8.1)
/// `.automatic`, `.split` or `.overlay`, and the directions that a split or an overlay may use, such as
/// `.split.axes(.vertical)`.
@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
public struct AnyArrangementViewStyle: SyntaxConvertible, Sendable, Equatable {
    enum Style: Sendable, Equatable {
        case automatic
        case split(Axis.Set?)
        case overlay(Axis.Set?)
    }

    let style: Style

    public init?(syntax: ModifierExpr) {
        if case .call(let call) = syntax, case .member(let base?, "axes") = call.callee {
            guard call.arguments.count == 1, call.arguments[0].label == nil,
                  let axes = Axis.Set(syntax: call.arguments[0].expression)
            else { return nil }
            switch Self.named(base) {
            case .split(nil): style = .split(axes)
            case .overlay(nil): style = .overlay(axes)
            default: return nil
            }
        } else if let named = Self.named(syntax) {
            style = named
        } else {
            return nil
        }
    }

    /// `.split` or `SplitArrangementViewStyle()`, and the same for the others.
    private static func named(_ syntax: ModifierExpr) -> Style? {
        let styles: [(name: String, type: String, style: Style)] = [
            ("automatic", "AutomaticArrangementViewStyle", .automatic),
            ("split", "SplitArrangementViewStyle", .split(nil)),
            ("overlay", "OverlayArrangementViewStyle", .overlay(nil)),
        ]
        return styles.first { name, type, _ in
            if case .call(let call) = syntax {
                return call.arguments.isEmpty && call.isInitializerCall(for: type, allowImplicitInit: false)
            }
            return syntax.memberName(allowingBases: ["ArrangementViewStyle", type]) == name
        }?.style
    }
}

@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
extension View {
    @ViewBuilder
    func arrangementViewStyle(_ style: AnyArrangementViewStyle) -> some View {
        switch style.style {
        case .automatic: arrangementViewStyle(.automatic)
        case .split(nil): arrangementViewStyle(.split)
        case .split(let axes?): arrangementViewStyle(.split.axes(axes))
        case .overlay(nil): arrangementViewStyle(.overlay)
        case .overlay(let axes?): arrangementViewStyle(.overlay.axes(axes))
        }
    }
}
#endif
