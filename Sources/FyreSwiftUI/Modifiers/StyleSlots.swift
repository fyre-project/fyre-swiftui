import SwiftUI
import Synchronization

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
    /// What comes around them.
    let last: FyreFastStyle

    @State private var slots = StyleSlots()
    /// How often SwiftUI has said that the element stands elsewhere. Only its effects read this. If everything here ran again, SwiftUI would take
    /// several times as long, and a text field would update, too.
    @State private var moves = 0
    @Environment(\.pixelGrid) private var grid
    @Environment(\.effectAround) private var outer

    func body(content: Content) -> some View {
        let places = EffectPlaces(outer: outer, grid: grid, moves: $moves)
        let (filled, effect, inside) = slots.filled(
            with: modifiers, viewState: viewState, room: room, effect: last.effect, places: places
        )
        return StyleSlots.apply(filled, to: content.environment(\.effectAround, inside))
            .modifier(FyreFastStyleLayer(style: last, effect: effect))
    }
}

/// Applies the modifiers of an element whose modifiers SwiftUI distributes across several views (such as `<Group>`,
/// `<WebForm>`, `<Section>`, `<GridRow>`, or `<NamespaceContext>`), while keeping descendant views alive.
///
/// Without a single view to measure, a shared `PlaceListener` would let whichever child lays out last overwrite the
/// sub-pixel offset of every sibling and poison `\.effectAround`. When no scale or rotation is active or prepared,
/// this omits empty `EffectSlot`s and lets the outer `\.effectAround` pass straight through. When an effect is needed,
/// it keeps `EffectSlot`s without place measurement and clears `\.effectAround`.
struct SlottedGroupModifiers: ViewModifier {
    let modifiers: ArraySlice<AnyRuntimeViewModifier>
    let viewState: FyreViewState
    let room: SlottedModifiers.Room
    let last: FyreFastStyle

    @State private var slots = StyleSlots()

    @ViewBuilder
    func body(content: Content) -> some View {
        if viewState.contains(.motion) {
            let filled = slots.filled(with: modifiers, viewState: viewState, room: room, hasEffect: true, isOneView: false)
            StyleSlots.apply(filled, to: content.withoutEffectAround())
                .modifier(FyreFastStyleLayer(style: last, effect: EffectSlot(effect: last.effect)))
        } else {
            let filled = slots.filled(with: modifiers, viewState: viewState, room: room, hasEffect: false, isOneView: false)
            StyleSlots.apply(filled, to: content)
                .modifier(FyreFastStyleLayer(style: last, effect: EmptyModifier()))
        }
    }
}

/// Applies modifiers that only change what a view gets from around it, so that it keeps its state.
struct SlottedEnvironment: ViewModifier {
    let modifiers: [AnyRuntimeViewModifier]

    @State private var slots = StyleSlots()

    func body(content: Content) -> some View {
        StyleSlots.apply(slots.filled(with: modifiers[...], viewState: [], room: .environment), to: content)
    }
}

/// The slots around one element, from the inside to the outside.
@MainActor
private final class StyleSlots {
    private var slots: [any StyleSlot] = []
    private var hasEffect = false
    /// Where the outermost effect stands.
    private let place = EffectPlace()

    nonisolated init() {}

    /// The slots, the effect around them, and what the elements inside have to know of these.
    func filled(
        with modifiers: ArraySlice<AnyRuntimeViewModifier>, viewState: FyreViewState, room: SlottedModifiers.Room,
        effect: StyleEffect, places: EffectPlaces
    ) -> (slots: [any StyleSlot], last: some ViewModifier, inside: EffectAround?) {
        var slots = filled(with: modifiers, viewState: viewState, room: room, hasEffect: true, isOneView: true)
        var places = places
        let question = places.ask(place)
        var last = EffectSlot(effect: effect)
        last.enter(&places)
        for index in slots.indices.reversed() { slots[index].enter(&places) }
        return (slots, last.concat(PlaceListener(question: question)), places.inside)
    }

