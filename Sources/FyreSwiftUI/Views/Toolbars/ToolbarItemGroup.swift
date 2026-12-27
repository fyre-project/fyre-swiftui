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
        node.words(for: "placement", ToolbarItemPlacementParseStrategy(), session: session) ?? .automatic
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

struct ToolbarItemPlacementParseStrategy: PlainWords {
    static let expected = "a placement such as primaryAction"
    /// Those that only some systems have.
    private static let places: Set = [
        "principal", "navigation", "secondaryAction", "status", "keyboard", "topBarLeading", "navigationBarLeading", "topBarTrailing",
        "navigationBarTrailing", "bottomBar", "bottomOrnament", "title", "largeTitle", "subtitle", "largeSubtitle",
    ]

    func parse(_ value: String) throws -> ToolbarItemPlacement {
        switch value.word {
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
        case let place where Self.places.contains(place):
            // Another system has it.
            return .automatic
        default:
            throw PlainWordsError.unknown
        }
    }
}
