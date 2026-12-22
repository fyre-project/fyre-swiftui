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
            .environment(session)
            .environment(session.engine)
            .environment(session.engine.modifierParser)
            .environment(\.fyreNamespace, namespace)
            .environment(\.fyreContext, FyreRenderContext(session: session, namespace: namespace))
    }
}

/// Renders a single ``FyreNode`` using the runtime ``FyreElementRegistry``,
/// applies `style="..."` SwiftUI modifiers, and reports live layout geometry
/// back to ``FyreTabSession/geometry``.
@MainActor
public struct NodeView: View {
    private static let logger = Logger(subsystem: "FyreSwiftUI", category: "NodeView")

    /// Structural SwiftUI container tags whose layout traits (such as `Section` inside
    /// `Form`/`List`, `GridRow` inside `Grid`, transparent `Group`, or `NamespaceContext`)
    /// must not be wrapped in layout-measuring geometry modifiers. Concrete child views
    /// inside them still report geometry.
    private static let structuralContainerTags: Set<String> = [
        "Section", "Group", "GridRow",
        "ToolbarItem", "ToolbarItemGroup", "ToolbarSpacer", "ToolbarTitleMenu",
        "TableRow", "TableColumn", "NamespaceContext", "FontFace",
        "vml", "body", "head", "link", "meta", "title",
    ]

    /// The structural containers whose children belong to the view around them.
    private static let groupTags: Set<String> = ["Section", "Group", "GridRow", "NamespaceContext"]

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

