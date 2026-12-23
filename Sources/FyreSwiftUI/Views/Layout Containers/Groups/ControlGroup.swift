//
//  ControlGroup.swift
//  FyreSwiftUI
//

import SwiftUI

#if !os(watchOS)

/// Visual grouping of control elements.
struct ControlGroup: View {
    let node: FyreNode

    var body: some View {
        if node.hasTemplate("label") {
            SwiftUI.ControlGroup {
                content
            } label: {
                node.childrenViews(in: "label")
            }
        } else {
            SwiftUI.ControlGroup {
                content
            }
        }
    }

    private var content: some View {
        #if os(macOS)
        node.childrenViews(in: "content", default: true)
        #else
        node.childrenViews(in: "content", default: true).environment(\.fyreIsInMenu, true)
        #endif
    }
}
#endif
