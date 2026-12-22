import SwiftUI

public struct AnyPickerStyle: SyntaxConvertible, Sendable {
    enum Style: Sendable {
        case automatic
        case inline
        #if !os(watchOS)
        case menu
        case segmented
        case tabs
        #endif
        #if os(macOS)
        case radioGroup
        #endif
        #if os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
        case navigationLink
        #endif
        #if !os(tvOS) && !os(watchOS)
        case palette
        #endif
        #if os(iOS) || os(watchOS) || os(visionOS)
        case wheel
        #endif
    }

    let style: Style

    public init?(syntax: ModifierExpr) {
        guard case .member(let base, let name) = syntax,
              base == nil else { return nil }

        switch name {
        case "automatic":
            self.style = .automatic
        case "inline":
            self.style = .inline
        #if !os(watchOS)
        case "menu":
            self.style = .menu
        case "segmented":
            self.style = .segmented
        case "tabs":
            guard #available(iOS 27.0, macOS 27.0, tvOS 27.0, visionOS 27.0, *) else { return nil }
            self.style = .tabs
        #endif
        #if os(macOS)
        case "radioGroup":
            self.style = .radioGroup
        #endif
        #if os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
        case "navigationLink":
            self.style = .navigationLink
        #endif
        #if !os(tvOS) && !os(watchOS)
        case "palette":
            self.style = .palette
        #endif
        #if os(iOS) || os(watchOS) || os(visionOS)
        case "wheel":
            self.style = .wheel
        #endif
        default:
            return nil
        }
    }
}

@MainActor
private func _unboxPickerStyle(style: some PickerStyle, on view: some View) -> AnyView {
    AnyView(view.pickerStyle(style))
}

extension View {
    @MainActor
    func pickerStyle(_ style: AnyPickerStyle) -> AnyView {
        switch style.style {
        case .automatic:
            return _unboxPickerStyle(style: DefaultPickerStyle(), on: self)
        case .inline:
            return _unboxPickerStyle(style: InlinePickerStyle(), on: self)
        #if !os(watchOS)
        case .menu:
            return _unboxPickerStyle(style: MenuPickerStyle(), on: self)
        case .segmented:
            return _unboxPickerStyle(style: SegmentedPickerStyle(), on: self)
        case .tabs:
            if #available(iOS 27.0, macOS 27.0, tvOS 27.0, visionOS 27.0, *) {
                return _unboxPickerStyle(style: TabsPickerStyle(), on: self)
            }
            return AnyView(self)
        #endif
        #if os(macOS)
        case .radioGroup:
            return _unboxPickerStyle(style: RadioGroupPickerStyle(), on: self)
        #endif
        #if os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
        case .navigationLink:
            return _unboxPickerStyle(style: NavigationLinkPickerStyle(), on: self)
        #endif
        #if !os(tvOS) && !os(watchOS)
        case .palette:
            return _unboxPickerStyle(style: PalettePickerStyle(), on: self)
        #endif
        #if os(iOS) || os(watchOS) || os(visionOS)
        case .wheel:
            return _unboxPickerStyle(style: WheelPickerStyle(), on: self)
        #endif
        }
    }
}
