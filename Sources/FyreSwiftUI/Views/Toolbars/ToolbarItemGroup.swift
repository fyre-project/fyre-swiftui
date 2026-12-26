//
//  ToolbarItemGroup.swift
//  FyreSwiftUI
//

import SwiftUI

/// Toolbar element for placing multiple items.
struct ToolbarItemGroup: ToolbarContent {
    let node: FyreNode
    var session: FyreTabSession?

    @Environment(\.navigationTransitionNamespace) private var transitionNamespace

    var placement: ToolbarItemPlacement {
        node.attributeValue(for: "placement", strategy: ToolbarItemPlacementParseStrategy()) ?? .automatic
    }

    var body: some ToolbarContent {
        let modifiers = node.elementModifiers(session: session)
        group
            .fyreTransitionSource(modifiers, in: transitionNamespace)
            .fyreSharedBackground(modifiers)
            .fyreVisibilityPriority(modifiers)
            .fyreContentMargins(modifiers)
            .fyreAxisBehavior(modifiers)
    }

    @ToolbarContentBuilder
    private var group: some ToolbarContent {
        if node.hasTemplate("label") {
            SwiftUI.ToolbarItemGroup(placement: placement) {
                node.childrenViews(in: "content", default: true)
                    .modifier(FyreUnwrappedElementModifier(node: node))
                    .modifier(PagePointerModifier(session: session, isInToolbar: true))
            } label: {
                node.childrenViews(in: "label")
                    .disabled(node.isDisabled)
            }
        } else {
            SwiftUI.ToolbarItemGroup(placement: placement) {
                node.childrenViews(in: "content", default: true)
                    .modifier(FyreUnwrappedElementModifier(node: node))
                    .modifier(PagePointerModifier(session: session, isInToolbar: true))
            }
        }
    }
}

struct ToolbarItemPlacementParseStrategy: ParseStrategy, Sendable {
    func parse(_ value: String) throws -> ToolbarItemPlacement {
        let name = FyreContainerParsing.normalizeToken(value)
        switch name {
        case "automatic":
            return .automatic
        #if !os(watchOS)
        case "principal":
            return .principal
        case "navigation":
            return .navigation
        #endif
        case "primaryAction":
            return .primaryAction
        #if !os(tvOS) && !os(watchOS)
        case "secondaryAction":
            return .secondaryAction
        #endif
        #if !os(watchOS)
        case "status":
            return .status
        #endif
        case "confirmationAction":
            return .confirmationAction
        case "cancellationAction":
            return .cancellationAction
        case "destructiveAction":
            return .destructiveAction
        #if os(iOS) || os(macOS)
        case "keyboard":
            return .keyboard
        #endif
        #if !os(macOS)
        case "topBarLeading", "navigationBarLeading":
            return .topBarLeading
        case "topBarTrailing", "navigationBarTrailing":
            return .topBarTrailing
        case "bottomBar":
            return .bottomBar
        #endif
        #if os(visionOS)
        case "bottomOrnament":
            return .bottomOrnament
        #endif
        #if os(iOS)
        case "title":
            return .title
        case "largeTitle":
            return .largeTitle
        case "subtitle":
            return .subtitle
        case "largeSubtitle":
            return .largeSubtitle
        #endif
        default:
            throw FyreContainerParseError.invalidValue(value)
        }
    }
}