    /// Returns the slots with `modifiers` in them. If they do not fit, there are new slots, and SwiftUI builds the
    /// view again.
    func filled(
        with modifiers: ArraySlice<AnyRuntimeViewModifier>, viewState: FyreViewState, room: SlottedModifiers.Room,
        hasEffect: Bool = false, isOneView: Bool = true
    ) -> [any StyleSlot] {
        if !slots.isEmpty, self.hasEffect == hasEffect, let filled = Self.fill(slots, with: modifiers) { return filled }
        self.hasEffect = hasEffect
        let spareSlots = Self.spareSlots(for: viewState)
        let effect: [any StyleSlot] = hasEffect ? [EffectSlot()] : []
        // A rule for another state can put a scale between any two modifiers. What a script adds mostly comes at the end.
        let between: [any StyleSlot] = viewState.contains(.motion) ? effect : []
        let atEnd: [any StyleSlot] = switch room {
        case .none: effect
        case .environment: spareSlots.filter { $0.kind == .environment }
        case .all: effect + spareSlots
        }
        slots = modifiers.flatMap { modifier in
            let slot = Self.emptySlot(for: modifier.modifier, from: spareSlots)
            return between.isEmpty ? [slot] : between + (isOneView && slot.mayLoseTrack ? [PlaceSlot(), slot] : [slot])
        } + atEnd
        return Self.fill(slots, with: modifiers) ?? slots
    }

