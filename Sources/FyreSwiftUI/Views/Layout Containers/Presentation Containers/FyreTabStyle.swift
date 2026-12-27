//
//  FyreTabStyle.swift
//  FyreSwiftUI
//

import FyreBridge
import SwiftUI

/// What the modifiers of a tab need from the tab view around it.
struct FyreTabContext {
    let element: FyreElementContext
    /// The names of the tabs and sections, see ``TabView/customizationIDs(in:session:)``.
    let customizationIDs: [FyreNodeID: String]
    #if os(iOS) || os(macOS) || os(visionOS)
    let popovers: FyreTabPopovers
    /// Whether SwiftUI shows a popover as a sheet.
    let isCompact: Bool
    #endif
}

#if os(iOS) || os(macOS) || os(visionOS)
/// What the user has done with the popover of each tab. SwiftUI has no view around a tab that could keep this.
@MainActor
final class FyreTabPopovers {
    private var states: [ObjectIdentifier: FyreStyleContentState] = [:]
    private var hasAppeared = false

    func state(of tab: FyreNode, in session: FyreTabSession) -> FyreStyleContentState {
        if let state = states[ObjectIdentifier(tab)] { return state }
        let state = FyreStyleContentState()
        state.isNew = !hasAppeared
        states[ObjectIdentifier(tab)] = state
        // A form in the popover can close it.
        session.contentsOfStyles.add(state)
        return state
    }

    /// The tab view is there, as a view is with its popover. See ``FyreStyleContentState/isNew``.
    func appear() {
        hasAppeared = true
        states.values.forEach { $0.isNew = false }
    }
}

extension FyreTabContext {
    /// The binding of the popover of `tab`, and what the user has done with it.
    @MainActor
    func popover(
        _ isPresented: NodeAttributeReference<Bool>, showing content: ViewReference, of tab: FyreNode
    ) -> (binding: Binding<Bool>, state: FyreStyleContentState) {
        let session = element.session
        let state = popovers.state(of: tab, in: session)
        state.content = FyreStyleContent(
            opener: tab, session: session, isPresented: isPresented, slots: [content], isSheet: isCompact
        )
        let presented = element.isFrozen ? .constant(false) : isPresented.presentationBinding(node: tab, session: session)
        return (state.binding(to: presented, as: .modal, in: session.alerts), state)
    }
}
#endif

/// What the style of a `<Tab>` or `<TabSection>` says about the tab itself.
///
/// A tab gets a new view when the code around it takes another branch. So each modifier that can do nothing is always there.
/// SwiftUI hands down to the tabs what their section says, and such a modifier would replace it. So a tab says it again.
///
/// The others have a branch, such as a menu: with an empty one, UIKit gets a menu without items for each tab.
extension TabContent<String> {
    /// A modifier with branches names what it modifies once in each branch. So each one gets an erased tab: otherwise
    /// the types multiply, and the compiler does not finish.
    private var erased: AnyTabContent<String> { AnyTabContent(self) }

    func fyreModifiers(
        _ modifiers: [any FyreElementModifier], of node: FyreNode, in tabs: FyreTabContext?,
        below section: [any FyreElementModifier] = []
    ) -> AnyTabContent<String> {
        fyreAccessibility(modifiers)
            .fyreSpringLoading(modifiers, below: section)
            .tabPlacement(Self.placement(modifiers, below: section))
            .fyreVisibilityAndBehavior(modifiers, below: section)
            .fyreSectionActions(modifiers, of: node, in: tabs).erased
            .fyreContextMenu(modifiers, of: node, in: tabs).erased
            .fyreSwipeActions(modifiers, of: node, in: tabs)
            .fyrePopover(modifiers, of: node, in: tabs).erased
            .fyreDraggable(modifiers, of: node, in: tabs).erased
            .fyreDropDestination(modifiers, of: node, in: tabs).erased
            .fyreCustomizationID(tabs?.customizationIDs[node.id]).erased
            .fyreModifiersSinceOS27(modifiers, of: node, below: section).erased
    }

    private func fyreAccessibility(_ modifiers: [any FyreElementModifier]) -> some TabContent<String> {
        let identifier: (text: String, isEnabled: Bool) =
            switch modifiers.last(AccessibilityIdentifierModifier.self) {
            case .accessibilityIdentifierWithSwiftStringSwiftBool(let text, let isEnabled)?: (text, isEnabled)
            case .accessibilityIdentifierWithSwiftString(let text)?: (text, true)
            case nil: ("", false)
            }
        let labels: (texts: [SwiftUI.Text], isEnabled: Bool) =
            switch modifiers.last(AccessibilityInputLabelsModifier.self) {
            case .accessibilityInputLabelsWithArraySwiftUICoreTextSwiftBool(let texts, let isEnabled)?:
                (texts, isEnabled)
            case .accessibilityInputLabelsWithArraySwiftUICoreLocalizedStringKeySwiftBool(let keys, let isEnabled)?:
                (keys.map { SwiftUI.Text($0) }, isEnabled)
            case .accessibilityInputLabelsWithArrayStringSwiftBool(let strings, let isEnabled)?:
                (strings.map { SwiftUI.Text($0) }, isEnabled)
            case .accessibilityInputLabelsWithArraySwiftUICoreText(let texts)?: (texts, true)
            case .accessibilityInputLabelsWithArraySwiftUICoreLocalizedStringKey(let keys)?:
                (keys.map { SwiftUI.Text($0) }, true)
            case .accessibilityInputLabelsWithArrayString(let strings)?: (strings.map { SwiftUI.Text($0) }, true)
            case nil: ([], false)
            }
        return accessibilityIdentifier(identifier.text, isEnabled: identifier.isEnabled)
            .accessibilityInputLabels(labels.texts, isEnabled: labels.isEnabled)
    }

