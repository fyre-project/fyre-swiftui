//
//  FyreTabStyle.swift
//  FyreSwiftUI
//

import SwiftUI

/// What the modifiers of a tab need from the tab view around it.
struct FyreTabContext {
    let element: FyreElementContext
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
extension TabContent<String> {
    /// A modifier with branches names what it modifies once in each branch. So each one gets an erased tab: otherwise
    /// the types multiply, and the compiler does not finish.
    private var erased: AnyTabContent<String> { AnyTabContent(self) }

    func fyreModifiers(
        _ modifiers: [any FyreElementModifier], of node: FyreNode, in tabs: FyreTabContext?
    ) -> AnyTabContent<String> {
        fyreAccessibility(modifiers).erased
            .fyreSpringLoading(modifiers).erased
            .fyreContextMenu(modifiers, of: node, in: tabs).erased
            .fyreSwipeActions(modifiers, of: node, in: tabs).erased
            .fyreSectionActions(modifiers, of: node, in: tabs).erased
            .fyrePopover(modifiers, of: node, in: tabs).erased
            .fyreDraggable(modifiers).erased
            .fyreDropDestination(modifiers, of: node, in: tabs).erased
            .fyreCustomization(modifiers)
            .fyreModifiersSinceOS27(modifiers).erased
    }

    /// Where the tab is, and what the user can do to it.
    private func fyreCustomization(_ modifiers: [any FyreElementModifier]) -> AnyTabContent<String> {
        var tab = fyreCustomizationID(modifiers).erased.fyrePlacement(modifiers).erased
        #if os(iOS) || os(macOS) || os(visionOS)
        // A style can say these once for each of the three places, and SwiftUI puts them together.
        let visibility = modifiers.compactMap { $0 as? DefaultVisibilityModifier }.suffix(3)
        let behavior = modifiers.compactMap { $0 as? TabCustomizationBehaviorModifier }.suffix(3)
        // Always three of each, so that the tab keeps its identity when the style says one more.
        for place in 0..<3 {
            tab = tab.fyreDefaultVisibility(visibility.dropFirst(place).first).erased
                .fyreCustomizationBehavior(behavior.dropFirst(place).first).erased
        }
        #endif
        return tab
    }

    @TabContentBuilder<String>
    private func fyreCustomizationID(_ modifiers: [any FyreElementModifier]) -> some TabContent<String> {
        if case .customizationID(let id)? = modifiers.last(CustomizationIDModifier.self) {
            customizationID(id)
        } else {
            self
        }
    }

    @TabContentBuilder<String>
    private func fyrePlacement(_ modifiers: [any FyreElementModifier]) -> some TabContent<String> {
        if case .tabPlacement(let placement)? = modifiers.last(TabPlacementModifier.self) {
            tabPlacement(placement)
        } else {
            self
        }
    }

    #if os(iOS) || os(macOS) || os(visionOS)
    @TabContentBuilder<String>
    private func fyreDefaultVisibility(_ call: DefaultVisibilityModifier?) -> some TabContent<String> {
        if case .defaultVisibility(let visibility, let places)? = call {
            switch places.count {
            case 0: defaultVisibility(visibility)
            case 1: defaultVisibility(visibility, for: places[0])
            case 2: defaultVisibility(visibility, for: places[0], places[1])
            default: defaultVisibility(visibility, for: places[0], places[1], places[2])
            }
        } else {
            self
        }
    }

    @TabContentBuilder<String>
    private func fyreCustomizationBehavior(_ call: TabCustomizationBehaviorModifier?) -> some TabContent<String> {
        if case .customizationBehavior(let behavior, let places)? = call {
            switch places.count {
            case 0: customizationBehavior(behavior)
            case 1: customizationBehavior(behavior, for: places[0])
            case 2: customizationBehavior(behavior, for: places[0], places[1])
            default: customizationBehavior(behavior, for: places[0], places[1], places[2])
            }
        } else {
            self
        }
    }
    #endif

    /// Unlike the other modifiers, these two can be there and do nothing, so they need no branches.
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

    @TabContentBuilder<String>
    private func fyreSpringLoading(_ modifiers: [any FyreElementModifier]) -> some TabContent<String> {
        if case .springLoadingBehavior(let behavior)? = modifiers.last(SpringLoadingBehaviorModifier.self) {
            springLoadingBehavior(behavior)
        } else {
            self
        }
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

    @TabContentBuilder<String>
    private func fyreSwipeActions(
        _ modifiers: [any FyreElementModifier], of node: FyreNode, in tabs: FyreTabContext?
    ) -> some TabContent<String> {
        #if os(iOS) || os(macOS) || os(visionOS)
        if let tabs, case .swipeActions(let edge, let allowsFullSwipe, let content, _)? =
            modifiers.last(SwipeActionsModifier.self)
        {
            swipeActions(edge: edge, allowsFullSwipe: allowsFullSwipe) {
                tabs.element.view(content, of: node).fyreItemEnvironment()
            }
        } else {
            self
        }
        #else
        self
        #endif
    }

    @TabContentBuilder<String>
    private func fyreSectionActions(
        _ modifiers: [any FyreElementModifier], of node: FyreNode, in tabs: FyreTabContext?
    ) -> some TabContent<String> {
        #if !os(watchOS)
        if let tabs, case .sectionActions(let content)? = modifiers.last(SectionActionsModifier.self) {
            sectionActions { tabs.element.view(content, of: node) }
        } else {
            self
        }
        #else
        self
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

    @TabContentBuilder<String>
    private func fyreDraggable(_ modifiers: [any FyreElementModifier]) -> some TabContent<String> {
        #if os(iOS) || os(macOS) || os(visionOS)
        if #available(iOS 18.1, macOS 15.1, visionOS 2.1, *) {
            switch modifiers.last(DraggableModifier.self) {
            case .draggable(.text(let text), _)?: draggable(text)
            case .draggable(.address(let address), _)?: draggable(address)
            case .draggable(.image(let image), _)?: draggable(image)
            case .containerItem?, nil: self
            }
        } else {
            self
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
    private func fyreModifiersSinceOS27(_ modifiers: [any FyreElementModifier]) -> some TabContent<String> {
        if #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            fyreHelp(modifiers).fyreDefaultSectionExpansion(modifiers)
        } else {
            self
        }
    }

    @available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @TabContentBuilder<String>
    private func fyreHelp(_ modifiers: [any FyreElementModifier]) -> some TabContent<String> {
        if case .help(let text)? = modifiers.last(HelpModifier.self) {
            help(text)
        } else {
            self
        }
    }

    @available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @TabContentBuilder<String>
    private func fyreDefaultSectionExpansion(_ modifiers: [any FyreElementModifier]) -> some TabContent<String> {
        if case .defaultSectionExpansion(let expansion)? = modifiers.last(DefaultSectionExpansionModifier.self) {
            defaultSectionExpansion(expansion)
        } else {
            self
        }
    }
}
