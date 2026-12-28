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
/// * `selection`, or its alias `value` - Any color of CSS, such as `#1a2b3c` or `rebeccapurple`.
/// * `supportsOpacity` - Enables transparent color selection (defaults to `true`).
struct ColorPicker: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var supportsOpacity: Bool {
        node.explicitBool(for: "supportsOpacity", session: session ?? fyreContext.session) ?? true
    }

    private var color: Binding<CGColor> {
        Binding(
            get: {
                guard case let .color(cssValue) = node.controlState,
                      let (red, green, blue, alpha) = FyreCSSColor.parseRGBA(from: cssValue) else {
                    return CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
                }
                return CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
            },
            set: { newValue in
                let cssValue = FyreCSSColor.cssValue(from: newValue)
                guard !node.isDisabled, node.controlState != .color(cssValue: cssValue) else { return }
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
