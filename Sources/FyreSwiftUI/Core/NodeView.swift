import Combine
import os
import SwiftUI
import FyreBridge

extension EnvironmentValues {
    @Entry public var fyreNamespace: Namespace.ID? = nil
    @Entry public var fyreIsFrozenSnapshot: Bool = false
    @Entry public var fyreZOrder: Int = 0
    /// The `zIndex` in the style of a `<Group>` around an element. Every element sets a `zIndex`, which would hide the
    /// one of the group.
    @Entry var fyreGroupZIndex = 0.0
    /// Whether an element is in a toolbar, and not in something that opens above it.
    @Entry var fyreIsInToolbar = false
}

extension View {
    /// Injects the full Fyre session environment (`FyreTabSession`, `FyreEngine`,
    /// `ModifierParser`, `fyreNamespace`, and unified non-trapping `fyreContext`)
    /// so presentation boundaries such as `NavigationStack` destinations, `.sheet`,
    /// `.fullScreenCover`, and `.popover` always have complete environment access across platforms.
    @MainActor
    func fyreSessionEnvironment(
        _ session: FyreTabSession,
        namespace: Namespace.ID? = nil
    ) -> some View {
        self
            // What opens above a stack or a toolbar is no longer in it.
            .environment(\.fyreNearestStack, nil)
            .environment(\.fyreIsInToolbar, false)
            .environment(session)
            .environment(session.engine)
            .environment(session.engine.modifierParser)
            .environment(\.fyreNamespace, namespace)
            .environment(\.fyreContext, FyreRenderContext(session: session, namespace: namespace))
    }
}

/// Renders a single ``FyreNode`` using the runtime ``FyreElementRegistry``,
/// applies `style="..."` SwiftUI modifiers, and says where it is in
/// ``FyreTabSession/geometry`` when somebody asks.
@MainActor
public struct NodeView: View {
    private static let logger = Logger(subsystem: "FyreSwiftUI", category: "NodeView")

    /// Structural SwiftUI container tags whose layout traits (such as `Section` inside
    /// `Form`/`List`, `GridRow` inside `Grid`, transparent `Group` and `WebForm`, or `NamespaceContext`)
    /// must not be wrapped in layout-measuring geometry modifiers. Concrete child views
    /// inside them still report geometry.
    private static let structuralContainerTags: Set<String> = [
        "Section", "Group", "WebForm", "GridRow",
        "ToolbarItem", "ToolbarItemGroup", "ToolbarSpacer", "ToolbarTitleMenu",
        "TableRow", "TableColumn", "NamespaceContext", "FontFace",
        "vml", "body", "head", "link", "meta", "title",
    ]

    /// The structural containers whose children belong to the view around them.
    private static let groupTags: Set<String> = ["Section", "Group", "WebForm", "GridRow", "NamespaceContext"]

    private static let nonVisualDocumentTags: Set<String> = [
        "head", "link", "meta", "title", "script", "style",
    ]

    /// Whether `node` reports where it is.
    static func isMeasured(_ node: FyreNode) -> Bool {
        switch node.kind {
        case .element:
            !structuralContainerTags.contains(node.tagName) && !nonVisualDocumentTags.contains(node.tagName)
        case .text:
            true
        case .document, .documentFragment, .documentType, .comment, .template:
            false
        }
    }

    public let node: FyreNode