    static func apply(_ slots: [any StyleSlot], to view: some View) -> AnyView {
        // Each `AnyView` limits how deep the types nest.
        let slotsPerView = 16
        var rest = slots[...]
        var view = AnyView(view)
        while !rest.isEmpty {
            view = apply(rest.prefix(slotsPerView), to: view)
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
        let slots = spareSlots + [FlexibleFrameSlot(), BackgroundViewSlot(), EffectSlot()]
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
    /// Whether only SwiftUI knows where the inside of this slot stands once it is in use.
    var mayLoseTrack: Bool { get }

    /// Returns `false` if `modifier` is of another kind, or if there is no room for it next to what is there.
    mutating func take(_ modifier: any ViewModifier) -> Bool

    /// Finds out where the inside of the slot stands.
    mutating func enter(_ places: inout EffectPlaces)
}

extension StyleSlot {
    var mayLoseTrack: Bool { false }
    mutating func enter(_ places: inout EffectPlaces) {}
}

/// The place of a modifier that has no value that changes nothing. When it goes, the slot has to go too.
private struct FixedSlot: StyleSlot {
    let kind = StyleSlotKind.drawing
    let mayLoseTrack = true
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

    mutating func enter(_ places: inout EffectPlaces) { places.loseTrack() }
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

    mutating func enter(_ places: inout EffectPlaces) {
        // The usual insets are whole points, which move nothing to another part of a pixel.
        if let insets = layout.insets { places.move(by: insets) }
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
    let mayLoseTrack = true
    private var frame: (width: CGFloat?, height: CGFloat?, alignment: Alignment)?

    func body(content: Content) -> some View {
        content.frame(width: frame?.width, height: frame?.height, alignment: frame?.alignment ?? .center)
    }

    mutating func enter(_ places: inout EffectPlaces) { if frame != nil { places.loseTrack() } }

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
    let mayLoseTrack = true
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

    mutating func enter(_ places: inout EffectPlaces) { if isInUse { places.loseTrack() } }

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
/// SwiftUI moves a view with one to a whole pixel, also if it changes nothing. So a view only gets it in an ``EffectSlot``.
struct StyleEffect: GeometryEffect {
    /// The modifiers that an element can only get smoothly if it has had this from the start. The engine says which
    /// elements a rule can give them: bit n of ``FyreNode/preparedModifiers`` stands for the name with index n.
    static let modifierNames = [ScaleEffectModifier.baseName, RotationEffectModifier.baseName]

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

    /// Whether no modifier is in it, and it only is there for one that can come later.
    var isEmpty: Bool { !hasScale && !hasRotation }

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

/// Applies a ``StyleEffect``, so that everything stands where it does in SwiftUI.
///
/// SwiftUI moves a view with an effect to the nearest pixel, and rounds the place of what is inside once more. Around a view without a scale,
/// everything would stand up to a pixel beside its place. So if the effect is empty, an offset inside of it gives back what SwiftUI has rounded away.
/// An offset itself rounds nothing. If the style has an effect, SwiftUI rounds in an app, too.
///
/// SwiftUI also rounds the size inside of an effect, and whatever stands in the middle of that would stand elsewhere. A frame gives its content the
/// size that it wants.
private struct EffectSlot: StyleSlot {
    let kind = StyleSlotKind.layout
    var effect = StyleEffect()
    private var position: EffectPosition?
    @Binding private var moves: Int

    init(effect: StyleEffect = StyleEffect()) {
        self.effect = effect
        _moves = .constant(0)
    }

    func body(content: Content) -> some View {
        let _ = moves
        content.frame(width: nil, height: nil, alignment: .topLeading).offset(position?.offset ?? .zero).modifier(effect)
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool { effect.take(modifier) }

    mutating func enter(_ places: inout EffectPlaces) {
        position = places.enter(isEmpty: effect.isEmpty)
        _moves = places.$moves
    }
}

/// Asks SwiftUI where the effect inside of it stands, if nothing else says that. This takes more time than an effect.
private struct PlaceSlot: StyleSlot {
    let kind = StyleSlotKind.layout
    private let place = EffectPlace()
    private var question: PlaceQuestion?

    func body(content: Content) -> some View {
        content.background { question }
    }

    mutating func take(_ modifier: any ViewModifier) -> Bool { false }

    mutating func enter(_ places: inout EffectPlaces) {
        question = places.isLost ? places.ask(place) : nil
    }
}

/// Asks SwiftUI where the outermost effect of an element stands.
private struct PlaceListener: ViewModifier {
    let question: PlaceQuestion

    func body(content: Content) -> some View {
        content.background { question }
    }
}

private struct PlaceQuestion: View {
    /// With another one, the place has to be calculated again.
    struct Answer: Equatable {
        /// SwiftUI gives it with every place, see ``PlaceReader``.
        var size = CGSize.zero
        let place: ObjectIdentifier
        let grid: PixelGrid
        /// What is around has moved. The inside of a `geometryGroup` does not hear of that otherwise.
        let outerMoves: Int
    }

    let place: EffectPlace
    let grid: PixelGrid
    @Binding var moves: Int
    @Binding var outerMoves: Int

    var body: some View {
        PlaceReader(place: place, isMirrored: grid.isMirrored) {
            let answer = Answer(place: ObjectIdentifier(place), grid: grid, outerMoves: outerMoves)
            Nothing {}.onEveryGeometryChange(for: Answer.self, of: { proxy in
                var answer = answer
                answer.size = proxy.size
                return answer
            }, action: { _ in
                if place.hasMoved(on: grid) { moves += 1 }
            })
        }
    }
}

/// How SwiftUI rounds places.
private struct PixelGrid: Equatable {
    let pixelLength: CGFloat
    /// In a page from right to left, SwiftUI rounds the right edge, and mirrors an offset.
    let isMirrored: Bool

    /// From the middle between two pixels, this goes to the right and down, also for a place that is measured from another one.
    func nearestPixel(to place: CGPoint) -> CGPoint {
        CGPoint(x: (place.x / pixelLength + 0.5).rounded(.down) * pixelLength, y: (place.y / pixelLength + 0.5).rounded(.down) * pixelLength)
    }

    func offset(by shift: CGSize) -> CGSize { CGSize(width: isMirrored ? -shift.width : shift.width, height: shift.height) }

    /// From one corner to the other: the top left ones, or the top right ones in a page from right to left.
    func inset(by insets: EdgeInsets) -> CGSize { CGSize(width: isMirrored ? -insets.leading : insets.leading, height: insets.top) }
}

/// What SwiftUI rounds away where an effect stands.
private struct EffectRest: Equatable {
    /// Far less than anybody can see. What an effect gives back is a multiple of it, so SwiftUI adds it to a place without an error.
    private static let step: CGFloat = 0x1p-30

    private let size: CGSize
    /// What the effect gives back. A place in the middle between two pixels goes to the next one, and must not come before the middle. So if the place is
    /// no exact number, this is a bit more than the rest. In a page from right to left, SwiftUI needs that only from top to bottom.
    ///
    /// An exact place stays as it is, because a script also gets these numbers.
    let shift: CGSize

    init(of place: CGPoint, on grid: PixelGrid) {
        let pixel = grid.nearestPixel(to: place)
        self.init(
            CGSize(width: place.x - pixel.x, height: place.y - pixel.y),
            isExact: (grid.isMirrored || Self.isExact(place.x), Self.isExact(place.y))
        )
    }

    /// The rest of an effect that is by `inset` inside of another one with the rest `outer`, or of one that is not empty. The inside of that is at a
    /// whole pixel.
    init(inside outer: EffectRest?, by inset: CGSize, on grid: PixelGrid) {
        let pixel = grid.nearestPixel(to: .zero + (outer?.shift ?? .zero) + inset)
        let size = outer?.size ?? .zero
        let isExact = outer.map { ($0.size.width == $0.shift.width, $0.size.height == $0.shift.height) }
            ?? (Self.isExact(grid.pixelLength), Self.isExact(grid.pixelLength))
        self.init(
            CGSize(width: size.width + inset.width - pixel.x, height: size.height + inset.height - pixel.y),
            isExact: (grid.isMirrored || isExact.0 && Self.isExact(inset.width), isExact.1 && Self.isExact(inset.height))
        )
    }

    private init(_ rest: CGSize, isExact: (x: Bool, y: Bool)) {
        size = CGSize(width: isExact.x ? rest.width : Self.inSteps(rest.width), height: isExact.y ? rest.height : Self.inSteps(rest.height))
        shift = CGSize(width: isExact.x ? size.width : size.width + Self.step, height: isExact.y ? size.height : size.height + Self.step)
    }

    private static func inSteps(_ length: CGFloat) -> CGFloat { (length / step).rounded(.down) * step }
    private static func isExact(_ length: CGFloat) -> Bool { inSteps(length) == length }

    /// Whether the difference is more than what comes from the steps of the effects around.
    func differs(from other: EffectRest) -> Bool {
        abs(size.width - other.size.width) > EffectPlace.tolerance || abs(size.height - other.size.height) > EffectPlace.tolerance
    }
}

/// Where an element stands, or a ``PlaceSlot`` in it, and the effects from there on to the inside. All places are those of the top left corner, or
/// of the top right one in a page from right to left.
///
/// SwiftUI says that only for the views as they are now. While an effect further out has not given back its rest, everything inside is a bit off. If each
/// element waited for the one around it, a page would need a new layout for each level. So an element calculates where it will be, and one is enough.
@MainActor
private final class EffectPlace {
    struct Effect {
        /// How far it is inside of the one before it.
        var inset: CGSize
        var isEmpty: Bool
        /// What it has given back in the last layout.
        var shown = CGSize.zero
    }

    static nonisolated let tolerance: CGFloat = 1e-4

    /// What SwiftUI has said last. It asks a layout on any thread.
    nonisolated let measured = Mutex(CGPoint.zero)
    /// `nil` as long as it is at a whole pixel.
    private var rest: EffectRest?
    private var effects: [Effect] = []
    private var count = 0
    private var outer: EffectPlace?

    nonisolated init() {}

    func begin(inside outer: EffectPlace?) {
        self.outer = outer
        count = 0
    }

    /// Adds the next one further inside, and returns its number.
    func add(inset: CGSize, isEmpty: Bool) -> Int {
        if count == effects.count { effects.append(Effect(inset: inset, isEmpty: isEmpty)) }
        effects[count].inset = inset
        effects[count].isEmpty = isEmpty
        count += 1
        return count - 1
    }

    /// What this effect has to give back.
    func shift(ofEffect number: Int, on grid: PixelGrid) -> CGSize {
        var rest: EffectRest? = rest(on: grid)
        for (index, effect) in effects[...number].enumerated() {
            if !effect.isEmpty {
                rest = nil
            } else if index > 0 || effect.inset != .zero {
                rest = EffectRest(inside: rest, by: effect.inset, on: grid)
            }
        }
        return rest?.shift ?? .zero
    }

    func show(_ shift: CGSize, ofEffect number: Int) { effects[number].shown = shift }

    /// Whether the effects have to give back something else, now that SwiftUI has said where this is.
    func hasMoved(on grid: PixelGrid) -> Bool {
        let rest = EffectRest(of: places(on: grid).final, on: grid)
        guard rest.differs(from: self.rest(on: grid)) else { return false }
        self.rest = rest
        return true
    }

    private func rest(on grid: PixelGrid) -> EffectRest { rest ?? EffectRest(of: .zero, on: grid) }

    /// Where it was in the last layout, and where it will be.
    private func places(on grid: PixelGrid) -> (shown: CGPoint, final: CGPoint) {
        let place = measured.withLock(\.self)
        guard let outer else { return (place, place) }
        let around = outer.inside(on: grid)
        let error = CGSize(width: around.final.x - around.shown.x, height: around.final.y - around.shown.y)
        // What is that small is only the bit more that an effect gives back.
        return (place, place + CGSize(
            width: abs(error.width) < Self.tolerance ? 0 : error.width, height: abs(error.height) < Self.tolerance ? 0 : error.height
        ))
    }

    /// The same for the inside of the innermost effect.
    private func inside(on grid: PixelGrid) -> (shown: CGPoint, final: CGPoint) {
        var (shown, final) = places(on: grid)
        for effect in effects.prefix(count) {
            shown = grid.nearestPixel(to: shown + effect.inset) + effect.shown
            final = effect.isEmpty ? final + effect.inset : grid.nearestPixel(to: final + effect.inset)
        }
        return (shown, final)
    }
}

/// Which effect of an element it is.
@MainActor
private struct EffectPosition {
    let place: EffectPlace
    let number: Int
    let grid: PixelGrid
    /// So that SwiftUI sees when a style changes it.
    let shift: CGSize

    init(place: EffectPlace, number: Int, grid: PixelGrid) {
        self.place = place
        self.number = number
        self.grid = grid
        shift = place.shift(ofEffect: number, on: grid)
    }

    /// For the next layout.
    var offset: CGSize {
        let shift = place.shift(ofEffect: number, on: grid)
        place.show(shift, ofEffect: number)
        return grid.offset(by: shift)
    }
}

private func + (place: CGPoint, distance: CGSize) -> CGPoint { CGPoint(x: place.x + distance.width, y: place.y + distance.height) }

/// What the elements inside have to know. It stays the same, so that the environment does not change with every place.
private struct EffectAround: Equatable {
    let place: EffectPlace
    let grid: PixelGrid
    @Binding var moves: Int

    static func == (first: Self, second: Self) -> Bool { first.place === second.place && first.grid == second.grid }
}

/// Goes through the slots of an element, from the outside to the inside, and calculates what each effect has to give back.
///
/// Only one of them has to ask SwiftUI where it is, and the others know how far they are from it.
@MainActor
private struct EffectPlaces {
    @Binding private(set) var moves: Int
    /// Those of what is around ``place``.
    private var outerMoves: Binding<Int>
    private let grid: PixelGrid
    private var place: EffectPlace?
    /// How far the next slot is inside of the last effect.
    private var insets = EdgeInsets()
    /// Whether only SwiftUI knows that. If a script puts an element into a frame later, no ``PlaceSlot`` is there to ask. Then `insets` count, as if the
    /// frame moved its inside by whole pixels. That is right for whatever fills it, as a field does, and mostly for the rest.
    private(set) var isLost = true

    init(outer: EffectAround?, grid: PixelGrid, moves: Binding<Int>) {
        _moves = moves
        // A view on another pixel grid (for example another display scale or writing direction) cannot predict its offset from an outer one.
        let outer = outer?.grid == grid ? outer : nil
        outerMoves = outer?.$moves ?? .constant(0)
        self.grid = grid
        place = outer?.place
    }

    var inside: EffectAround? { place.map { EffectAround(place: $0, grid: grid, moves: $moves) } }

    mutating func move(by insets: EdgeInsets) {
        self.insets.top += insets.top
        self.insets.leading += insets.leading
    }

    mutating func loseTrack() { isLost = true }

    mutating func ask(_ next: EffectPlace) -> PlaceQuestion {
        let outer = outerMoves
        next.begin(inside: place)
        place = next
        insets = EdgeInsets()
        isLost = false
        outerMoves = $moves
        return PlaceQuestion(place: next, grid: grid, moves: $moves, outerMoves: outer)
    }

    mutating func enter(isEmpty: Bool) -> EffectPosition? {
        defer { insets = EdgeInsets() }
        return place.map { place in
            EffectPosition(place: place, number: place.add(inset: grid.inset(by: insets), isEmpty: isEmpty), grid: grid)
        }
    }
}

extension EnvironmentValues {
    fileprivate var pixelGrid: PixelGrid { PixelGrid(pixelLength: pixelLength, isMirrored: layoutDirection == .rightToLeft) }
    /// The innermost ``EffectSlot`` around an element.
    @Entry fileprivate var effectAround: EffectAround?
}

extension View {
    /// Clears ``EnvironmentValues/effectAround`` where a view opens in another place, such as a sheet, popover, or pushed screen.
    @MainActor
    func withoutEffectAround() -> some View {
        environment(\.effectAround, nil)
    }
}

/// Says where it stands. What is inside gets another size with every place, and hears of that after the layout.
///
/// A layout only runs when its place changes. A `GeometryProxy` would be asked again with every step of a scroll.
private struct PlaceReader: Layout {
    let place: EffectPlace
    let isMirrored: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let corner = CGPoint(x: isMirrored ? bounds.maxX : bounds.minX, y: bounds.minY)
        guard corner.x.isFinite, corner.y.isFinite else { return }
        place.measured.withLock { $0 = corner }
        // No size is below zero.
        let farAway: CGFloat = 0x1p18
        let size = ProposedViewSize(width: max(0, corner.x + farAway), height: max(0, corner.y + farAway))
        for view in subviews { view.place(at: bounds.origin, anchor: .topLeading, proposal: size) }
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