    @ViewBuilder
    private var elementBody: some View {
        switch node.tagName {
        case "head", "link", "meta", "title", "script", "style":
            EmptyView()
        case "vml":
            if let bodyNode = node.children.first(where: { $0.kind == .element && $0.tagName == "body" }) {
                NodeView(node: bodyNode)
            } else {
                let renderable = node.renderableNonTemplateChildren().filter { child in
                    !(child.kind == .element && Self.nonVisualDocumentTags.contains(child.tagName))
                }
                ForEach(FyreNode.disambiguatedChildren(renderable)) { item in
                    NodeView(node: item.node)
                }
            }
        case "body":
            if let explicitID = node.explicitID, !explicitID.isEmpty {
                node.childrenViews()
                    .id(explicitID)
            } else {
                node.childrenViews()
            }
        case "NavigationStack":
            // Never wrap <NavigationStack> in `.id(explicitID)` — toggling or changing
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
    private static func explicitZIndex(in modifiers: ModifierCollection) -> Double? {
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
            let content = resolvedElementView(
                registry: registry,
                modifierCollection: styleAndZOrder.modifierCollection,
                zOrderBase: styleAndZOrder.zOrderBase
            )
            .modifier(
                FyreAccessibilityBridgeModifier(
                    node: node,
                    isFrozenSnapshot: isFrozenSnapshot,
                    isStructuralContainer: isStructural
                )
            )
            if isFrozenSnapshot || isStructural {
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
            if isFrozenSnapshot || isStructural {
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

    @ViewBuilder
    private func resolvedElementView(
        registry: FyreElementRegistry,
        modifierCollection: ModifierCollection,
        zOrderBase: Int
    ) -> some View {
        let boundContext = nodeContext
        let renderResult = registry.renderViewResult(for: node, onError: { error in
            FyreDiagnostics.emit(
                severity: .error,
                category: .view,
                code: "FYRE-VIEW-001",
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
            rendered
                .modifier(FyreControlAttributes(node: node))
                .environment(\.fyreGroupZIndex, childGroupZIndex(registry: registry, modifiers: modifierCollection))
                .modifier(modifierCollection.keeping(isFrozenSnapshot ? [] : node.stateToKeep))
                .environment(node)
                .environment(\.fyreContext, boundContext)
                .environment(\.fyreZOrder, zOrderBase)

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
                severity: .warning,
                category: .environment,
                code: "FYRE-ENV-001",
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
                severity: .warning,
                category: .tag,
                code: "FYRE-TAG-002",
                message: "Unsupported tag '<\(node.tagName)>' (VML tags are strictly case-sensitive). Did you mean '<\(suggestion)>'? Rendering children fallback.",
                hint: "Rename '<\(node.tagName)>' to '<\(suggestion)>' in your VML template.",
                node: node,
                session: activeSession,
                dedupeKey: "tag-case:\(node.id):\(node.tagName)",
                deferSessionRecord: true
            )
        } else {
            FyreDiagnostics.emit(
                severity: .warning,
                category: .tag,
                code: "FYRE-TAG-001",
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
            if isFrozenSnapshot {
                SwiftUI.Text(text)
                    .environment(node)
                    .environment(\.fyreContext, nodeContext)
            } else {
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
}

/// Reports where an element is. Only live, non-structural nodes get it, so that frozen snapshots and structural
/// containers have no `@State` for each node.
///
/// It measures views in the background of the element. A modifier around the element itself would make one view of all
/// it shows. The stack or list around it would then no longer see its `zIndex`, its `tag` or that it shows nothing.
@MainActor
private struct NodeGeometryTrackingModifier: ViewModifier {
    let node: FyreNode
    let session: FyreTabSession?
    /// Only a text node has one.
    let renderedText: String?
    let zOrderBase: Int

    /// Non-observable box holding the last reported frame, node identity, and unique
    /// ownership token so updating it inside `.onGeometryChange` never triggers a redundant
    /// SwiftUI body invalidation and stale `.onDisappear` callbacks cannot clobber a newer live view.
    @MainActor
    private final class RenderStateBox {
        private static var nextOwnerID: UInt64 = 0

        let ownerID: UInt64
        /// The views of the element. Almost every element is one view.
        private var views: [WeakTrackedView] = []
        var lastFrame: FyreRect = .zero
        var lastNodeID: FyreNodeID = 0
        var lastInstanceID: UInt64 = 0
        var lastZOrderBase: Int = 0
        weak var lastNode: FyreNode?

        /// The frame around all views that are shown.
        var frame: FyreRect? {
            let frames = views.compactMap { $0.view?.isShown == true ? $0.view?.frame : nil }
            return frames.first.map { frames.dropFirst().reduce($0, NodeGeometryTrackingModifier.union) }
        }

        func add(_ view: TrackedView) {
            views.removeAll { $0.view == nil }
            views.append(WeakTrackedView(view: view))
        }

        init() {
            Self.nextOwnerID &+= 1
            if Self.nextOwnerID == 0 {
                Self.nextOwnerID = 1
            }
            self.ownerID = Self.nextOwnerID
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
            ViewTracker(onMove: frameChanged, onAppear: viewAppeared, onDisappear: viewDisappeared)
                .onChange(of: node.instanceID) { nodeChanged() }
                .onChange(of: zOrderBase) { reportCurrentFrame(force: true) }
                .onChange(of: renderedText) { textChanged() }
        }
    }

    private func reportCurrentFrame(force: Bool = false) {
        let box = resolvedStateBox()
        guard let rect = box.frame,
              let session,
              session.store.node(for: node.id) === node
        else {
            return
        }
        let sameNodeInstance = box.lastInstanceID == node.instanceID && box.lastNodeID == node.id
        let ownerMatches = node.activeGeometryOwnerID == box.ownerID
        // Short-circuit unchanged frames before touching GeometrySnapshot locks.
        if !force
            && sameNodeInstance
            && ownerMatches
            && rect == box.lastFrame
            && zOrderBase == box.lastZOrderBase
        {
            return
        }
        box.lastNodeID = node.id
        box.lastInstanceID = node.instanceID
        box.lastNode = node
        box.lastFrame = rect
        box.lastZOrderBase = zOrderBase
        node.activeGeometryOwnerID = box.ownerID
        session.enqueueGeometryUpdate(
            node: node,
            frame: rect,
            isRendered: true,
            zOrderBase: zOrderBase,
            renderedText: renderedText
        )
    }

    private func frameChanged(of view: TrackedView, to newFrame: CGRect) {
        guard let rect = Self.sanitizedRect(from: newFrame) else {
            return
        }
        if view.frame == nil { resolvedStateBox().add(view) }
        view.frame = rect
        reportCurrentFrame()
    }

    private func viewAppeared(_ view: TrackedView) {
        let wasShown = view.isShown
        view.isShown = true
        if !wasShown || resolvedStateBox().lastInstanceID != node.instanceID {
            reportCurrentFrame(force: true)
        }
    }

    private func viewDisappeared(_ view: TrackedView) {
        let box = resolvedStateBox()
        view.isShown = false
        guard box.frame == nil else {
            reportCurrentFrame(force: true)
            return
        }
        guard let session,
              session.store.node(for: node.id) === node,
              node.activeGeometryOwnerID == box.ownerID
        else {
            return
        }
        session.enqueueGeometryUpdate(
            node: node,
            frame: box.lastFrame,
            isRendered: false,
            zOrderBase: box.lastZOrderBase,
            renderedText: nil
        )
    }

    private func nodeChanged() {
        let box = resolvedStateBox()
        if let previousNode = box.lastNode,
           previousNode !== node,
           previousNode.activeGeometryOwnerID == box.ownerID,
           let session,
           session.store.node(for: previousNode.id) === previousNode
        {
            session.enqueueGeometryUpdate(
                node: previousNode,
                frame: box.lastFrame,
                isRendered: false,
                zOrderBase: box.lastZOrderBase,
                renderedText: nil
            )
        }
        if box.frame != nil {
            reportCurrentFrame(force: true)
        } else {
            box.lastNode = node
            box.lastNodeID = node.id
            box.lastInstanceID = node.instanceID
        }
    }

    private func textChanged() {
        guard let frame = resolvedStateBox().frame, frame.width > 0 || frame.height > 0 else { return }
        reportCurrentFrame(force: true)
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

    private static func sanitizedRect(from frame: CGRect) -> FyreRect? {
        let x = Double(frame.origin.x)
        let y = Double(frame.origin.y)
        let width = Double(frame.size.width)
        let height = Double(frame.size.height)
        guard x.isFinite, y.isFinite, width.isFinite, height.isFinite else {
            return nil
        }
        return FyreRect(
            x: x,
            y: y,
            width: max(0, width),
            height: max(0, height)
        )
    }
}

/// Where one view of an element is. A view that has disappeared keeps its frame, because it can appear again.
@MainActor
private final class TrackedView {
    var frame: FyreRect?
    var isShown = true

    nonisolated init() {}
}

private struct WeakTrackedView {
    weak var view: TrackedView?
}

/// Sits behind one view of an element and says where it is.
private struct ViewTracker: View {
    let onMove: (TrackedView, CGRect) -> Void
    let onAppear: (TrackedView) -> Void
    let onDisappear: (TrackedView) -> Void

    @State private var view = TrackedView()

    var body: some View {
        Color.clear
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { newFrame in
                onMove(view, newFrame)
            }
            .onAppear { onAppear(view) }
            .onDisappear { onDisappear(view) }
    }
}
