//
//  ColorPicker.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

#if os(iOS) || os(macOS) || os(visionOS)

/// Presents a system color picker when tapped.
///
/// ## Attributes
/// * `selection` / `value` - CSS color (`#RGB`, `#RGBA`, `#RRGGBB`, `#RRGGBBAA`, `rgb()`, `rgba()`, or named color).
/// * `supportsOpacity` - Enables transparent color selection (defaults to `true`).
struct ColorPicker: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var isDisabled: Bool {
        FyreControlHelpers.isDisabled(node)
    }

    private var supportsOpacity: Bool {
        node.explicitBool(for: "supportsOpacity", session: session ?? fyreContext.session) ?? true
    }

    private var currentCSSColor: String {
        guard case let .color(cssValue) = node.controlState, !cssValue.allSatisfy(\.isWhitespace) else { return "#000000" }
        return cssValue
    }

    private var color: Binding<CGColor> {
        Binding(
            get: {
                FyreCSSColor.cgColor(from: currentCSSColor, supportsOpacity: supportsOpacity)
            },
            set: { newValue in
                guard !isDisabled else { return }
                let cssValue = FyreCSSColor.cssValue(from: newValue, supportsOpacity: supportsOpacity)
                let currentNormalized = FyreCSSColor.cssValue(
                    from: FyreCSSColor.cgColor(from: currentCSSColor, supportsOpacity: supportsOpacity),
                    supportsOpacity: supportsOpacity
                )
                guard cssValue != currentNormalized else { return }
                FyreControlHelpers.editControl(
                    node,
                    state: .color(cssValue: cssValue),
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
        )
    }

    var body: some View {
        SwiftUI.ColorPicker(
            selection: color,
            supportsOpacity: supportsOpacity
        ) {
            node.childrenViews()
        }
    }
}
#endif
