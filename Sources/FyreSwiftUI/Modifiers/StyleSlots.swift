import SwiftUI

/// Applies the modifiers of an element that must keep its view.
///
/// SwiftUI builds a view again when the modifiers around it are of other types than before. The view then loses the
/// keyboard, its cursor and its scroll position. Here the common modifiers go into slots. A slot stays when its
/// modifier goes, with a value that changes nothing. So the types stay the same.
struct SlottedModifiers: ViewModifier {
    /// What a later style can add without a new view.
    enum Room { case none, environment, all }

    let modifiers: ArraySlice<AnyRuntimeViewModifier>
    let viewState: FyreViewState
    let room: Room

    @State private var slots = StyleSlots()

    func body(content: Content) -> some View {
        // Each `AnyView` limits how deep the types nest.
        let slotsPerView = 16
        var rest = slots.filled(with: modifiers, viewState: viewState, room: room)[...]
        var view = AnyView(content)
        while !rest.isEmpty {
            view = Self.apply(rest.prefix(slotsPerView), to: view)
            rest = rest.dropFirst(slotsPerView)
        }
        return view
    }

    private static func apply(_ slots: ArraySlice<any StyleSlot>, to view: some View) -> AnyView {
        guard let slot = slots.first else { return AnyView(view) }
        func open(_ slot: some StyleSlot) -> AnyView {
            apply(slots.dropFirst(), to: view.modifier(slot))
        }
        return open(slot)
    }
}

/// The slots around one element, from the inside to the outside.
@MainActor
private final class StyleSlots {
    private var slots: [any StyleSlot] = []

    nonisolated init() {}

    /// Returns the slots with `modifiers` in them. If they do not fit, there are new slots, and SwiftUI builds the
    /// view again.
    func filled(
        with modifiers: ArraySlice<AnyRuntimeViewModifier>, viewState: FyreViewState, room: SlottedModifiers.Room
    ) -> [any StyleSlot] {
        if !slots.isEmpty, let filled = Self.fill(slots, with: modifiers) { return filled }
        let spareSlots = Self.spareSlots(for: viewState)
        // A rule for another state can put a scale between any two modifiers. What a script adds mostly comes at the end.
        let between: [any StyleSlot] = viewState.contains(.motion) ? [StyleEffect()] : []
        let atEnd: [any StyleSlot] = switch room {
        case .none: [StyleEffect()]
        case .environment: spareSlots.filter { $0.kind == .environment }
        case .all: [StyleEffect()] + spareSlots
        }
        slots = modifiers.flatMap { between + [Self.emptySlot(for: $0.modifier, from: spareSlots)] } + atEnd
        return Self.fill(slots, with: modifiers) ?? slots
    }

    /// Room for what a later style adds, in the order in which most styles have it.
    private static func spareSlots(for viewState: FyreViewState) -> [any StyleSlot] {
        let slots: [any StyleSlot] = [
            EnvironmentSlot(), ForegroundSlot(), TintSlot(), PaddingSlot(), FrameSlot(), BackgroundSlot(),
            BackgroundShapeSlot(), ClipSlot(), OpacitySlot(), OverlaySlot(),
        ]
        // SwiftUI has no shadow that changes nothing. Under a clear one, a `NavigationSplitView` moves up.
        return viewState.contains(.scrollPosition) ? slots : slots + [ShadowSlot()]
    }

    private static func emptySlot(
        for modifier: any ViewModifier,
        from spareSlots: [any StyleSlot]
    ) -> any StyleSlot {
        // Styles rarely add these two later, and a flexible frame takes as much time as all spare slots together.
        let slots = spareSlots + [FlexibleFrameSlot(), BackgroundViewSlot(), StyleEffect()]
        return slots.first { slot in
            var slot = slot
            return slot.take(modifier)
        } ?? FixedSlot(modifier)
    }

