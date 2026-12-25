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
    fileprivate static let maxStack = 720_000

    /// The views of elements that are deeper than this are not kept, because that takes several times as much of the stack.
    private static let levelsWithKeptState = 20

    /// What one ``StyleEffect`` needs, in bytes.
    private static let effect = 1_400

    /// The root of the page.
    private(set) var page: FyreNodeID
    /// How many nodes there are from the root to this one.
    private(set) var position = 0
    /// `<vml>`, `<body>` and texts do not count. A `<body>` still takes its part of the stack.
    private(set) var levels = 0
    /// In halves of a button, such as buttons and pickers.
    private(set) var controls = 0
    /// In halves of a split view, such as tabs and split views.
    private(set) var panes = 0
    /// What the elements need without their modifiers, in bytes.
    private(set) var views = 0
    /// What the modifiers of all elements need, in bytes.
    private(set) var modifiers = 0
    /// What each modifier of this element needs, in bytes.
    private(set) var perModifier = 0

    private var stack: Int { views + modifiers }

    init(page: FyreNodeID) {
        self.page = page
    }

    @MainActor
    init(of node: FyreNode) {
        self = node.parent?.depth ?? FyreDepth(page: node.id)
        position += 1
        perModifier = 0
        guard node.kind == .element, node.tagName != "vml" else { return }
        if node.tagName != "body" { levels += 1 }
        let cost = Cost(of: node.tagName)
        controls += cost.controls
        panes += cost.panes
        views += cost.view + (allowsKeepingState ? cost.keptState : 0)
        perModifier = cost.modifier
        modifiers += stackOfModifiers(of: node)
    }

    /// What the modifiers of `node` need, in bytes.
    @MainActor
    fileprivate func stackOfModifiers(of node: FyreNode) -> Int {
        perModifier * node.numberOfModifiers + (allowsKeepingState ? Self.effect * node.numberOfEffects : 0)
    }

    /// The same with other modifiers, after styles have changed.
    @MainActor
    func countingModifiers(of node: FyreNode) -> FyreDepth {
        var depth = self
        depth.modifiers = (node.parent?.depth.modifiers ?? 0) + stackOfModifiers(of: node)
        return depth
    }

    var allowsKeepingState: Bool { levels <= Self.levelsWithKeptState }

    /// Whether an element is too deep to be drawn. `outer` is the depth of the element that has opened the sheet, the
    /// popover or the view around it, because SwiftUI draws those on a stack of their own.
    func isTooDeep(outer: FyreDepth? = nil) -> Bool {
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
                view = 5_000
                keptState = 11_000
            case "ScrollView":
                view = 11_000
                keptState = 3_000
            case "ProgressView":
                view = 20_000
            case "Group", "WebForm", "Section", "NamespaceContext", "body":
                keptState = 32_000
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

/// The most that an element of a page could need of the stack: that of the deepest element, together with the longest
/// style at each position.
///
/// While that is below the limit, no style can make an element too deep. So nobody has to count again when one changes.
struct FyrePageDepth {
    private var views = 0
    /// What the longest style at each position needs, in bytes.
    private var modifiers: [Int] = []
    private var allModifiers = 0

    var canBeTooDeep: Bool { views + allModifiers > FyreDepth.maxStack }

    /// Adds an element of the page, or one whose style has become longer.
    @MainActor
    mutating func add(_ node: FyreNode) {
        let depth = node.depth
        if depth.views > views { views = depth.views }
        let style = depth.stackOfModifiers(of: node)
        guard style > 0 else { return }
        while modifiers.count <= depth.position { modifiers.append(0) }
        let longest = modifiers[depth.position]
        guard style > longest else { return }
        modifiers[depth.position] = style
        allModifiers += style - longest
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
    /// The element that has opened the sheet, the popover or the view around this one.
    @Entry var fyreOpener: FyreNode?
}