    @Environment(FyreEngine.self) private var engine: FyreEngine?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(ModifierParser.self) private var modifierParser: ModifierParser?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreZOrder) private var parentZOrder
    @Environment(\.fyreGroupZIndex) private var groupZIndex
    @Environment(\.fyreOpener) private var opener

    public init(node: FyreNode) {
        self.node = node
    }

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var activeEngine: FyreEngine? {
        engine ?? fyreContext.engine ?? activeSession?.engine
    }

    private var activeModifierParser: ModifierParser? {
        modifierParser ?? fyreContext.modifierParser ?? activeEngine?.modifierParser
    }

    private var nodeContext: FyreRenderContext {
        if fyreContext.isAttached {
            return fyreContext.withNode(node).withFrozenSnapshot(isFrozenSnapshot)
        }
        return FyreRenderContext(
            session: activeSession,
            engine: activeEngine,
            modifierParser: activeModifierParser,
            node: node,
            namespace: fyreContext.namespace,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }

    public var body: some View {
        switch node.kind {
        case .element where node.isHidden:
            // The containers leave it out already, so that a list has no empty row for it. This is for all other places.
            EmptyView()
        case .element where node.depth.isTooDeep(outer: opener?.depth):
            let _ = reportDepth()
            EmptyView()
        case .element:
            elementBody
        case .text:
            textBody
        case .document, .documentFragment, .documentType:
            node.childrenViews()
        case .comment, .template:
            EmptyView()
        }
    }

    private func reportDepth() {
        // One report for each page is enough.
        FyreDiagnostics.emit(
            code: .view002,
            message: "This page has up to \(node.levelsOfPage) elements inside each other, which is too deep. This one is at level \(node.depth.levels) and is not drawn. It is in \(node.nearestAncestors).",
            hint: "Put at most \(FyreDepth.maxLevels) elements inside each other, or \(FyreDepth.maxButtons) buttons. Fewer are possible if many of them are groups, sections, pickers or split views, or have long styles.",
            node: node,
            session: activeSession,
            dedupeKey: "too-deep:\(node.depth.page)",
            deferSessionRecord: true
        )
    }

    @ViewBuilder
    private var elementBody: some View {
        switch node.tagName {
        case "head", "link", "meta", "title", "script", "style":
            EmptyView()
        case "vml":
            if let bodyNode = node.children.first(where: { $0.kind == .element && $0.tagName == "body" }) {
                // Without `AnyView`, the type of this body would lead back to itself, and iOS 18 would crash.
                AnyView(NodeView(node: bodyNode))
            } else {
                let renderable = node.renderableNonTemplateChildren().filter { child in
                    !(child.kind == .element && Self.nonVisualDocumentTags.contains(child.tagName))
                }
                ForEach(FyreNode.disambiguatedChildren(renderable)) { item in
                    NodeView(node: item.node)
                }
            }
        case "NavigationStack", "body":
            // Never wrap <NavigationStack>, or the <body> around it, in `.id(explicitID)` — toggling or changing
            // its `id` attribute would tear down SwiftUI's NavigationStack state.
            trackedElementView
        default:
            if let explicitID = node.explicitID, !explicitID.isEmpty {
                trackedElementView.id(explicitID)
            } else {
                trackedElementView
            }
        }
    }

    private func resolveElementStyleAndZOrder(
        registry: FyreElementRegistry
    ) -> (modifierCollection: ModifierCollection, zOrderBase: Int) {
        let isContextSpecific = registry.isContextSpecificModifierView(node.tagName)
        guard node.hasEffectiveStyle, let parser = activeModifierParser else {
            return (.empty, parentZOrder)
        }

        if isContextSpecific {
            // Context-specific views (Text, Image, Shape) apply their own modifiers,
            // so only inspect cached parsed modifiers when `zIndex` appears in effective styles.
            let mayContainZIndex = node.resolvedStyleStatements?.contains(where: { $0.contains("zIndex") })
                ?? (node.style?.contains("zIndex") ?? false)
            guard mayContainZIndex else {
                return (.empty, parentZOrder)
            }
            let parsed = parser.parse(for: node)
            let zOffset = Self.explicitZIndex(in: parsed.allAsViewModifiers).map(Self.zIndexOffset(from:)) ?? 0
            return (.empty, Self.saturatingAdd(parentZOrder, zOffset))
        }

        let parsed = parser.parse(for: node)
        if parsed.hasIssues {
            reportModifierIssuesIfNeeded(parsed, style: node.effectiveStyleDescription)
        }
        let zOffset = Self.explicitZIndex(in: parsed.allAsViewModifiers).map(Self.zIndexOffset(from:)) ?? 0
        return (parsed.allAsViewModifiers, Self.saturatingAdd(parentZOrder, zOffset))
    }

    /// The first `zIndex` of a style, because for SwiftUI the innermost one counts.
    static func explicitZIndex(in modifiers: ModifierCollection) -> Double? {
        for entry in modifiers.modifiers {
            if case .zIndex(let value) = entry.modifier as? ZIndexModifier { return value }
        }
        return nil
    }

    /// The `fyreGroupZIndex` for what is inside this element.
    private func childGroupZIndex(registry: FyreElementRegistry, modifiers: ModifierCollection) -> Double {
        if Self.groupTags.contains(node.tagName) { return Self.explicitZIndex(in: modifiers) ?? groupZIndex }
        // These elements apply their style themselves, and it needs the value.
        return registry.isContextSpecificModifierView(node.tagName) ? groupZIndex : 0
    }

    private static func zIndexOffset(from explicitZIndex: Double) -> Int {
        guard explicitZIndex.isFinite else { return 0 }
        // Quantize to 0.01 precision clamped to [-1_000, +1_000] * 16_384 = [-1_638_400_000, +1_638_400_000],
        // preserving distinct sub-integer zIndex ordering and fitting safely inside 32-bit Int (watchOS).
        let clamped = min(max(explicitZIndex, -1_000.0), 1_000.0)
        let quantized = Int((clamped * 100.0).rounded())
        return quantized * 16_384
    }

    private static func saturatingAdd(_ a: Int, _ b: Int) -> Int {
        let (sum, overflow) = a.addingReportingOverflow(b)
        if overflow {
            return b >= 0 ? Int.max : Int.min
        }
        return sum
    }

    @ViewBuilder
    private var trackedElementView: some View {
        let isStructural = Self.structuralContainerTags.contains(node.tagName)
        if let registry = activeEngine?.registry {
            let styleAndZOrder = resolveElementStyleAndZOrder(registry: registry)
            let content = focusingWrongControl(
                resolvedElementView(
                    registry: registry,
                    modifierCollection: styleAndZOrder.modifierCollection,
                    zOrderBase: styleAndZOrder.zOrderBase
                ),
                registry: registry
            )
            .modifier(
                FyreAccessibilityBridgeModifier(
                    node: node,
                    isFrozenSnapshot: isFrozenSnapshot,
                    isStructuralContainer: isStructural
                )
            )
            if isStructural {
                content
            } else {
                content
                    .modifier(
                        NodeGeometryTrackingModifier(
                            node: node,
                            session: activeSession,
                            renderedText: nil,
                            zOrderBase: styleAndZOrder.zOrderBase
                        )
                    )
            }
        } else {
            let content = unknownElementFallback(boundContext: nodeContext)
                .modifier(
                    FyreAccessibilityBridgeModifier(
                        node: node,
                        isFrozenSnapshot: isFrozenSnapshot,
                        isStructuralContainer: isStructural
                    )
                )
            if isStructural {
                content
            } else {
                content
                    .modifier(
                        NodeGeometryTrackingModifier(
                            node: node,
                            session: activeSession,
                            renderedText: nil,
                            zOrderBase: parentZOrder
                        )
                    )
            }
        }
    }

    /// A control of a form takes the focus when its value is wrong. A text field has its own focus for that.
    @ViewBuilder
    private func focusingWrongControl(_ content: some View, registry: FyreElementRegistry) -> some View {
        if registry.elementDescriptor(for: node.tagName)?.formRole == .control,
           !node.isTextField, node.isInWebForm
        {
            content.modifier(FyreWrongValueFocus(node: node))
        } else {
            content
        }
    }

    @ViewBuilder
    private func resolvedElementView(
        registry: FyreElementRegistry,
        modifierCollection: ModifierCollection,
        zOrderBase: Int
    ) -> some View {
        let boundContext = nodeContext
        let renderResult = registry.renderViewResult(for: node, onError: { error in
            FyreDiagnostics.emit(
                code: .view001,
                message: "View builder for '<\(node.tagName)>' threw an error: \(error.localizedDescription) — falling back to rendering children.",
                hint: "Inspect the registered view builder for '<\(node.tagName)>' and validate required attributes before throwing.",
                node: node,
                session: activeSession,
                dedupeKey: "view-error:\(node.id):\(node.tagName)",
                deferSessionRecord: true
            )
        })

        switch renderResult {
        case .rendered(let rendered):
            // Always apply `.modifier(modifierCollection)` on the same structural branch so
            // toggling `style=""` <-> `style="opacity(0.5)"` never flips `_ConditionalContent`
            // and destroys descendant SwiftUI `@State` / focus / IME drafts.
            // Apply style modifiers INSIDE `.environment(node)` / `.environment(\.fyreContext, ...)`
            // so node-aware modifiers always resolve this node rather than its parent.
            // An element that applies its style itself has the effects there, too.
            let style = registry.isContextSpecificModifierView(node.tagName)
                ? modifierCollection.keeping(node.stateToKeep)
                : modifierCollection.on(node)
            let groupZIndex = childGroupZIndex(registry: registry, modifiers: modifierCollection)
            // Here and not in a modifier of its own, `if` takes nothing from the stack.
            if FyreControlAttributes.areOnControl(node) {
                rendered
                    .modifier(FyreControlAttributes(node: node))
                    .environment(\.fyreGroupZIndex, groupZIndex)
                    .modifier(style)
                    .environment(node)
                    .environment(\.fyreContext, boundContext)
                    .environment(\.fyreZOrder, zOrderBase)
            } else {
                rendered
                    .environment(\.fyreGroupZIndex, groupZIndex)
                    .modifier(style)
                    .environment(node)
                    .environment(\.fyreContext, boundContext)
                    .environment(\.fyreZOrder, zOrderBase)
            }

        case .failedFallback(let fallbackView):
            // Do not distribute `node.style` across every child inside the fallback Group.
            fallbackView
                .environment(node)
                .environment(\.fyreContext, boundContext)
                .environment(\.fyreZOrder, zOrderBase)

        case .unknown:
            unknownElementFallback(boundContext: boundContext)
        }
    }

    private func reportModifierIssuesIfNeeded(_ parsed: ParsedModifierCollection, style: String) {
        guard FyreDiagnostics.minimumSeverity <= .warning, parsed.hasIssues else {
            return
        }
        FyreDiagnostics.reportModifierIssues(parsed, style: style, on: node, session: activeSession)
    }

    @ViewBuilder
    private func unknownElementFallback(boundContext: FyreRenderContext) -> some View {
        let _ = emitUnknownTagDiagnostic()
        SwiftUI.Group {
            node.childrenViews()
        }
        .environment(node)
        .environment(\.fyreContext, boundContext)
    }

    private func emitUnknownTagDiagnostic() {
        guard FyreDiagnostics.minimumSeverity <= .warning else { return }

        guard let registry = activeEngine?.registry else {
            FyreDiagnostics.emit(
                code: .env001,
                message: "Cannot resolve '<\(node.tagName)>' because FyreEngine is missing from SwiftUI environment — rendering children fallback.",
                hint: "Host this view inside FyreView or attach .fyreSessionEnvironment(session).",
                node: node,
                session: activeSession,
                dedupeKey: "missing-engine:\(node.id):\(node.tagName)",
                deferSessionRecord: true
            )
            return
        }

        if let suggestion = registry.suggestedViewTag(for: node.tagName) {
            FyreDiagnostics.emit(
                code: .tag002,
                message: "Unsupported tag '<\(node.tagName)>' (VML tags are strictly case-sensitive). Did you mean '<\(suggestion)>'? Rendering children fallback.",
                hint: "Rename '<\(node.tagName)>' to '<\(suggestion)>' in your VML template.",
                node: node,
                session: activeSession,
                dedupeKey: "tag-case:\(node.id):\(node.tagName)",
                deferSessionRecord: true
            )
        } else {
            FyreDiagnostics.emit(
                code: .tag001,
                message: "Unsupported element '<\(node.tagName)>' is not registered in FyreElementRegistry — rendering children fallback.",
                hint: "Check spelling, verify OS/platform support, or register it before the engine starts: engine.registry.registerView(\"\(node.tagName)\") { ... }.",
                node: node,
                session: activeSession,
                dedupeKey: "tag-unknown:\(node.id):\(node.tagName)",
                deferSessionRecord: true
            )
        }
    }

    @ViewBuilder
    private var textBody: some View {
        if !node.textValue.allSatisfy(\.isXMLWhitespace) {
            let text = TextView.normalizeTextSegment(node.textValue)
            SwiftUI.Text(text)
                .environment(node)
                .environment(\.fyreContext, nodeContext)
                .modifier(
                    NodeGeometryTrackingModifier(
                        node: node,
                        session: activeSession,
                        renderedText: text,
                        zOrderBase: parentZOrder
                    )
                )
        }
    }
}

