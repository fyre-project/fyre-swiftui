//
//  ToolbarItemStyle.swift
//  FyreSwiftUI
//

import SwiftUI

/// What the style of a toolbar item says about the item itself, for both kinds of toolbar.
extension ToolbarContent {
    @ToolbarContentBuilder
    func fyreSharedBackground(_ modifiers: [any FyreElementModifier]) -> some ToolbarContent {
        #if os(iOS) || os(macOS)
        if #available(iOS 26.0, macOS 26.0, *) {
            if case .sharedBackgroundVisibility(let visibility)? =
                modifiers.last(SharedBackgroundVisibilityModifier.self)
            {
                sharedBackgroundVisibility(visibility)
            } else {
                self
            }
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ToolbarContentBuilder
    func fyreVisibilityPriority(_ modifiers: [any FyreElementModifier]) -> some ToolbarContent {
        if #available(iOS 27.0, macOS 26.1, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            if case .visibilityPriority(let priority)? = modifiers.last(VisibilityPriorityModifier.self) {
                visibilityPriority(priority)
            } else {
                self
            }
        } else {
            self
        }
    }

    @ToolbarContentBuilder
    func fyreContentMargins(_ modifiers: [any FyreElementModifier]) -> some ToolbarContent {
        if #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            if case .contentMarginsRemoved(let removed)? = modifiers.last(ContentMarginsRemovedModifier.self) {
                contentMarginsRemoved(removed)
            } else {
                self
            }
        } else {
            self
        }
    }

    @ToolbarContentBuilder
    func fyreAxisBehavior(_ modifiers: [any FyreElementModifier]) -> some ToolbarContent {
        #if canImport(SwiftUI, _version: 8.1)
        if #available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *) {
            if case .axisBehavior(let behavior)? = modifiers.last(AxisBehaviorModifier.self) {
                axisBehavior(behavior)
            } else {
                self
            }
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Makes the item the source of a zoom to the page that names it.
    @ToolbarContentBuilder
    func fyreTransitionSource(
        _ modifiers: [any FyreElementModifier],
        in namespace: Namespace.ID?
    ) -> some ToolbarContent {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            if let namespace, case .matchedTransitionSource(let id, let name)? =
                modifiers.last(MatchedTransitionSourceModifier.self)
            {
                matchedTransitionSource(id: NavigationTransitionID(namespace: name, id: id), in: namespace)
            } else {
                self
            }
        } else {
            self
        }
        #else
        self
        #endif
    }
}

extension CustomizableToolbarContent {
    @ToolbarContentBuilder
    func fyreSharedBackground(_ modifiers: [any FyreElementModifier]) -> some CustomizableToolbarContent {
        #if os(iOS) || os(macOS)
        if #available(iOS 26.0, macOS 26.0, *) {
            if case .sharedBackgroundVisibility(let visibility)? =
                modifiers.last(SharedBackgroundVisibilityModifier.self)
            {
                sharedBackgroundVisibility(visibility)
            } else {
                self
            }
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ToolbarContentBuilder
    func fyreVisibilityPriority(_ modifiers: [any FyreElementModifier]) -> some CustomizableToolbarContent {
        if #available(iOS 27.0, macOS 26.1, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            if case .visibilityPriority(let priority)? = modifiers.last(VisibilityPriorityModifier.self) {
                visibilityPriority(priority)
            } else {
                self
            }
        } else {
            self
        }
    }

    @ToolbarContentBuilder
    func fyreContentMargins(_ modifiers: [any FyreElementModifier]) -> some CustomizableToolbarContent {
        if #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            if case .contentMarginsRemoved(let removed)? = modifiers.last(ContentMarginsRemovedModifier.self) {
                contentMarginsRemoved(removed)
            } else {
                self
            }
        } else {
            self
        }
    }

    @ToolbarContentBuilder
    func fyreAxisBehavior(_ modifiers: [any FyreElementModifier]) -> some CustomizableToolbarContent {
        #if canImport(SwiftUI, _version: 8.1)
        if #available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *) {
            if case .axisBehavior(let behavior)? = modifiers.last(AxisBehaviorModifier.self) {
                axisBehavior(behavior)
            } else {
                self
            }
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ToolbarContentBuilder
    func fyreTransitionSource(
        _ modifiers: [any FyreElementModifier],
        in namespace: Namespace.ID?
    ) -> some CustomizableToolbarContent {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            if let namespace, case .matchedTransitionSource(let id, let name)? =
                modifiers.last(MatchedTransitionSourceModifier.self)
            {
                matchedTransitionSource(id: NavigationTransitionID(namespace: name, id: id), in: namespace)
            } else {
                self
            }
        } else {
            self
        }
        #else
        self
        #endif
    }
}
