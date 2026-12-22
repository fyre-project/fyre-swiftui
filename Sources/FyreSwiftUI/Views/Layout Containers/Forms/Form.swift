//
//  Form.swift
//  FyreSwiftUI
//

import SwiftUI

/// A container for grouping labeled form controls in a consistent style.
struct Form: View {
    let node: FyreNode

    var body: some View {
        SwiftUI.Form {
            FyreRows(parent: node, container: FyreRowContainer(isForm: true), isEditable: false)
        }
        .modifier(FyreScrollContainer(node: node))
    }
}