/// Reports where an element is, and whether it is on the screen. Structural containers do not get it, so that they have
/// no `@State` for each node.
///
/// It measures views in the background of the element. A modifier around the element itself would make one view of all
/// it shows. The stack or list around it would then no longer see its `zIndex`, its `tag` or that it shows nothing.
@MainActor
struct NodeGeometryTrackingModifier: ViewModifier {
    let node: FyreNode
    let session: FyreTabSession?
    /// Only a text node has one.
    let renderedText: String?
    let zOrderBase: Int

    @Environment(\.fyrePointer) private var pointer

    /// Non-observable box holding the views of the element and the last reported node, so that changing it never sets
    /// off a SwiftUI update.
    @MainActor
    final class RenderStateBox {
        /// Almost every element is one view.
        private var views: [WeakTrackedView] = []
        weak var lastNode: FyreNode?

        private var shownViews: [TrackedView] { views.compactMap(\.view).filter(\.isShown) }

        var isShown: Bool { !shownViews.isEmpty }

        /// The frame around all views that are shown, or `nil` while nobody asks.
        var frame: FyreRect? {
            let frames = shownViews.compactMap(\.frame)
            return frames.first.map { frames.dropFirst().reduce($0, NodeGeometryTrackingModifier.union) }
        }

        func add(_ view: TrackedView) {
            guard !views.contains(where: { $0.view === view }) else { return }
            views.removeAll { $0.view == nil }
            views.append(WeakTrackedView(view: view))
        }

