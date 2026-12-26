//
//  PagePointer.swift
//  FyreSwiftUI
//

import FyreBridge
import SwiftUI

extension EnvironmentValues {
    /// Follows the pointer in the page, or in what it has opened above itself.
    @Entry var fyrePointer: PagePointer?
}

/// Goes around the page, around everything that it opens above itself, and around what it shows in a toolbar.
///
/// An `onHover` around every element would make scrolling a third slower, also on pages that do not need it. So this
/// hears once where the pointer is, and looks for the elements there.
struct PagePointerModifier: ViewModifier {
    let session: FyreTabSession?
    /// Whether nobody can use the page now, as in ``PageKeyboardModifier``.
    var isCovered = false
    /// Whether it goes around something in a toolbar, and not around a page.
    var isInToolbar = false

    #if os(iOS) || os(macOS) || os(visionOS)
    @State private var pointer = PagePointer()

    func body(content: Content) -> some View {
        listening(content)
            .environment(\.fyrePointer, pointer)
            .onEveryChange(of: session?.isPointerWanted) { pointer.look(in: session) }
            .onEveryChange(of: isCovered, initial: true) {
                pointer.isCovered = isCovered
                pointer.look(in: session)
            }
    }

    /// On a Mac, SwiftUI looks through all views of a page at every move if this has an `onContinuousHover`, also while nobody
    /// needs that. So there, a page hears of the pointer from a view of AppKit. A toolbar has only a few views.
    @ViewBuilder
    private func listening(_ content: Content) -> some View {
        #if os(macOS)
        if isInToolbar {
            hovering(content)
        } else {
            content.overlay {
                PointerArea(pointer: pointer) { pointer.look(in: session) }
                    .ignoresSafeArea()
                    // Otherwise VoiceOver finds this under the pointer, and not the element behind it.
                    .accessibilityHidden(true)
            }
        }
        #else
        hovering(content)
        #endif
    }

    /// On Vision Pro, this only hears of a trackpad or a mouse. The system tells no app where somebody looks.
    private func hovering(_ content: Content) -> some View {
        content
            .onContinuousHover(coordinateSpace: .global) { phase in
                if case .active(let location) = phase { move(to: location) } else { move(to: nil) }
            }
            .onDisappear { move(to: nil) }
    }

    private func move(to location: CGPoint?) {
        pointer.location = { location }
        pointer.look(in: session)
    }
    #else
    func body(content: Content) -> some View { content }
    #endif
}

#if os(macOS)
/// Lies in front of a page, and lets everything through to it. It only knows where the pointer is.
private struct PointerArea: NSViewRepresentable {
    let pointer: PagePointer
    let onMove: () -> Void

    func makeNSView(context: Context) -> AreaView {
        let view = AreaView()
        pointer.location = { [weak view] in view?.location }
        return view
    }

    func updateNSView(_ view: AreaView, context: Context) { view.onMove = onMove }

    final class AreaView: NSView {
        var onMove: () -> Void = {}
        /// The window does not know when the pointer is over another one in front of it.
        private var hasLeft = false
        private var isLooking = false

        /// See ``PagePointer/location``. When the page appears below a pointer that rests, another window can be in front there.
        /// SwiftUI's own hover does not ask for that, and neither does this.
        var location: CGPoint? {
            guard !hasLeft, let window else { return nil }
            let place = window.mouseLocationOutsideOfEventStream
            isLooking = true
            defer { isLooking = false }
            // The frame around the content would take the edge for itself, because the user resizes the window there.
            guard window.contentView?.hitTest(place) === self else { return nil }
            return CGPoint(x: place.x, y: window.frame.height - place.y)
        }

        init() {
            super.init(frame: .zero)
            let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect]
            addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { isLooking ? self : nil }

        /// The page can appear below a pointer that rests.
        override func layout() {
            super.layout()
            Task { onMove() }
        }

        override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }

        override func mouseMoved(with event: NSEvent) {
            hasLeft = false
            onMove()
        }

        override func mouseExited(with event: NSEvent) {
            hasLeft = true
            onMove()
        }
    }
}
#endif

/// Finds the elements under the pointer.
@MainActor
final class PagePointer {
    /// What a ``TrackedView`` is behind.
    struct Element {
        let node: FyreNode
        let pointer: PagePointer
    }

