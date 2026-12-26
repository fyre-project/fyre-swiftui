//
//  ToolbarTitleMenu.swift
//  FyreSwiftUI
//

import SwiftUI

/// Toolbar element that opens a menu when the navigation title is tapped. Without children, SwiftUI fills it with commands of
/// the app, such as renaming a document.
struct ToolbarTitleMenu: CustomizableToolbarContent {
    let node: FyreNode

    @ToolbarContentBuilder
    var body: some CustomizableToolbarContent {
        if node.renderableNonTemplateChildren().isEmpty {
            SwiftUI.ToolbarTitleMenu()
        } else {
            SwiftUI.ToolbarTitleMenu {
                node.childrenViews()
                    .modifier(FyreUnwrappedElementModifier(node: node, appliesAttributes: false))
                    .disabled(node.isDisabled)
                    .fyreItemEnvironment()
            }
        }
    }
}
