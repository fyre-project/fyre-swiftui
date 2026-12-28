import SwiftUI

/// Applies what a style says to the list or lazy stack around a row, such as `listRowBackground`. The stack in the row
/// would keep it to itself.
///
/// It always applies all of these modifiers, so that a row stays the same view when its style changes, and a list knows
/// from the type that a row is one view.
struct FyreRowStyle<Picture: FyreDragPicture>: ViewModifier {
    let row: FyreNode
    let container: FyreRowContainer
    /// The view of the row, if its Swift code can have such a style too.
    private var view: _VariadicView.Children.Element?

    @Environment(ModifierParser.self) private var modifierParser: ModifierParser?
    @Environment(\.fyreContext) private var fyreContext

    init(row: FyreNode, container: FyreRowContainer) {
        self.row = row
        self.container = container
    }

    /// The same with the style in the Swift code of `view`.
    func passingOn(_ view: _VariadicView.Children.Element?) -> FyreRowStyle {
        var style = self
        style.view = view
        return style
    }

    func body(content: Content) -> some View {
        let values = values
        content
            .listRowBackground(values.background)
            .listRowInsets(values.insets, edges: values.edgeInsets)
            .listItemTint(values.itemTint)
            .deleteDisabled(values.isDeleteDisabled)
            .moveDisabled(values.isMoveDisabled)
            .selectionDisabled(values.isSelectionDisabled)
            #if os(macOS)
            .tag(FyreLinkInList(container.followsLinks ? row.linkInRow : nil))
            .environment(\.fyreRow, values.isSelectionDisabled || container.isSelectable && row.rowValue == nil ? nil : row)
            #endif
            .itemProvider(values.itemProvider)
            #if os(iOS) || os(macOS) || os(visionOS)
            .listRowSeparator(values.topSeparator, edges: .top)
            .listRowSeparator(values.bottomSeparator, edges: .bottom)
            .listRowSeparatorTint(values.topSeparatorTint, edges: .top)
            .listRowSeparatorTint(values.bottomSeparatorTint, edges: .bottom)
            #endif
            #if os(visionOS)
            .listRowHoverEffect(values.hoverEffect)
            .listRowHoverEffectDisabled(values.isHoverEffectDisabled)
            #endif
            #if os(watchOS)
            .listRowPlatterColor(values.platterColor)
            #endif
            .zIndex(values.zIndex)
            .modifier(Picture(values.dragPreview))
    }

    /// As in SwiftUI, a row without a tag of its own has the one of the `<DisclosureGroup>` around it.
    private var isWithoutTag: Bool {
        row.rowValue == nil && view?.stringTag == nil
            && !container.groups.contains { $0.tagName == "DisclosureGroup" && $0.rowValue != nil }
    }

    /// For SwiftUI the innermost modifier counts. So the ones further inside replace the values of the others.
    private var values: Values {
        var values = Values()
        values.isSelectionDisabled = container.followsLinks ? row.linkInRow == nil : isWithoutTag
        for node in container.groups + [row] where node.hasEffectiveStyle {
            let parsed = (modifierParser ?? fyreContext.modifierParser)?.parse(for: node)
                ?? ModifierParser.parseStatic(for: node)
            for modifier in parsed.modifiers.reversed() {
                if let modifier = modifier.viewModifier?.modifier {
                    values.take(modifier, of: node, in: fyreContext)
                }
            }
        }
        if let view { values.take(view) }
        return values
    }
}

/// What is under the pointer while people drag a row, if that is not the row itself.
///
/// The kind of container decides that with a type. With a condition around each row, a list with 20,000 rows takes seconds to open.
protocol FyreDragPicture: ViewModifier {
    init(_ preview: FyreDragPreview?)
}

/// The row itself, or what its element says without the list.
struct NoDragPicture: FyreDragPicture {
    init(_ preview: FyreDragPreview?) {}

    func body(content: Content) -> some View { content }
}

#if os(macOS)
/// A list on a Mac asks each row for its preview, as for what the row offers. The stack in the row would keep it to itself.
///
/// The empty text here never counts, because the `itemProvider` of the row is further inside, also if it offers nothing. This is only for lists: in
/// a lazy stack, it would let people drag every row.
struct ListDragPicture: FyreDragPicture {
    private let preview: FyreDragPreview?

    init(_ preview: FyreDragPreview?) { self.preview = preview }

