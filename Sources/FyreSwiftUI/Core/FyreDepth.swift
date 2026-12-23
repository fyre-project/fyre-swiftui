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

    /// How many buttons can be inside each other. With 12 of them, each with a text, the app hangs for two minutes.
    static let maxButtons = 6

    /// An empty page already needs about 130 KB on an iPhone. The rest of the 1 MB is for the views of the app around the
    /// page.
    private static let maxStack = 720_000

    /// The views of elements that are deeper than this are not kept, because that takes twice as much of the stack.
    private static let levelsWithKeptState = 20

    /// The root of the page.
    private(set) var page: FyreNodeID
    /// `<vml>`, `<body>` and texts do not count. A `<body>` still takes its part of the stack.
    private(set) var levels = 0
    /// In halves of a button, such as buttons and pickers.
    private(set) var controls = 0
    /// In halves of a split view, such as tabs and split views.
    private(set) var panes = 0
    /// In bytes.
    private(set) var stack = 0

    init(page: FyreNodeID) {
        self.page = page
    }

    @MainActor
    init(of node: FyreNode) {
        self = node.parent?.depth ?? FyreDepth(page: node.id)
        guard node.kind == .element, node.tagName != "vml" else { return }
        if node.tagName != "body" { levels += 1 }
        let cost = Cost(of: node.tagName)
        controls += cost.controls
        panes += cost.panes
        stack += cost.view + (allowsKeepingState ? cost.keptState : 0)
            + cost.modifier * (node.resolvedStyleStatements?.count ?? 0)
    }

    var allowsKeepingState: Bool { levels <= Self.levelsWithKeptState }

    /// Whether an element is too deep to be drawn. `outer` is the element that has opened the sheet, the popover or the
    /// view around it, because SwiftUI draws those on a stack of their own.
    func isTooDeep(outer: FyreDepth?) -> Bool {
        let outer = outer.flatMap { $0.page == page ? $0 : nil }
        return levels - (outer?.levels ?? 0) > Self.maxLevels
            || controls - (outer?.controls ?? 0) > 2 * Self.maxButtons
            || panes - (outer?.panes ?? 0) > 2 * Self.maxButtons
            || stack - (outer?.stack ?? 0) > Self.maxStack
    }

    /// What one more element around another costs at most, measured in release builds on a Mac and on an iPhone.
    private struct Cost {
        /// Bytes of the stack.
        var view = 14_000
        /// What is added when the view is kept.
        var keptState = 10_000
        /// For each modifier.
        var modifier = 700
        /// For the elements around which SwiftUI takes two or three times as long with every level.
        var controls = 0
        var panes = 0

        init(of tagName: String) {
            switch tagName {
            case "VStack", "HStack", "ZStack", "Grid", "GridRow", "ViewThatFits":
                view = 7_000
                keptState = 8_000
                modifier = 600
            case "ScrollView":
                view = 11_000
                keptState = 3_000
            case "ProgressView":
                view = 20_000
            case "Group", "Section", "NamespaceContext", "body":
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
                controls = 2
            case "Button", "Link", "Toggle":
                controls = 2
            case "Slider", "Stepper", "DatePicker", "ContentUnavailableView":
                controls = 1
            case "Picker":
                // No picker in a picker. Without an option, the inner one would crash the app on an iPhone.
                controls = 7
            case "HSplitView", "VSplitView", "TabView":
                panes = 2
            case "NavigationStack":
                panes = 1
            case "NavigationSplitView":
                panes = 5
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