        func set(_ element: PagePointer.Element?) {
            for view in shownViews { view.element = element }
        }
    }

    // Lazily allocated on first lifecycle/geometry callback so SwiftUI body passes do not
    // construct throwaway RenderStateBox instances on every evaluation.
    @State private var stateBox: RenderStateBox?

    private func resolvedStateBox() -> RenderStateBox {
        if let existing = stateBox {
            return existing
        }
        let created = RenderStateBox()
        stateBox = created
        return created
    }

    func body(content: Content) -> some View {
        content.background {
            if let wrongValue = node.wrongValue {
                FyreWrongValueMarker(node: node, wrongValue: wrongValue).id(ObjectIdentifier(wrongValue))
            }
            if let session {
                ViewTracker(
                    measurement: session.measurement,
                    row: node.enclosingMeasuredRow,
                    onMove: { report($0, to: session) },
                    onAppear: { report($0, to: session) },
                    onDisappear: { _ in viewDisappeared(from: session) }
                )
                // Every element listens here, so this is one listener for all three. It costs less than `onEveryChange`, but can
                // tell of the same values again.
                .onReceive(Just((node.instanceID, zOrderBase, renderedText))) { _ in elementChanged(in: session) }
            }
        }
    }

    private var element: PagePointer.Element? {
        pointer.map { PagePointer.Element(node: node, pointer: $0) }
    }