    private func fyreSpringLoading(
        _ modifiers: [any FyreElementModifier], below section: [any FyreElementModifier]
    ) -> some TabContent<String> {
        var behavior = SpringLoadingBehavior.automatic
        if case .springLoadingBehavior(let said)? =
            modifiers.last(SpringLoadingBehaviorModifier.self)
                ?? section.last(SpringLoadingBehaviorModifier.self)
        {
            behavior = said
        }
        return springLoadingBehavior(behavior)
    }

    private static func placement(
        _ modifiers: [any FyreElementModifier], below section: [any FyreElementModifier]
    ) -> TabPlacement {
        guard case .tabPlacement(let placement)? =
            modifiers.last(TabPlacementModifier.self) ?? section.last(TabPlacementModifier.self)
        else { return .automatic }
        return placement
    }

    @TabContentBuilder<String>
    private func fyreContextMenu(
        _ modifiers: [any FyreElementModifier], of node: FyreNode, in tabs: FyreTabContext?
    ) -> some TabContent<String> {
        #if os(iOS) || os(macOS) || os(visionOS)
        if let tabs, case .menuItems(let items)? = modifiers.last(ContextMenuModifier.self) {
            contextMenu { tabs.element.view(items, of: node).fyreItemEnvironment() }
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// SwiftUI puts several of them together, such as one for each edge, or one of the tab and one of its section.
    private func fyreSwipeActions(
        _ modifiers: [any FyreElementModifier], of node: FyreNode, in tabs: FyreTabContext?
    ) -> AnyTabContent<String> {
        #if os(iOS) || os(macOS) || os(visionOS)
        guard let tabs else { return erased }
        return modifiers.compactMap { $0 as? SwipeActionsModifier }.reduce(erased) { tab, modifier in
            guard case .swipeActions(let edge, let allowsFullSwipe, let content, _) = modifier else { return tab }
            return tab.swipeActions(edge: edge, allowsFullSwipe: allowsFullSwipe) {
                tabs.element.view(content, of: node).fyreItemEnvironment()
            }.erased
        }
        #else
        erased
        #endif
    }

    @TabContentBuilder<String>
    private func fyrePopover(
        _ modifiers: [any FyreElementModifier], of node: FyreNode, in tabs: FyreTabContext?
    ) -> some TabContent<String> {
        #if os(iOS) || os(macOS) || os(visionOS)
        if let tabs, case .isPresented(let isPresented, let anchor, let arrowEdge, let content)? =
            modifiers.last(PopoverModifier.self)
        {
            let presented = tabs.popover(isPresented, showing: content, of: node)
            popover(isPresented: presented.binding, attachmentAnchor: anchor, arrowEdge: arrowEdge) {
                tabs.element.view(content, of: node)
                    .opened(by: node)
                    .modifier(FyreDialogPresenter(
                        session: tabs.element.session, openedBy: node,
                        isOpen: { isPresented.value(on: node) && !presented.state.isClosedByUser }
                    ))
            }
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Only a section has actions, and it always has them, also none.
    @TabContentBuilder<String>
    private func fyreSectionActions(
        _ modifiers: [any FyreElementModifier], of node: FyreNode, in tabs: FyreTabContext?
    ) -> some TabContent<String> {
        #if !os(watchOS)
        if node.tagName == "TabSection" || modifiers.last(SectionActionsModifier.self) != nil {
            sectionActions {
                if let tabs, case .sectionActions(let content)? = modifiers.last(SectionActionsModifier.self) {
                    tabs.element.view(content, of: node)
                }
            }
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Where the tab is, and whether the user can move and hide it. A style can say this once for each of the three
    /// places, and SwiftUI puts them together.
    private func fyreVisibilityAndBehavior(
        _ modifiers: [any FyreElementModifier], below section: [any FyreElementModifier]
    ) -> AnyTabContent<String> {
        #if os(iOS) || os(macOS) || os(visionOS)
        var tab = erased
        // What the tab says comes first, so that it counts where both say something about a place.
        let said = [modifiers, section]
        let visibility = said.flatMap { $0.compactMap { $0 as? DefaultVisibilityModifier }.suffix(3) }
        let behavior = said.flatMap { $0.compactMap { $0 as? TabCustomizationBehaviorModifier }.suffix(3) }
        // Always as many, so that the tab keeps its view when a style says one more.
        for place in 0..<6 {
            tab = tab.fyreDefaultVisibility(visibility.dropFirst(place).first)
                .fyreCustomizationBehavior(behavior.dropFirst(place).first).erased
        }
        return tab
        #else
        erased
        #endif
    }

    #if os(iOS) || os(macOS) || os(visionOS)
    private func fyreDefaultVisibility(_ call: DefaultVisibilityModifier?) -> some TabContent<String> {
        var visibility = Visibility.automatic
        var places: [AdaptableTabBarPlacement] = []
        if case .defaultVisibility(let said, let named)? = call { (visibility, places) = (said, named) }
        // The places are variadic, and all these calls have the same type.
        return switch places.count {
        case 0: defaultVisibility(visibility)
        case 1: defaultVisibility(visibility, for: places[0])
        case 2: defaultVisibility(visibility, for: places[0], places[1])
        default: defaultVisibility(visibility, for: places[0], places[1], places[2])
        }
    }

    private func fyreCustomizationBehavior(_ call: TabCustomizationBehaviorModifier?) -> some TabContent<String> {
        var behavior = TabCustomizationBehavior.automatic
        var places: [AdaptableTabBarPlacement] = []
        if case .customizationBehavior(let said, let named)? = call { (behavior, places) = (said, named) }
        return switch places.count {
        case 0: customizationBehavior(behavior)
        case 1: customizationBehavior(behavior, for: places[0])
        case 2: customizationBehavior(behavior, for: places[0], places[1])
        default: customizationBehavior(behavior, for: places[0], places[1], places[2])
        }
    }
    #endif

    @TabContentBuilder<String>
    private func fyreDraggable(
        _ modifiers: [any FyreElementModifier], of node: FyreNode, in tabs: FyreTabContext?
    ) -> some TabContent<String> {
        #if os(iOS) || os(macOS) || os(visionOS)
        switch modifiers.last(DraggableModifier.self) {
        case .draggable(.text(let text), _)?: draggable(text)
        case .draggable(.address(let address), _)?:
            if let url = (tabs?.element.page(of: node) ?? .detached).url(address.text, as: .link) { draggable(url) } else { self }
        case .draggable(.image(let image), _)?: draggable(image)
        case .containerItem?, nil: self
        }
        #else
        self
        #endif
    }

    @TabContentBuilder<String>
    private func fyreDropDestination(
        _ modifiers: [any FyreElementModifier], of node: FyreNode, in tabs: FyreTabContext?
    ) -> some TabContent<String> {
        #if os(iOS) || os(macOS) || os(visionOS)
        if let tabs, case .dropDestination(let action, _)? = modifiers.last(DropDestinationModifier.self) {
            dropDestination(for: FyreTransferItem.self) { items in
                FyreTransferElement(node: node, session: tabs.element.session, isFrozen: tabs.element.isFrozen)
                    .receive(items, as: action)
            }
        } else {
            self
        }
        #else
        self
        #endif
    }

    @TabContentBuilder<String>
    private func fyreCustomizationID(_ id: String?) -> some TabContent<String> {
        if let id {
            customizationID(id)
        } else {
            self
        }
    }

    @TabContentBuilder<String>
    private func fyreModifiersSinceOS27(
        _ modifiers: [any FyreElementModifier], of node: FyreNode, below section: [any FyreElementModifier]
    ) -> some TabContent<String> {
        if #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            fyreHelp(modifiers, below: section).fyreDefaultSectionExpansion(modifiers, of: node)
        } else {
            self
        }
    }

    @available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
    private func fyreHelp(
        _ modifiers: [any FyreElementModifier], below section: [any FyreElementModifier]
    ) -> some TabContent<String> {
        var text = ""
        if case .help(let said)? = modifiers.last(HelpModifier.self) ?? section.last(HelpModifier.self) {
            text = said
        }
        return help(text)
    }

    /// Only a section opens and closes, and it always says how it starts.
    @available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @TabContentBuilder<String>
    private func fyreDefaultSectionExpansion(
        _ modifiers: [any FyreElementModifier], of node: FyreNode
    ) -> some TabContent<String> {
        if node.tagName == "TabSection" || modifiers.last(DefaultSectionExpansionModifier.self) != nil {
            defaultSectionExpansion(Self.expansion(modifiers))
        } else {
            self
        }
    }

    @available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
    private static func expansion(_ modifiers: [any FyreElementModifier]) -> TabSectionExpansion {
        guard case .defaultSectionExpansion(let expansion)? = modifiers.last(DefaultSectionExpansionModifier.self)
        else { return .automatic }
        return expansion
    }
}
