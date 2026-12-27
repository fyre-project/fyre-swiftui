//
//  VStack.swift
//  FyreSwiftUI
//

import SwiftUI

/// Container that lays out its children in a vertical line.
struct VStack: View {
    let node: FyreNode
    let session: FyreTabSession?

    private var alignment: HorizontalAlignment {
        node.words(for: "alignment", HorizontalAlignmentParseStrategy(), session: session) ?? .center
    }

    private var spacing: CGFloat? {
        FyreNumberParsing.parseFiniteCGFloat(node.attributeValue(for: "spacing"))
    }

    var body: some View {
        SwiftUI.VStack(
            alignment: alignment,
            spacing: spacing
        ) {
            node.childrenViews()
        }
    }
}
