//
//  EditButton.swift
//  FyreSwiftUI
//

#if os(iOS) || os(visionOS)
import SwiftUI
import FyreBridge

/// Toggles SwiftUI `EditMode` for surrounding editable `<List>` views on iOS, iPadOS and visionOS.
struct EditButton: View {
    let node: FyreNode

    init(node: FyreNode) {
        self.node = node
    }

    var body: some View {
        SwiftUI.EditButton()
    }
}
#endif
