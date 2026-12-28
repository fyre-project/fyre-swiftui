import os
import SwiftUI
import FyreBridge

extension EnvironmentValues {
    @Entry var fyreNamespace: Namespace.ID? = nil
    @Entry var fyreIsFrozenSnapshot: Bool = false
    @Entry var fyreZOrder: Int = 0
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
            // What opens above a stack, a column, a list or a toolbar is no longer in it.
            .environment(\.fyreNearestStack, nil)
            .environment(\.fyreIsInColumn, false)
            .environment(\.fyreSelectedRows, nil)
            .environment(\.fyreIsInToolbar, false)
            .environment(session)
            .environment(session.engine)
            .environment(session.engine.modifierParser)
            .environment(\.fyreNamespace, namespace)
            .environment(\.fyreContext, FyreRenderContext(session: session, namespace: namespace))
    }
}

/// Renders a single ``FyreNode``, and holds nothing else.
///
/// When a container changes, SwiftUI gets a new `NodeView` for each element in it, and runs those that are not the same as before.
/// At the start of an app, it compares their bytes for that, and those of an `@Environment` can differ each time. It compares the
/// values only after a job in the background has looked at the type, which can take long on a busy device.
@MainActor
struct NodeView: View {
    let node: FyreNode

    init(node: FyreNode) {
        self.node = node
    }

    var body: some View {
        NodeContent(node: node)
    }
}

/// The views of all children of an element. SwiftUI leaves them alone when something else changes in the element.
struct ChildViews: View {
    let nodes: [FyreNode.DisambiguatedChildNode]

    var body: some View {
        ForEach(nodes) { NodeView(node: $0.node) }
    }
}

/// Renders a ``FyreNode`` using the runtime ``FyreElementRegistry``,
/// applies `style="..."` SwiftUI modifiers, and says where it is in
/// ``FyreTabSession/geometry`` when somebody asks.
///
/// SwiftUI follows whatever a `body` reads, and each of these bodies costs time when a page opens and closes. So only this view reads the
/// element, and hands on what the views and modifiers inside of it need. An element with a state of its own, such as a text field, reads it
/// once more.
@MainActor
struct NodeContent: View {
    private static let logger = Logger(subsystem: "FyreSwiftUI", category: "NodeView")

    /// Structural SwiftUI container tags whose layout traits (such as `Section` inside
    /// `Form`/`List`, `GridRow` inside `Grid`, transparent `Group` and `WebForm`, or `NamespaceContext`)
    /// must not be wrapped in layout-measuring geometry modifiers. Concrete child views
    /// inside them still report geometry.
    private static let structuralContainerTags: Set<String> = [
        "Section", "Group", "WebForm", "GridRow",
        "ToolbarItem", "ToolbarItemGroup", "ToolbarSpacer", "ToolbarTitleMenu",
        "TableRow", "TableColumn", "NamespaceContext",
        "vml", "body",
    ]

    /// The structural containers whose children belong to the view around them.
    private static let groupTags: Set<String> = ["Section", "Group", "WebForm", "GridRow", "NamespaceContext"]

    /// Elements that never show anything, wherever they are.
    static let nonVisualDocumentTags: Set<String> = [
        "head", "link", "meta", "title", "script", "style", "FontFace",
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

    let node: FyreNode

    // The context also has the engine and the session. To read one of them by its type takes SwiftUI as long as all of these.
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreZOrder) private var parentZOrder
    @Environment(\.fyreGroupZIndex) private var groupZIndex
    @Environment(\.fyreOpener) private var opener
    @Environment(\.fyreButtonsTakeFocus) private var buttonsTakeFocus
    @Environment(\.fyrePointer) private var pointer
    @Environment(\.timeZone) private var timeZone
    @State private var views = ShownElement.Views()

    private var activeSession: FyreTabSession? { fyreContext.session }

    private var nodeContext: FyreRenderContext {
        fyreContext.withNode(node).withFrozenSnapshot(isFrozenSnapshot)
    }

