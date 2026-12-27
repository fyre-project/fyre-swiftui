//
//  GlassEffectContainer.swift
//  FyreSwiftUI
//

import SwiftUI

#if !os(visionOS)

/// Container that combines and morphs sibling Liquid Glass effects.
///
/// Renders `SwiftUI.GlassEffectContainer(spacing:)`. visionOS has none.
///
/// ## Attributes
/// * `spacing` — optional non-negative finite `CGFloat` distance at which sibling glass shapes begin merging.
struct GlassEffectContainer: View {
    let node: FyreNode

    private var spacing: CGFloat? {
        Self.resolvedSpacing(for: node)
    }

    @MainActor
    static func resolvedSpacing(for node: FyreNode) -> CGFloat? {
        FyreNumberParsing.parseNonNegativeCGFloat(node.attributeValue(for: "spacing"))
    }

    var body: some View {
        SwiftUI.GlassEffectContainer(spacing: spacing) {
            node.childrenViews()
        }
    }
}
#endif
