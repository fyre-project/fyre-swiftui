//
//  ArrangementView.swift
//  FyreSwiftUI
//

import SwiftUI

#if canImport(SwiftUI, _version: 8.1)
/// Two parts that SwiftUI puts beside, above or over each other. A folding iPhone arranges them around its hinge.
@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
struct ArrangementView: View {
    let node: FyreNode

    var body: some View {
        SwiftUI.ArrangementView {
            OverlayOrder { node.childrenViews(in: "primary", default: true) }
        } secondary: {
            node.childrenViews(in: "secondary")
        }
    }
}

/// In an overlay, SwiftUI draws the first part above the second, although it comes first in the page. The geometry of
/// the page has to know that, too.
@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
private struct OverlayOrder<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.overlayArrangementZIndex) private var zIndex
    @Environment(\.fyreZOrder) private var zOrder

    var body: some View {
        content.environment(\.fyreZOrder, NodeContent.saturatingAdd(zOrder, NodeContent.zIndexOffset(from: Double(zIndex))))
    }
}
#endif
