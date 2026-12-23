//
//  ToolbarSpacer.swift
//  FyreSwiftUI
//

import SwiftUI

#if os(iOS) || os(macOS)

/// `<ToolbarSpacer sizing="fixed" placement="primaryAction">`, space between toolbar items. Without `sizing` it
/// takes all the room there is. Only on OS 26.
@available(iOS 26.0, macOS 26.0, *)
struct ToolbarSpacer: CustomizableToolbarContent {
    let node: FyreNode
    var session: FyreTabSession?

    private var sizing: SpacerSizing {
        node.attributeValue(for: "sizing", expected: "flexible or fixed", session: session) {
            switch $0 {
            case "flexible": SpacerSizing.flexible
            case "fixed": SpacerSizing.fixed
            default: nil
            }
        } ?? .flexible
    }

    private var placement: ToolbarItemPlacement {
        node.attributeValue(for: "placement", strategy: ToolbarItemPlacementParseStrategy()) ?? .automatic
    }

    var body: some CustomizableToolbarContent {
        SwiftUI.ToolbarSpacer(sizing, placement: placement)
    }
}
#endif
