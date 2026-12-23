import SwiftUI

/// Applies what a style says to the list or lazy stack around a row, such as `listRowBackground`. The stack in the row
/// would keep it to itself.
///
/// It always applies all of these modifiers, so that a row stays the same view when its style changes, and a list knows
/// from the type that a row is one view.
struct FyreRowStyle: ViewModifier {
    let row: FyreNode
    /// The `<Group>` and `<Section>` elements around the row, from the outside to the inside.
    let groups: [FyreNode]

    @Environment(ModifierParser.self) private var modifierParser: ModifierParser?
    @Environment(\.fyreContext) private var fyreContext

    func body(content: Content) -> some View {
        let values = values
        content
            .listRowBackground(values.background)
            .listRowInsets(values.insets)
            .deleteDisabled(values.isDeleteDisabled)
            .moveDisabled(values.isMoveDisabled)
            .selectionDisabled(values.isSelectionDisabled)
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
    }

    /// For SwiftUI the innermost modifier counts. So the ones further inside replace the values of the others.
    private var values: Values {
        var values = Values()
        for node in groups + [row] where node.hasEffectiveStyle {
            let parsed = (modifierParser ?? fyreContext.modifierParser)?.parse(for: node)
                ?? ModifierParser.parseStatic(for: node)
            for modifier in parsed.modifiers.reversed() {
                if let modifier = modifier.viewModifier?.modifier {
                    values.take(modifier, of: node, in: fyreContext)
                }
            }
        }
        return values
    }
}

/// Without a style, they are what SwiftUI has without the modifiers.
@MainActor
private struct Values {
    var background: AnyView?
    var insets: EdgeInsets?
    var isDeleteDisabled = false
    var isMoveDisabled = false
    var isSelectionDisabled = false
    var itemProvider: (() -> NSItemProvider?)?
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

    mutating func take(_ modifier: any RuntimeViewModifier, of node: FyreNode, in context: FyreRenderContext) {
        switch modifier {
        case let modifier as ListRowBackgroundModifier:
            background = modifier.background.map {
                AnyView($0.environment(node).environment(\.fyreContext, context.withNode(node)))
            }
        case .listRowInsets(let insets) as ListRowInsetsModifier:
            self.insets = insets
        case .deleteDisabled(let isDisabled) as DeleteDisabledModifier:
            isDeleteDisabled = isDisabled
        case .moveDisabled(let isDisabled) as MoveDisabledModifier:
            isMoveDisabled = isDisabled
        case .selectionDisabled(let isDisabled as Bool) as SelectionDisabledModifier:
            isSelectionDisabled = isDisabled
        case let modifier as SystemModifier<ItemProviderModifier>:
            itemProvider = context.session?.isLifecycleScreen == true ? nil : modifier.modifier.action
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
}