    private func report(_ view: TrackedView, to session: FyreTabSession) {
        resolvedStateBox().add(view)
        view.element = element
        report(to: session)
    }

    private func report(to session: FyreTabSession) {
        let box = resolvedStateBox()
        guard box.isShown, session.store.node(for: node.id) === node else { return }
        box.lastNode = node
        if node.renderStates.last !== box {
            node.renderStates.removeAll { $0 === box || !$0.isShown }
            node.renderStates.append(box)
        }
        node.lastReportedIsRendered = true
        node.enclosingMeasuredRow.map(session.measurement.noteShown)
        guard let frame = box.frame else { return }
        session.enqueueGeometryUpdate(
            node: node,
            frame: frame,
            isRendered: true,
            zOrderBase: zOrderBase,
            renderedText: renderedText
        )
    }

    private func viewDisappeared(from session: FyreTabSession) {
        if resolvedStateBox().isShown {
            report(to: session)
        } else {
            reportGone(node, to: session)
        }
    }

    private func elementChanged(in session: FyreTabSession) {
        if let previousNode = resolvedStateBox().lastNode, previousNode !== node {
            reportGone(previousNode, to: session)
        }
        resolvedStateBox().set(element)
        report(to: session)
    }

    private func reportGone(_ node: FyreNode, to session: FyreTabSession) {
        let box = resolvedStateBox()
        let states = node.renderStates.filter { $0 === box || $0.isShown }
        node.renderStates = states.filter { $0 !== box }
        guard states.last === box, session.store.node(for: node.id) === node else { return }
        // SwiftUI updates a view once more that it is about to replace. Then another one still shows the element.
        let other = node.renderStates.last
        node.lastReportedIsRendered = other != nil
        // An element that has never been measured is not in the snapshot.
        guard let frame = other?.frame ?? node.lastReportedFrame else { return }
        session.enqueueGeometryUpdate(
            node: node,
            frame: frame,
            isRendered: other != nil,
            zOrderBase: node.lastReportedZOrderBase,
            renderedText: nil
        )
    }

    private static func union(_ first: FyreRect, _ second: FyreRect) -> FyreRect {
        let x = min(first.x, second.x)
        let y = min(first.y, second.y)
        return FyreRect(
            x: x,
            y: y,
            width: max(first.x + first.width, second.x + second.width) - x,
            height: max(first.y + first.height, second.y + second.height) - y
        )
    }
}

private struct WeakTrackedView {
    weak var view: TrackedView?
}
