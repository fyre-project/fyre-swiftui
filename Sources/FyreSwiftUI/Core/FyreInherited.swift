import SwiftUI

/// What an element gets from the page and from the elements around it.
///
/// SwiftUI takes time for each value that an element puts into the environment, and for each that it reads there. So this is a single one, and the
/// names below are its parts.
///
/// For a while after the start of an app, SwiftUI compares it byte by byte, and a gap between two values would always differ. So the largest
/// ones come first.
struct FyreInherited {
    // Larger than the next one on some watches.
    var groupZIndex = 0.0
    var zOrder = 0
    var opener: FyreNode?
    var pointer: PagePointer?
    var context = FyreRenderContext.detached
    /// Whether nobody can use the page now, because another one covers it.
    var isFrozenSnapshot = false
    #if os(tvOS) || os(watchOS)
    var buttonsTakeFocus = true
    #else
    var buttonsTakeFocus = false
    #endif
}

extension EnvironmentValues {
    @Entry var fyreInherited = FyreInherited()

    /// What an element hands on to all that is in it: ``fyreInherited``, and itself for `@Environment(FyreNode.self)`. For `environment(node)`, SwiftUI
    /// would make a new key path each time, and that takes longer than all the rest of it.
    var fyreHandedOn: FyreInherited {
        get { fyreInherited }
        set {
            fyreInherited = newValue
            self[FyreNode.self] = newValue.context.node
        }
    }

    /// Unified, non-trapping Fyre rendering context (defaults to ``FyreRenderContext/detached``).
    public var fyreContext: FyreRenderContext {
        get { fyreInherited.context }
        set { fyreInherited.context = newValue }
    }

    var fyreIsFrozenSnapshot: Bool {
        get { fyreInherited.isFrozenSnapshot }
        set { fyreInherited.isFrozenSnapshot = newValue }
    }

    var fyreZOrder: Int {
        get { fyreInherited.zOrder }
        set { fyreInherited.zOrder = newValue }
    }

    /// The `zIndex` in the style of a `<Group>` around an element. Every element sets a `zIndex`, which would hide the
    /// one of the group.
    var fyreGroupZIndex: Double {
        get { fyreInherited.groupZIndex }
        set { fyreInherited.groupZIndex = newValue }
    }

    /// The element that has opened the sheet, the popover or the view around this one.
    var fyreOpener: FyreNode? {
        get { fyreInherited.opener }
        set { fyreInherited.opener = newValue }
    }

    /// Whether buttons, links and most other controls can have the focus. On an Apple TV and a watch they always can, and on a Mac only while
    /// "Keyboard navigation" is on in the settings. ``PageKeyboard`` finds that out. On an iPhone and an iPad, SwiftUI never gives it to a
    /// button or a link, also not with "Full Keyboard Access".
    var fyreButtonsTakeFocus: Bool {
        get { fyreInherited.buttonsTakeFocus }
        set { fyreInherited.buttonsTakeFocus = newValue }
    }

    /// Follows the pointer in the page, or in what it has opened above itself.
    var fyrePointer: PagePointer? {
        get { fyreInherited.pointer }
        set { fyreInherited.pointer = newValue }
    }
}