    func body(content: Content) -> some View { content.draggable("") { preview } }
}
#else
typealias ListDragPicture = NoDragPicture
#endif

/// The view that `draggable` names as its `preview`.
struct FyreDragPreview: View {
    let reference: ViewReference
    /// The element with the `draggable`.
    let node: FyreNode
    let context: FyreRenderContext

    var body: some View {
        if let session = context.session {
            reference
                .environment(node)
                .fyreSessionEnvironment(session, namespace: context.namespace)
                .environment(\.fyreContext, context.withNode(node))
                .environment(\.fyreIsFrozenSnapshot, context.isFrozenSnapshot)
        }
    }
}

extension View {
    fileprivate func listRowInsets(_ insets: EdgeInsets?, edges: [Edge: CGFloat]) -> some View {
        listRowInsets(insets)
            .listRowInsets(.top, edges[.top])
            .listRowInsets(.leading, edges[.leading])
            .listRowInsets(.bottom, edges[.bottom])
            .listRowInsets(.trailing, edges[.trailing])
    }
}

/// Without a style, they are what SwiftUI has without the modifiers.
@MainActor
private struct Values {
    var background: AnyView?
    var insets: EdgeInsets?
    var edgeInsets: [Edge: CGFloat] = [:]
    var itemTint: ListItemTint?
    var isDeleteDisabled = false
    var isMoveDisabled = false
    var isSelectionDisabled = false
    var itemProvider: (() -> NSItemProvider?)?
    var dragPreview: FyreDragPreview?
    var topSeparator = Visibility.automatic
    var bottomSeparator = Visibility.automatic
    var topSeparatorTint: Color?
    var bottomSeparatorTint: Color?
    #if os(visionOS)
    var hoverEffect: HoverEffect?
    var isHoverEffectDisabled = false
    #endif
    #if os(watchOS)
    var platterColor: Color?
    #endif
    var zIndex = 0.0

    mutating func take(_ modifier: any ViewModifier, of node: FyreNode, in context: FyreRenderContext) {
        switch modifier {
        case let modifier as ListRowBackgroundModifier:
            background = modifier.background.map {
                AnyView($0.environment(node).environment(\.fyreContext, context.withNode(node)))
            }
        // As in SwiftUI, the innermost of all the insets counts for each edge.
        case .listRowInsets(let insets) as ListRowInsetsModifier:
            self.insets = insets
            if insets != nil { edgeInsets = [:] }
        case .edges(let edges, let length) as ListRowInsetsModifier:
            if let insets {
                edgeInsets = [.top: insets.top, .leading: insets.leading, .bottom: insets.bottom, .trailing: insets.trailing]
                self.insets = nil
            }
            for edge in Edge.allCases where edges.contains(Edge.Set(edge)) { edgeInsets[edge] = length }
        case .listItemTintColor(let color) as ListItemTintModifier:
            itemTint = color.map { .fixed($0) }
        case .listItemTintStyle(let tint) as ListItemTintModifier:
            itemTint = tint
        case .deleteDisabled(let isDisabled) as DeleteDisabledModifier:
            isDeleteDisabled = isDisabled
        case .moveDisabled(let isDisabled) as MoveDisabledModifier:
            isMoveDisabled = isDisabled
        case .selectionDisabled(let isDisabled as Bool) as SelectionDisabledModifier:
            isSelectionDisabled = isDisabled
        case let modifier as SystemModifier<ItemProviderModifier>:
            itemProvider = context.session?.isLifecycleScreen == true ? nil : modifier.modifier.action(in: context.withNode(node))
        #if os(macOS)
        // In SwiftUI, `draggable` also tells the list what its row offers, and a Mac only asks for that. On other systems, the view itself
        // offers it.
        case let modifier as SystemModifier<DraggableModifier>:
            guard case .draggable(let payload, let preview) = modifier.modifier else { break }
            let page = context.withNode(node)
            itemProvider = context.session?.isLifecycleScreen == true ? nil : { payload.itemProvider(in: page) }
            // Without such an element, the picture would be empty.
            dragPreview = preview.flatMap { preview in
                preview.reference.map { node.hasTemplate($0) } == true ? FyreDragPreview(reference: preview, node: node, context: context) : nil
            }
        #endif
        case .listRowSeparator(let visibility, let edges) as ListRowSeparatorModifier:
            if edges.contains(.top) { topSeparator = visibility }
            if edges.contains(.bottom) { bottomSeparator = visibility }
        case .listRowSeparatorTint(let color, let edges) as ListRowSeparatorTintModifier:
            if edges.contains(.top) { topSeparatorTint = color }
            if edges.contains(.bottom) { bottomSeparatorTint = color }
        case .zIndex(let zIndex) as ZIndexModifier:
            self.zIndex = zIndex
        default:
            #if os(visionOS)
            if case .listRowHoverEffect(let effect) = modifier as? ListRowHoverEffectModifier { hoverEffect = effect }
            if case .listRowHoverEffectDisabled(let isDisabled) = modifier as? ListRowHoverEffectDisabledModifier {
                isHoverEffectDisabled = isDisabled
            }
            #endif
            #if os(watchOS)
            if case .listRowPlatterColor(let color) = modifier as? ListRowPlatterColorModifier { platterColor = color }
            #endif
        }
    }

