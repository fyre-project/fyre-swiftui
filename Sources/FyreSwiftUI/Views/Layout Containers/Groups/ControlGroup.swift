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
                node.childrenViews(in: "content", default: true)
            } label: {
                node.childrenViews(in: "label")
            }
        } else {
            SwiftUI.ControlGroup {
                node.childrenViews(in: "content", default: true)
            }
        }
    }
}
#endif