    private static func fill(
        _ slots: [any StyleSlot],
        with modifiers: ArraySlice<AnyRuntimeViewModifier>
    ) -> [any StyleSlot]? {
        var slots = slots
        // The outermost slots in use.
        var layout = 0, drawing = 0, environment = 0
        for modifier in modifiers {
            let index = slots.indices.first { index in
                let isFarEnoughOutside = switch slots[index].kind {
                case .environment: index >= drawing
                case .layout: index >= max(layout, drawing)
                case .drawing: index >= max(layout, drawing, environment)
                }
                return isFarEnoughOutside && slots[index].take(modifier.modifier)
            }
            guard let index else { return nil }
            switch slots[index].kind {
            case .environment: environment = max(environment, index)
            case .layout: layout = index
            case .drawing: drawing = index
            }
        }
        return slots.contains { ($0 as? FixedSlot)?.isInUse == false } ? nil : slots
    }
}

private enum StyleSlotKind {
    /// Changes the environment of what is inside.
    case environment
    /// Does not depend on the environment. So it can trade places with a slot that changes it.
    case layout
    /// Can depend on the environment.
    case drawing
}

/// A place for one kind of modifier. As long as it is empty, it changes nothing.
private protocol StyleSlot: ViewModifier {
    var kind: StyleSlotKind { get }

    /// Returns `false` if `modifier` is of another kind, or if there is no room for it next to what is there.
    mutating func take(_ modifier: any ViewModifier) -> Bool
}

/// The place of a modifier that has no value that changes nothing. When it goes, the slot has to go too.
private struct FixedSlot: StyleSlot {
    let kind = StyleSlotKind.drawing
    private(set) var isInUse = false
    private var modifier: AnyRuntimeViewModifier

    init(_ modifier: any ViewModifier) {
        self.modifier = AnyRuntimeViewModifier(modifier)
    }

    func body(content: Content) -> some View {
        modifier.apply(to: content)
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        guard !isInUse, type(of: modifier) == type(of: self.modifier.modifier) else { return false }
        self.modifier = AnyRuntimeViewModifier(modifier)
        isInUse = true
        return true
    }
}

// MARK: - Environment

private struct EnvironmentSlot: StyleSlot {
    let kind = StyleSlotKind.environment
    private var changes: [(inout EnvironmentValues) -> Void] = []

    func body(content: Content) -> some View {
        content.transformEnvironment(\.self) { values in
            // The first modifier is the innermost one, which wins.
            for change in changes.reversed() { change(&values) }
        }
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        switch modifier {
        case .font(let font) as FontModifier:
            changes.append { $0.font = font }
        case .disabled(let isDisabled) as DisabledModifier:
            changes.append { $0.isEnabled = $0.isEnabled && !isDisabled }
        case .scrollDisabled(let isDisabled as Bool) as ScrollDisabledModifier:
            changes.append { $0.isScrollEnabled = $0.isScrollEnabled && !isDisabled }
        case .lineLimitWithSwiftIntOptional(let limit as Int?) as LineLimitModifier:
            changes.append { $0.lineLimit = limit }
        case .multilineTextAlignmentWithSwiftUICoreTextAlignment(let alignment) as MultilineTextAlignmentModifier:
            changes.append { $0.multilineTextAlignment = alignment }
        case .controlSize(let size) as ControlSizeModifier:
            changes.append { $0.controlSize = size }
        default:
            guard let style = Self.textStyle(modifier) else { return false }
            changes.append(style.change)
        }
        return true
    }