    var body: some View {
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
        case _ where Self.nonVisualDocumentTags.contains(node.tagName):
            EmptyView()
        case "vml":
            if let bodyNode = node.children.first(where: { $0.kind == .element && $0.tagName == "body" }) {
                NodeView(node: bodyNode)
            } else {
                ForEach(FyreNode.disambiguatedChildren(node.renderableNonTemplateChildren())) { item in
                    NodeView(node: item.node)
                }
            }
        case "NavigationStack", "body":
            // Never wrap <NavigationStack>, or the <body> around it, in `.id(explicitID)` — toggling or changing
            // its `id` attribute would tear down SwiftUI's NavigationStack state.
            trackedElementView
        default:
            if let explicitID = node.explicitID, !explicitID.isEmpty {
                if node.viewGeneration > 0 {
                    trackedElementView.id(node.viewGeneration).id(explicitID)
                } else {
                    trackedElementView.id(explicitID)
                }
            } else {
                trackedElementView
            }
        }
    }

    private func resolveElementStyleAndZOrder(
        registry: FyreElementRegistry
    ) -> (modifierCollection: ModifierCollection, zOrderBase: Int) {
        let isContextSpecific = registry.isContextSpecificModifierView(node.tagName)
        guard node.hasEffectiveStyle, let parser = fyreContext.modifierParser else {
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
    private func childGroupZIndex(modifiers: ModifierCollection) -> Double {
        Self.groupTags.contains(node.tagName) ? Self.explicitZIndex(in: modifiers) ?? groupZIndex : 0
    }

    static func zIndexOffset(from explicitZIndex: Double) -> Int {
        guard explicitZIndex.isFinite else { return 0 }
        // Quantize to 0.01 precision clamped to [-1_000, +1_000] * 16_384 = [-1_638_400_000, +1_638_400_000],
        // preserving distinct sub-integer zIndex ordering and fitting safely inside 32-bit Int (watchOS).
        let clamped = min(max(explicitZIndex, -1_000.0), 1_000.0)
        let quantized = Int((clamped * 100.0).rounded())
        return quantized * 16_384
    }

    static func saturatingAdd(_ a: Int, _ b: Int) -> Int {
        let (sum, overflow) = a.addingReportingOverflow(b)
        if overflow {
            return b >= 0 ? Int.max : Int.min
        }
        return sum
    }

    @ViewBuilder
    private var trackedElementView: some View {
        let isStructural = Self.structuralContainerTags.contains(node.tagName)
        if let registry = fyreContext.engine?.registry {
            let styleAndZOrder = resolveElementStyleAndZOrder(registry: registry)
            let view = resolvedElementView(
                registry: registry,
                modifierCollection: styleAndZOrder.modifierCollection,
                zOrderBase: styleAndZOrder.zOrderBase
            )
            let content = withAccessibility(view, isStructural: isStructural)
            if isStructural {
                content
            } else {
                markingWrongValue(tracked(content, zOrderBase: styleAndZOrder.zOrderBase), registry: registry)
            }
        } else {
            let content = withAccessibility(unknownElementFallback(boundContext: nodeContext), isStructural: isStructural)
            if isStructural {
                content
            } else {
                tracked(content, zOrderBase: parentZOrder)
            }
        }
    }

    /// Lets the tab know where the element is. This is no modifier of its own, for which SwiftUI would need more time.
    private func tracked(_ content: some View, zOrderBase: Int, renderedText: String? = nil) -> some View {
        let element = ShownElement(
            node: node, session: activeSession, pointer: pointer, renderedText: renderedText, zOrderBase: zOrderBase, views: views
        )
        element.elementChanged()
        return content.background { element.tracker }
    }

    /// Most elements have nothing for VoiceOver, and a long page opens faster without an empty layer around each of them.
    @ViewBuilder
    private func withAccessibility(_ content: some View, isStructural: Bool) -> some View {
        let bridge = FyreAccessibilityBridgeModifier(node: node, isFrozenSnapshot: isFrozenSnapshot, isStructuralContainer: isStructural)
        if bridge.isNeeded {
            content.modifier(bridge)
        } else {
            content.disabled(node.isDisabled)
        }
    }

    /// Inside the style of the element, so that nothing else is in what has the focus.
    private func withFocus(_ control: AnyView, registry: FyreElementRegistry) -> AnyView {
        guard FyreControlFocus.isNeeded(for: node, in: registry, buttonsTakeFocus: buttonsTakeFocus) else { return control }
        return AnyView(control.modifier(FyreControlFocus(node: node, session: activeSession, isFrozen: isFrozenSnapshot)))
    }

    /// Only what takes part in a form can have a wrong value.
    @ViewBuilder
    private func markingWrongValue(_ content: some View, registry: FyreElementRegistry) -> some View {
        if registry.elementDescriptor(for: node.tagName)?.formRole ?? .none != .none {
            content.modifier(FyreWrongValueMark(node: node))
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
        if registry.isBuiltInText(node.tagName) {
            // A long page has thousands of texts, so this has no `AnyView`. A text applies its style itself, and puts its element into the
            // environment only where the style can ask for it.
            TextView(node: node, in: FyreElementSurroundings(
                context: nodeContext, timeZone: timeZone,
                environment: FyreElementEnvironment(node: node, context: nodeContext, zOrder: zOrderBase), groupZIndex: groupZIndex
            )).body
        } else {
            registeredView(registry: registry, modifierCollection: modifierCollection, zOrderBase: zOrderBase)
        }
    }

    @ViewBuilder
    private func registeredView(
        registry: FyreElementRegistry,
        modifierCollection: ModifierCollection,
        zOrderBase: Int
    ) -> some View {
        let boundContext = nodeContext
        let surroundings = FyreElementSurroundings(context: boundContext, timeZone: timeZone)
        let renderResult = registry.renderViewResult(for: node, in: surroundings, onError: { error in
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
        case .rendered(let view):
            let rendered = withFocus(view, registry: registry)
            // Always apply `.modifier(modifierCollection)` on the same structural branch so
            // toggling `style=""` <-> `style="opacity(0.5)"` never flips `_ConditionalContent`
            // and destroys descendant SwiftUI `@State` / focus / IME drafts.
            // Apply style modifiers INSIDE `.environment(node)` / `.environment(\.fyreContext, ...)`
            // so node-aware modifiers always resolve this node rather than its parent.
            let innerZIndex = childGroupZIndex(modifiers: modifierCollection)
            // Here and not in a modifier of its own, `if` takes nothing from the stack.
            if FyreControlAttributes.areOnControl(node) {
                rendered
                    .modifier(FyreControlAttributes(node: node))
                    .environment(\.fyreGroupZIndex, innerZIndex)
                    .modifier(modifierCollection.on(node, groupZIndex: groupZIndex))
                    .environment(node)
                    .environment(\.fyreContext, boundContext)
                    .environment(\.fyreZOrder, zOrderBase)
            } else if registry.isContextSpecificModifierView(node.tagName) {
                // An image or a shape applies its style itself. A second, empty layer around each of them would only take time.
                rendered
                    .zIndex(groupZIndex)
                    .environment(node)
                    .environment(\.fyreContext, boundContext)
                    .environment(\.fyreZOrder, zOrderBase)
            } else {
                rendered
                    .environment(\.fyreGroupZIndex, innerZIndex)
                    .modifier(modifierCollection.on(node, groupZIndex: groupZIndex))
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

        case .unknown where registry.isContent(node.tagName):
            let _ = reportContent()
            EmptyView()

        case .unknown:
            unknownElementFallback(boundContext: boundContext)
        }
    }

    private func reportContent() {
        FyreDiagnostics.emit(
            code: .view002,
            message: "<\(node.tagName)> is no view, and shows nothing here.",
            hint: "Put it into the view that it is a part of.",
            node: node,
            session: activeSession,
            dedupeKey: "content-outside:\(node.id)",
            deferSessionRecord: true
        )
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

        guard let registry = fyreContext.engine?.registry else {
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
        if !node.textValue.allSatisfy(\.isVMLWhitespace) {
            let text = TextView.normalizeTextSegment(node.textValue)
            let content = tracked(SwiftUI.Text(text), zOrderBase: parentZOrder, renderedText: text)
            if node.hasHadFocus {
                content.modifier(FyreVoiceOverGoal(nodeID: node.id))
            } else {
                content
            }
        }
    }
}

/// Tells the tab where an element is, and whether it is on the screen. Structural containers do not have it.
///
/// It measures views in the background of the element. A modifier around the element itself would make one view of all
/// it shows. The stack or list around it would then no longer see its `zIndex`, its `tag` or that it shows nothing.
@MainActor
struct ShownElement {
    /// Holds the views of the element and the last reported node. SwiftUI does not follow it, so that changing it never sets off an update.
    @MainActor
    final class Views {
        /// Almost every element is one view.
        private var views: [WeakTrackedView] = []
        fileprivate weak var lastNode: FyreNode?

        nonisolated init() {}

        private var shownViews: [TrackedView] { views.compactMap(\.view).filter(\.isShown) }

        var isShown: Bool { !shownViews.isEmpty }

        /// The frame around all views that are shown, or `nil` while nobody asks.
        fileprivate var frame: FyreRect? {
            let frames = shownViews.compactMap(\.frame)
            return frames.first.map { frames.dropFirst().reduce($0, ShownElement.union) }
        }

        fileprivate func add(_ view: TrackedView) {
            guard !views.contains(where: { $0.view === view }) else { return }
            views.removeAll { $0.view == nil }
            views.append(WeakTrackedView(view: view))
        }

        fileprivate func set(_ element: PagePointer.Element?) {
            for view in shownViews { view.element = element }
        }
    }

    let node: FyreNode
    let session: FyreTabSession?
    let pointer: PagePointer?
    /// Only a text node has one.
    let renderedText: String?
    let zOrderBase: Int
    let views: Views

    /// Goes behind each view of the element.
    var tracker: some View {
        // Without a condition. If there could be nothing behind each text of a page, SwiftUI would need a quarter more time to open it.
        ViewTracker(measurement: session?.measurement, row: node.enclosingMeasuredRow) { event, view in
            switch event {
            case .appeared, .moved: report(view)
            case .disappeared: viewDisappeared()
            }
        }
    }

    /// Runs whenever something about the element may have changed. To listen for that behind each element would take SwiftUI a twentieth more time
    /// to open a long page.
    func elementChanged() {
        guard let session else { return }
        if let previousNode = views.lastNode, previousNode !== node { reportGone(previousNode, to: session) }
        guard views.isShown else { return }
        views.set(element)
        report(to: session)
    }

    private var element: PagePointer.Element? {
        pointer.map { PagePointer.Element(node: node, pointer: $0) }
    }

    private func report(_ view: TrackedView) {
        guard let session else { return }
        views.add(view)
        view.element = element
        report(to: session)
    }

    private func report(to session: FyreTabSession) {
        guard views.isShown, session.store.node(for: node.id) === node else { return }
        views.lastNode = node
        if node.renderStates.last !== views {
            node.renderStates.removeAll { $0 === views || !$0.isShown }
            node.renderStates.append(views)
        }
        node.lastReportedIsRendered = true
        node.enclosingMeasuredRow.map(session.measurement.noteShown)
        guard let frame = views.frame else { return }
        session.enqueueGeometryUpdate(
            node: node,
            frame: frame,
            isRendered: true,
            zOrderBase: zOrderBase,
            renderedText: renderedText
        )
    }

    private func viewDisappeared() {
        guard let session else { return }
        if views.isShown {
            report(to: session)
        } else {
            reportGone(node, to: session)
        }
    }

    private func reportGone(_ node: FyreNode, to session: FyreTabSession) {
        let shown = node.renderStates.filter { $0 === views || $0.isShown }
        node.renderStates = shown.filter { $0 !== views }
        session.elementHasGone()
        guard shown.last === views, session.store.node(for: node.id) === node else { return }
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