    /// The style of an element, until the page changes it. To parse it at every move would take most of the time.
    @MainActor
    struct Style {
        private let statements: [String]?
        private let attributes: [String: String]
        fileprivate let modifiers: ModifierCollection
        /// Whether it can draw the element elsewhere, or larger or smaller than its place.
        private let isDisplacing: Bool

        fileprivate init(of node: FyreNode, parser: ModifierParser) {
            statements = node.resolvedStyleStatements
            attributes = node.attributes
            modifiers = parser.parse(for: node).viewModifiers
            isDisplacing = modifiers.modifiers.contains { StyleEffect.takes($0.modifier) || $0.modifier is OffsetModifier }
        }

        fileprivate func isStillThatOf(_ node: FyreNode) -> Bool {
            statements == node.resolvedStyleStatements && attributes == node.attributes
        }

        fileprivate func drawnFrame(of frame: CGRect) -> CGRect {
            isDisplacing ? modifiers.drawnFrame(of: frame) : frame
        }
    }

    private struct Hit {
        let node: FyreNode
        /// How far in front the element is among its siblings, after the same for everything around it.
        let layers: [(zIndex: Double, index: Int)]
        /// Whether the pointer is not over what is behind the element.
        let isSolid: Bool
    }

    /// The pointer is over nothing that these have scrolled out of sight.
    private static let scrollViews: Set<String> = ["ScrollView", "List", "Form", "Table", "TabView"]
    /// The pointer goes through these to what is behind them, if they are not solid (``isSolid(_:_:)``).
    private static let layouts: Set<String> = [
        "VStack", "HStack", "ZStack", "LazyVStack", "LazyHStack", "LazyVGrid", "LazyHGrid", "Grid", "ViewThatFits", "Spacer",
    ]

    /// Says where the pointer is in the window. `nil` if it is elsewhere, or over something in front of the page.
    var location: @MainActor () -> CGPoint? = { nil }
    var isCovered = false
    /// Where it was at the last look.
    private var lastLocation: CGPoint?
    private weak var session: FyreTabSession?
    private var isLooking = false

    nonisolated init() {}

    func look(in session: FyreTabSession?) {
        self.session = session
        guard let session else { return }
        guard session.isPointerWanted else {
            session.measurement.wantsProxies = false
            return
        }
        let location = isCovered ? nil : location()
        var elements: Set<FyreNodeID> = []
        if let location {
            // Before the first look, the views do not know where they are. They call `lookAgain()` when they do.
            session.measurement.wantsProxies = true
            session.measurement.updateRows()
            elements = self.elements(at: location, in: session)
        }
        session.pointer(self, isOver: elements, hasMoved: location != lastLocation)
        lastLocation = location
    }

    /// After views have come or gone. SwiftUI builds some of them anew when a style changes, and many come at once.
    func lookAgain() {
        guard !isLooking, session?.isPointerWanted == true else { return }
        isLooking = true
        Task {
            isLooking = false
            look(in: session)
        }
    }

    /// As in SwiftUI, the pointer goes where a click would go.
    private func elements(at location: CGPoint, in session: FyreTabSession) -> Set<FyreNodeID> {
        let parser = session.engine.modifierParser
        var hits: [Hit] = []
        var scrollViewsElsewhere: Set<FyreNodeID> = []
        for view in session.measurement.shownViews {
            guard let element = view.element, element.pointer === self, let proxy = view.proxy,
                  session.store.node(for: element.node.id) === element.node
            else { continue }
            let node = element.node
            let known = view.pointerStyle.flatMap { $0.isStillThatOf(node) ? $0 : nil }
            let style = known ?? Style(of: node, parser: parser)
            view.pointerStyle = style
            let place = proxy.frame(in: .global)
            let drawing = style.drawnFrame(of: place)
            guard place.contains(location) || drawing.contains(location) else {
                if Self.scrollViews.contains(node.tagName) { scrollViewsElsewhere.insert(node.id) }
                continue
            }
            guard let layers = Self.layers(of: node, parser: parser) else { continue }
            let isSolid = drawing.contains(location) && Self.isSolid(node, style.modifiers)
            hits.append(Hit(node: node, layers: layers, isSolid: isSolid))
        }
        var elements: Set<FyreNodeID> = []
        for hit in hits.sorted(by: { $1.layers.lexicographicallyPrecedes($0.layers, by: <) }) {
            let ancestors = sequence(first: hit.node, next: \.parent)
            guard !ancestors.contains(where: { scrollViewsElsewhere.contains($0.id) }) else { continue }
            elements.formUnion(ancestors.filter { $0.kind == .element }.map(\.id))
            if hit.isSolid { break }
        }
        return elements
    }