    /// What SwiftUI's own modifier for the style of a text changes.
    ///
    /// It needs no slot of its own, which would take time. And none of these has a value that changes nothing: `bold(false)` and `fontWeight(nil)`
    /// also take away what is around the element.
    private static func textStyle(_ modifier: any ViewModifier) -> (any EnvironmentChange)? {
        let nothing = SwiftUI.EmptyView()
        let styled: any View
        switch modifier {
        case .bold(let isActive as Bool) as BoldModifier:
            styled = nothing.bold(isActive)
        case .italic(let isActive as Bool) as ItalicModifier:
            styled = nothing.italic(isActive)
        case .fontWeight(let weight as Font.Weight?) as FontWeightModifier:
            styled = nothing.fontWeight(weight)
        case .fontWidth(let width as Font.Width?) as FontWidthModifier:
            styled = nothing.fontWidth(width)
        case .fontDesign(let design as Font.Design?) as FontDesignModifier:
            styled = nothing.fontDesign(design)
        case .monospaced(let isActive as Bool) as MonospacedModifier:
            styled = nothing.monospaced(isActive)
        case .monospacedDigit as MonospacedDigitModifier:
            styled = nothing.monospacedDigit()
        case .underline(let isActive as Bool, let pattern as SwiftUI.Text.LineStyle.Pattern, let color as Color?) as UnderlineModifier:
            styled = nothing.underline(isActive, pattern: pattern, color: color)
        case .strikethrough(let isActive as Bool, let pattern as SwiftUI.Text.LineStyle.Pattern, let color as Color?) as StrikethroughModifier:
            styled = nothing.strikethrough(isActive, pattern: pattern, color: color)
        case .kerning(let kerning as CGFloat) as KerningModifier:
            styled = nothing.kerning(kerning)
        case .tracking(let tracking as CGFloat) as TrackingModifier:
            styled = nothing.tracking(tracking)
        case .baselineOffset(let offset as CGFloat) as BaselineOffsetModifier:
            styled = nothing.baselineOffset(offset)
        case .textCase(let textCase as SwiftUI.Text.Case?) as TextCaseModifier:
            styled = nothing.textCase(textCase)
        case .textScale(let scale as SwiftUI.Text.Scale, let isEnabled as Bool) as TextScaleModifier:
            styled = nothing.textScale(scale, isEnabled: isEnabled)
        default:
            return nil
        }
        return styled as? any EnvironmentChange
    }
}

/// A modifier of SwiftUI that only changes the environment, or a view with nothing but such modifiers. If a later version of SwiftUI makes a modifier
/// in another way, it is none of these, and the element gets a ``FixedSlot`` for it.
private protocol EnvironmentChange {
    func change(_ values: inout EnvironmentValues)
}

extension _EnvironmentKeyTransformModifier: EnvironmentChange {
    fileprivate func change(_ values: inout EnvironmentValues) { transform(&values[keyPath: keyPath]) }
}

extension _EnvironmentKeyWritingModifier: EnvironmentChange {
    fileprivate func change(_ values: inout EnvironmentValues) { values[keyPath: keyPath] = value }
}

extension SwiftUI.EmptyView: EnvironmentChange {
    fileprivate func change(_ values: inout EnvironmentValues) {}
}

extension ModifiedContent: EnvironmentChange where Content: EnvironmentChange, Modifier: EnvironmentChange {
    fileprivate func change(_ values: inout EnvironmentValues) {
        // From the outside to the inside.
        modifier.change(&values)
        content.change(&values)
    }
}

/// The environment around a slot, so that the slot can put it back. `@Environment(\.self)` would miss some changes, such
/// as the one from light to dark.
final class OuterEnvironment {
    var values = EnvironmentValues()
}

/// Without a style, it puts the environment back as it was. No style that SwiftUI has changes nothing: even
/// `.foreground` changes the color of a section header.
private struct ForegroundSlot: StyleSlot {
    let kind = StyleSlotKind.environment
    private var style: AnyShapeStyle?

    @State private var outer = OuterEnvironment()

    func body(content: Content) -> some View {
        content
            .transformEnvironment(\.self) { if style == nil { $0 = outer.values } }
            .foregroundStyle(style ?? AnyShapeStyle(.foreground))
            .transformEnvironment(\.self) { outer.values = $0 }
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        guard style == nil else { return false }
        switch modifier {
        case .foregroundStyleWithAnyShapeStyle(let style) as ForegroundStyleModifier:
            self.style = style
        case .foregroundColor(let color as Color) as ForegroundColorModifier:
            style = AnyShapeStyle(color)
        default:
            return false
        }
        return true
    }
}

/// Puts the environment back like ``ForegroundSlot``.
private struct TintSlot: StyleSlot {
    let kind = StyleSlotKind.environment
    private var style: AnyShapeStyle?

    @State private var outer = OuterEnvironment()