    /// Takes over what `view` says to the list around it.
    mutating func take(_ view: _VariadicView.Children.Element) {
        read("ListRowBackgroundTraitKey", of: view, into: &background)
        read("ListRowInsetsTraitKey", of: view, into: &insets)
        read("ListItemTintTraitKey", of: view, into: &itemTint)
        read("IsDeleteDisabledTraitKey", of: view, into: &isDeleteDisabled)
        read("IsMoveDisabledTraitKey", of: view, into: &isMoveDisabled)
        read("ItemProviderTraitKey", of: view, into: &itemProvider)
        read("ZIndexTraitKey", of: view, into: &zIndex)
        #if os(visionOS)
        read("ListRowHoverEffectTraitKey", of: view, into: &hoverEffect)
        #endif
        #if os(watchOS)
        read("ListRowPlatterColorTraitKey", of: view, into: &platterColor)
        #endif
        if let isEnabled = view.trait("IsSelectionEnabledTraitKey") as? Bool {
            isSelectionDisabled = !isEnabled
        }
        #if os(visionOS)
        if let isEnabled = view.trait("ListRowHoverEffectEnabledTraitKey") as? Bool {
            isHoverEffectDisabled = !isEnabled
        }
        #endif
        if let edges = view.trait("OptionalListRowInsetsTraitKey").map(Mirror.init(reflecting:)) {
            edgeInsets[.top] = edges.descendant("top") as? CGFloat
            edgeInsets[.leading] = edges.descendant("leading") as? CGFloat
            edgeInsets[.bottom] = edges.descendant("bottom") as? CGFloat
            edgeInsets[.trailing] = edges.descendant("trailing") as? CGFloat
        }
        // tvOS and watchOS have no separators.
        #if os(iOS) || os(macOS) || os(visionOS)
        if let separators = view.trait("ListSeparatorConfiguration", "RowKey").map(Mirror.init(reflecting:)) {
            topSeparator = separators.descendant("top", "visibility") as? Visibility ?? topSeparator
            bottomSeparator = separators.descendant("bottom", "visibility") as? Visibility ?? bottomSeparator
            topSeparatorTint = separators.descendant("top", "color") as? Color
            bottomSeparatorTint = separators.descendant("bottom", "color") as? Color
        }
        #endif
    }

    private func read<Value>(_ name: String, of view: _VariadicView.Children.Element, into value: inout Value) {
        if let new = view.trait(name) as? Value { value = new }
    }
}

extension _VariadicView.Children.Element {
    /// The text that a `tag` in the Swift code of this view gives it.
    @MainActor
    var stringTag: String? {
        trait("TagValueTraitKey", generic: "ySSG").flatMap { Mirror(reflecting: $0).descendant("tagged") as? String }
    }

    /// What this view says to the container around it, by the name of its type in SwiftUI.
    ///
    /// These types are not public. Without one of them, a style in Swift code has no effect, and all else works.
    @MainActor
    fileprivate func trait(_ name: String..., generic: String = "") -> Any? {
        func value<Key: _ViewTraitKey>(of key: Key.Type) -> Any { self[key] }
        let mangledName = "7SwiftUI" + name.map { "\($0.utf8.count)\($0)V" }.joined() + generic
        guard let key = _typeByName(mangledName) as? any _ViewTraitKey.Type else { return nil }
        return value(of: key)
    }
}
