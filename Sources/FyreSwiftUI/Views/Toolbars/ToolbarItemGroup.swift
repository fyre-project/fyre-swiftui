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
        node.toolbarItemPlacement(session: session)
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

extension FyreNode {
    /// Where an item of a toolbar is: its `placement`. On a Mac, `accessoryBar` is a bar of its own below the toolbar, for all items with the
    /// same `placement:id`.
    func toolbarItemPlacement(session: FyreTabSession?) -> ToolbarItemPlacement {
        #if os(macOS)
        if attributeValue(for: "placement")?.word == "accessoryBar" {
            if let id = attributeValue(for: "placement:id")?.word, !id.isEmpty { return .accessoryBar(id: id) }
            FyreDiagnostics.emit(
                code: .attr001, message: "Ignored placement=\"accessoryBar\", because it needs placement:id.",
                hint: "Give all items of the bar the same one, such as placement:id=\"filter\".",
                node: self, session: session, dedupeKey: "attr-accessory-bar:\(id)", deferSessionRecord: true
            )
            return .automatic
        }
        #endif
        return words(for: "placement", ToolbarItemPlacementParseStrategy(), session: session) ?? .automatic
    }
}

/// All placements that are only a word. `FyreNode.toolbarItemPlacement(session:)` reads `accessoryBar`, which has an `id`, and only a Mac has.
struct ToolbarItemPlacementParseStrategy: PlainWords {
    /// All of them but `accessoryBar`
    private static let places = [
        "automatic", "primaryAction", "confirmationAction", "cancellationAction", "destructiveAction", "principal", "navigation", "secondaryAction",
        "status", "keyboard", "topBarLeading", "topBarTrailing", "topBarPinnedTrailing", "bottomBar", "bottomOrnament", "title", "largeTitle",
        "subtitle", "largeSubtitle",
    ]
    private static let placesHere = places.filter { (try? Self().parse($0)) != nil }
    #if os(macOS)
    static let wordsOfSomeSystems = places
    static let expected = (placesHere + ["accessoryBar"]).listed
    #else
    static let wordsOfSomeSystems = places + ["accessoryBar"]
    static let expected = placesHere.listed
    #endif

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
        case "topBarLeading":
            return .topBarLeading
        case "topBarTrailing":
            return .topBarTrailing
        case "bottomBar":
            return .bottomBar
        #endif
        #if os(iOS) || os(visionOS)
        case "topBarPinnedTrailing":
            guard #available(iOS 27.0, visionOS 27.0, *) else { throw PlainWordsError.unknown }
            return .topBarPinnedTrailing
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
            throw PlainWordsError.unknown
        }
    }
}