    func body(content: Content) -> some View {
        content
            .transformEnvironment(\.self) { if style == nil { $0 = outer.values } }
            .tint(style)
            .transformEnvironment(\.self) { outer.values = $0 }
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        guard style == nil else { return false }
        switch modifier {
        case .tintWithAnyShapeStyleOptional(let style?) as TintModifier:
            self.style = style
        case .tintWithSwiftUICoreColorOptional(let color?) as TintModifier:
            style = AnyShapeStyle(color)
        default:
            return false
        }
        return true
    }
}

// MARK: - Layout

private struct PaddingSlot: StyleSlot {
    let kind = StyleSlotKind.layout
    /// Without insets, SwiftUI takes the usual ones of the platform.
    private var layout = _PaddingLayout(insets: EdgeInsets())
    private var isInUse = false

    func body(content: Content) -> some View {
        content.modifier(layout)
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        switch modifier {
        case .paddingWithSwiftUICoreEdgeInsets(let insets) as PaddingModifier:
            return add(insets)
        case .paddingWithSwiftUICoreEdgeSetCoreFoundationCGFloatOptional(let edges, let length?) as PaddingModifier:
            return add(EdgeInsets(
                top: edges.contains(.top) ? length : 0,
                leading: edges.contains(.leading) ? length : 0,
                bottom: edges.contains(.bottom) ? length : 0,
                trailing: edges.contains(.trailing) ? length : 0
            ))
        case .paddingWithSwiftUICoreEdgeSetCoreFoundationCGFloatOptional(let edges, nil) as PaddingModifier:
            guard !isInUse else { return false }
            layout = _PaddingLayout(edges: edges, insets: nil)
            isInUse = true
            return true
        case .paddingWithCoreFoundationCGFloat(let length) as PaddingModifier:
            return add(EdgeInsets(top: length, leading: length, bottom: length, trailing: length))
        default:
            return false
        }
    }

    /// One padding around another takes up as much as a single one with the sum.
    private mutating func add(_ insets: EdgeInsets) -> Bool {
        guard let sum = layout.insets else { return false }
        layout.insets = EdgeInsets(
            top: sum.top + insets.top,
            leading: sum.leading + insets.leading,
            bottom: sum.bottom + insets.bottom,
            trailing: sum.trailing + insets.trailing
        )
        isInUse = true
        return true
    }
}

private struct FrameSlot: StyleSlot {
    let kind = StyleSlotKind.layout
    private var frame: (width: CGFloat?, height: CGFloat?, alignment: Alignment)?

    func body(content: Content) -> some View {
        content.frame(width: frame?.width, height: frame?.height, alignment: frame?.alignment ?? .center)
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        guard frame == nil else { return false }
        switch modifier {
        case .frame as FrameModifier:
            frame = (nil, nil, .center)
        case .frameWithCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalSwiftUICoreAlignment(
            let width, let height, let alignment
        ) as FrameModifier:
            frame = (width, height, alignment)
        default:
            return false
        }
        return true
    }
}

private struct FlexibleFrameSlot: StyleSlot {
    let kind = StyleSlotKind.layout
    private var isInUse = false
    private var width: (min: CGFloat?, ideal: CGFloat?, max: CGFloat?) = (nil, nil, nil)
    private var height: (min: CGFloat?, ideal: CGFloat?, max: CGFloat?) = (nil, nil, nil)
    private var alignment = Alignment.center

    func body(content: Content) -> some View {
        content.frame(
            minWidth: width.min,
            idealWidth: width.ideal,
            maxWidth: width.max,
            minHeight: height.min,
            idealHeight: height.ideal,
            maxHeight: height.max,
            alignment: alignment
        )
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        // swiftlint:disable:next line_length
        guard !isInUse, case let .frameWithCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalCoreFoundationCGFloatOptionalSwiftUICoreAlignment(
            minWidth, idealWidth, maxWidth, minHeight, idealHeight, maxHeight, alignment
        ) = modifier as? FrameModifier else { return false }
        width = (minWidth, idealWidth, maxWidth)
        height = (minHeight, idealHeight, maxHeight)
        self.alignment = alignment
        isInUse = true
        return true
    }
}

private struct ClipSlot: StyleSlot {
    let kind = StyleSlotKind.layout
    private var shape: AnyShape?
    private var fill = FillStyle()

