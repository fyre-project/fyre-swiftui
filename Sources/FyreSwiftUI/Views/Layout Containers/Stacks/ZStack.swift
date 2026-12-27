//
//  ZStack.swift
//  FyreSwiftUI
//

import SwiftUI

/// A container that lays out elements on top of each other, back to front.
struct ZStack: View {
    let node: FyreNode
    let session: FyreTabSession?

    private var alignment: Alignment {
        node.words(for: "alignment", AlignmentParseStrategy(), session: session) ?? .center
    }

    var body: some View {
        SwiftUI.ZStack(alignment: alignment) {
            node.childrenViews()
        }
    }
}