    /// Returns `nil` if the element or something around it takes no clicks.
    private static func layers(of node: FyreNode, parser: ModifierParser) -> [(zIndex: Double, index: Int)]? {
        var layers: [(zIndex: Double, index: Int)] = []
        for node in sequence(first: node, next: \.parent) {
            let style = parser.parse(for: node).viewModifiers
            guard !takesNoClicks(style) else { return nil }
            layers.append((NodeContent.explicitZIndex(in: style) ?? 0, index(of: node, parser: parser)))
        }
        return layers.reversed()
    }

    /// The siblings with a lower number are behind the element.
    private static func index(of node: FyreNode, parser: ModifierParser) -> Int {
        guard let parent = node.parent else { return 0 }
        switch node.templateName {
        case "header", "footer":
            // It can stay in sight while the rows scroll on behind it.
            return .max
        case let name? where isBackground(name, in: parser.parse(for: parent).viewModifiers):
            return -1
        default:
            return parent.rawChildren.firstIndex { $0 === node } ?? 0
        }
    }

    private static func isBackground(_ templateName: String, in style: ModifierCollection) -> Bool {
        style.modifiers.contains { entry in
            switch entry.modifier {
            case .backgroundWithViewSwiftUICoreAlignment(let view as ViewReference, _) as BackgroundModifier,
                 .backgroundWithSwiftUICoreAlignmentView(_, let view) as BackgroundModifier:
                view.reference == templateName
            default:
                false
            }
        }
    }

    private static func takesNoClicks(_ style: ModifierCollection) -> Bool {
        style.modifiers.contains { entry in
            switch entry.modifier {
            case .allowsHitTesting(false) as AllowsHitTestingModifier, .opacity(0) as OpacityModifier, is HiddenModifier: true
            default: false
            }
        }
    }

    private static func isSolid(_ node: FyreNode, _ style: ModifierCollection) -> Bool {
        !layouts.contains(node.tagName) || style.modifiers.contains { entry in
            #if !os(visionOS)
            if entry.modifier is GlassEffectModifier { return true }
            #endif
            return entry.modifier is BackgroundModifier || entry.modifier is ContentShapeModifier
        }
    }
}

/// The elements that the pointer is over. The engine hears each change once, whoever has seen it.
struct HoveredElements {
    /// What each ``PagePointer`` has found.
    private var found: [ObjectIdentifier: Set<FyreNodeID>] = [:]
    /// The elements with a modifier for it that say it themselves, also on a page that does not need the pointer.
    private var own: Set<FyreNodeID> = []
    private var reported: Set<FyreNodeID> = []
    /// How often each element has gone from under the pointer since that has last moved.
    private var timesGone: [FyreNodeID: Int] = [:]

    @MainActor
    mutating func set(_ elements: Set<FyreNodeID>, in place: PagePointer, hasMoved: Bool) -> [FyreInputEvent] {
        let place = ObjectIdentifier(place)
        if hasMoved { timesGone = [:] }
        // An element that hides under the pointer would come back and hide again, without an end.
        let elements = elements.filter { timesGone[$0, default: 0] < 2 }
        for id in found[place, default: []].subtracting(elements) where !hasMoved { timesGone[id, default: 0] += 1 }
        found[place] = elements.isEmpty ? nil : elements
        return changes()
    }

    mutating func set(_ nodeID: FyreNodeID, isHovering: Bool) -> [FyreInputEvent] {
        if isHovering { own.insert(nodeID) } else { own.remove(nodeID) }
        return changes()
    }

    private mutating func changes() -> [FyreInputEvent] {
        let elements = found.values.reduce(own) { $0.union($1) }
        defer { reported = elements }
        return reported.subtracting(elements).map { .hover(nodeID: $0, isHovering: false) }
            + elements.subtracting(reported).map { .hover(nodeID: $0, isHovering: true) }
    }
}