    func body(content: Content) -> some View {
        // SwiftUI leaves out a clip without an end. One that is only very large would add a layer to the screen.
        content.clipShape(shape ?? AnyShape(Path(CGRect.infinite)), style: fill)
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        guard shape == nil else { return false }
        switch modifier {
        case .clipShape(let shape, let fill) as ClipShapeModifier:
            self.shape = shape
            self.fill = fill
        case .clipped(let isAntialiased) as ClippedModifier:
            shape = AnyShape(SwiftUI.Rectangle())
            fill = FillStyle(antialiased: isAntialiased)
        case .cornerRadius(let radius as CGFloat, let isAntialiased as Bool) as CornerRadiusModifier:
            shape = AnyShape(SwiftUI.RoundedRectangle(cornerRadius: radius))
            fill = FillStyle(antialiased: isAntialiased)
        default:
            return false
        }
        return true
    }
}

/// A `scaleEffect`, and a `rotationEffect` around it. As two modifiers, they would take more of the stack.
///
/// SwiftUI moves a view with one to a whole pixel, also if it changes nothing. So only some elements have it.
struct StyleEffect: StyleSlot, GeometryEffect {
    /// The modifiers that an element can only get smoothly if it has had this from the start. The engine says which
    /// elements a rule can give them: bit n of ``FyreNode/preparedModifiers`` stands for the name with index n.
    static let modifierNames = [ScaleEffectModifier.baseName, RotationEffectModifier.baseName]

    fileprivate var kind: StyleSlotKind { .layout }
    private var scale = _ScaleEffect(scale: CGSize(width: 1, height: 1))
    private var rotation = _RotationEffect(angle: .zero)
    private var hasScale = false
    private var hasRotation = false

    var animatableData: AnimatablePair<_ScaleEffect.AnimatableData, _RotationEffect.AnimatableData> {
        get { AnimatablePair(scale.animatableData, rotation.animatableData) }
        set {
            scale.animatableData = newValue.first
            rotation.animatableData = newValue.second
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        scale.effectValue(size: size).concatenating(rotation.effectValue(size: size))
    }

    static func takes(_ modifier: any ViewModifier) -> Bool {
        if let scale = modifier as? ScaleEffectModifier { return !scale.isInDepth }
        return modifier is RotationEffectModifier
    }

    /// Whether a style has a modifier that ``takes(_:)`` finds.
    static func isIn(_ style: String) -> Bool {
        modifierNames.contains(where: style.mentions)
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        switch modifier {
        case let modifier as ScaleEffectModifier where !hasScale && !hasRotation:
            switch modifier {
            case .scaleEffectWithCoreFoundationCGSizeSwiftUICoreUnitPoint(let size, let anchor):
                scale = _ScaleEffect(scale: size, anchor: anchor)
            case .scaleEffectWithCoreFoundationCGFloatSwiftUICoreUnitPoint(let s, let anchor):
                scale = _ScaleEffect(scale: CGSize(width: s, height: s), anchor: anchor)
            case .scaleEffectWithCoreFoundationCGFloatCoreFoundationCGFloatSwiftUICoreUnitPoint(let x, let y, let anchor):
                scale = _ScaleEffect(scale: CGSize(width: x, height: y), anchor: anchor)
            #if os(visionOS)
            case .inDepth, .uniform:
                return false
            #endif
            }
            hasScale = true
        case .rotationEffect(let angle, let anchor) as RotationEffectModifier where !hasRotation:
            rotation = _RotationEffect(angle: angle, anchor: anchor)
            hasRotation = true
        default:
            return false
        }
        return true
    }
}

private struct OpacitySlot: StyleSlot {
    let kind = StyleSlotKind.layout
    private var opacity: Double?

    func body(content: Content) -> some View {
        content.opacity(opacity ?? 1)
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        guard opacity == nil, case .opacity(let opacity) = modifier as? OpacityModifier else { return false }
        self.opacity = opacity
        return true
    }
}

// MARK: - Drawing

private struct BackgroundViewSlot: StyleSlot {
    let kind = StyleSlotKind.drawing
    private var background: ViewReference?
    private var alignment = Alignment.center

