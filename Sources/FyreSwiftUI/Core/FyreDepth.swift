import SwiftUI
import FyreBridge

/// How deep an element is in its page, and about what the views down to it cost.
///
/// SwiftUI draws every element inside the one around it. The main thread of an iPhone has 1 MB for its stack, and an app
/// that needs more crashes. Some elements also take twice the time with every level or two. So an element that is too
/// deep is not drawn.
struct FyreDepth: Equatable {
    /// How many elements can be inside each other (client-spec 4.4).
    static let maxLevels = 50

    /// How many buttons can be inside each other. With 28 of them, the app hangs for a minute.
    static let maxButtons = 12

    /// The rest of the 1 MB is for the views of the app around the page, and for the system.
    private static let maxStack = 850_000

    /// The views of elements that are deeper than this are not kept, because that takes twice as much of the stack.
    private static let levelsWithKeptState = 20

    /// The root of the page.
    private(set) var page: FyreNodeID
    /// `<vml>`, `<body>` and texts do not count.
    private(set) var levels = 0
    private(set) var time = 0
    /// In bytes.
    private(set) var stack = 0

    init(page: FyreNodeID) {
        self.page = page
    }

    @MainActor
    init(of node: FyreNode) {
        self = node.parent?.depth ?? FyreDepth(page: node.id)
        guard node.kind == .element, node.tagName != "vml", node.tagName != "body" else { return }
        levels += 1
        let cost = Cost(of: node.tagName)
        time += cost.time
        stack += cost.view + (allowsKeepingState ? cost.keptState : 0)
            + cost.modifier * (node.resolvedStyleStatements?.count ?? 0)
    }

    var allowsKeepingState: Bool { levels <= Self.levelsWithKeptState }

    /// Whether an element is too deep to be drawn. `outer` is the element that has opened the sheet, the popover or the
    /// view around it, because SwiftUI draws those on a stack of their own.
    func isTooDeep(outer: FyreDepth?) -> Bool {
        let outer = outer.flatMap { $0.page == page ? $0 : nil }
        return levels - (outer?.levels ?? 0) > Self.maxLevels
            || time - (outer?.time ?? 0) > 2 * Self.maxButtons
            || stack - (outer?.stack ?? 0) > Self.maxStack
    }

    /// What one more element around another costs at most, measured in release builds on macOS 27.
    private struct Cost {
        /// Bytes of the stack.
        var view = 14_000
        /// What is added when the view is kept.
        var keptState = 10_000
        /// For each modifier.
        var modifier = 700
        /// Only for elements that take twice the time with every level or two. The unit is half a button.
        var time = 0

        init(of tagName: String) {
            switch tagName {
            case "VStack", "HStack", "ZStack", "Grid", "GridRow", "ViewThatFits":
                view = 8_000
            case "Group", "Section", "NamespaceContext":
                keptState = 26_000
                modifier = 1_800
            case "TextField", "SecureField":
                view = 18_000
            case "DisclosureGroup":
                view = 39_000
                keptState = 0
            case "NavigationLink":
                view = 39_000
                keptState = 0
                time = 2
            case "NavigationStack":
                time = 1
            case "Button", "Link", "Toggle", "Slider", "DatePicker", "ContentUnavailableView":
                time = 2
            case "HSplitView", "VSplitView", "TabView":
                time = 4
            case "Picker":
                time = 5
            case "NavigationSplitView":
                time = 9
            default:
                break
            }
        }
    }
}

extension FyreNode {
    /// How many elements of the page are inside each other where it is deepest.
    var levelsOfPage: Int {
        var levels = 0
        var stack = [root]
        while let node = stack.popLast() {
            levels = max(levels, node.depth.levels)
            stack += node.rawChildren
        }
        return levels
    }

    /// The three elements around this one, from the inside to the outside.
    var nearestAncestors: String {
        sequence(first: self, next: \.parent).dropFirst().prefix(3).map(FyreDiagnostics.describe).joined(separator: " in ")
    }
}

extension EnvironmentValues {
    /// How deep the element is that has opened the sheet, the popover or the view around this one.
    @Entry var fyreOuterDepth: FyreDepth?
}