    func body(content: Content) -> some View {
        content.background(alignment: alignment) {
            if let background { BackgroundSlotView(viewRef: background) }
        }
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        guard background == nil else { return false }
        switch modifier {
        case .backgroundWithViewSwiftUICoreAlignment(
            let background as ViewReference, let alignment as Alignment
        ) as BackgroundModifier:
            self.background = background
            self.alignment = alignment
        case .backgroundWithSwiftUICoreAlignmentView(let alignment, let background) as BackgroundModifier:
            self.background = background
            self.alignment = alignment
        default:
            return false
        }
        return true
    }
}

private struct BackgroundSlot: StyleSlot {
    let kind = StyleSlotKind.drawing
    private var style: AnyShapeStyle?
    private var edges: Edge.Set = []

    func body(content: Content) -> some View {
        content.background(style ?? AnyShapeStyle(.clear), ignoresSafeAreaEdges: edges)
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        guard style == nil else { return false }
        switch modifier {
        case .backgroundWithSwiftUICoreEdgeSet(let edges) as BackgroundModifier:
            style = AnyShapeStyle(.background)
            self.edges = edges
        case .backgroundWithAnyShapeStyleSwiftUICoreEdgeSet(let style, let edges) as BackgroundModifier:
            self.style = style
            self.edges = edges
        default:
            return false
        }
        return true
    }
}

private struct BackgroundShapeSlot: StyleSlot {
    let kind = StyleSlotKind.drawing
    private var style: AnyShapeStyle?
    private var shape = AnyShape(SwiftUI.Rectangle())
    private var fill = FillStyle()

    func body(content: Content) -> some View {
        content.background(style ?? AnyShapeStyle(.clear), in: shape, fillStyle: fill)
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        guard style == nil else { return false }
        switch modifier {
        case .backgroundWithAnyShapeSwiftUICoreFillStyle(let shape, let fill) as BackgroundModifier:
            style = AnyShapeStyle(.background)
            self.shape = shape
            self.fill = fill
        case .backgroundWithAnyShapeStyleAnyShapeSwiftUICoreFillStyle(
            let style, let shape, let fill
        ) as BackgroundModifier:
            self.style = style
            self.shape = shape
            self.fill = fill
        default:
            return false
        }
        return true
    }
}

/// Overlays and borders, one on top of the other.
private struct OverlaySlot: StyleSlot {
    let kind = StyleSlotKind.drawing
    private var overlays: [AnyRuntimeViewModifier] = []

    func body(content: Content) -> some View {
        content.overlay {
            if !overlays.isEmpty {
                overlays.reduce(AnyView(SwiftUI.Color.clear.allowsHitTesting(false))) { $1.apply(to: $0) }
            }
        }
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        guard modifier is BorderModifier || (modifier as? OverlayModifier)?.isAlignedToText == false else {
            return false
        }
        overlays.append(AnyRuntimeViewModifier(modifier))
        return true
    }
}

extension OverlayModifier {
    /// Whether the overlay sits on a line of the view's text. An ``OverlaySlot`` only knows the size of the view.
    fileprivate var isAlignedToText: Bool {
        let alignment: Alignment? = switch self {
        case .overlayWithViewSwiftUICoreAlignment(_, let alignment): alignment as? Alignment
        case .overlayWithSwiftUICoreAlignmentView(let alignment, _): alignment
        default: nil
        }
        return alignment.map { [.firstTextBaseline, .lastTextBaseline].contains($0.vertical) } ?? false
    }
}

private struct ShadowSlot: StyleSlot {
    let kind = StyleSlotKind.drawing
    private var shadow: (color: Color, radius: CGFloat, x: CGFloat, y: CGFloat)?

    func body(content: Content) -> some View {
        content.shadow(
            color: shadow?.color ?? .clear,
            radius: shadow?.radius ?? 0,
            x: shadow?.x ?? 0,
            y: shadow?.y ?? 0
        )
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool {
        guard shadow == nil, case let .shadow(color, radius, x, y) = modifier as? ShadowModifier else { return false }
        shadow = (color, radius, x, y)
        return true
    }
}
