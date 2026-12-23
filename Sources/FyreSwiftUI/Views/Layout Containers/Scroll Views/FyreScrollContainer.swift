import FyreBridge
import SwiftUI

/// Lets a `<ScrollView>`, `<List>`, `<Table>` or `<Form>` follow the scroll commands of the page and report its position.
struct FyreScrollContainer: ViewModifier {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreFormScrolls) private var formScrolls

    private struct Position: Equatable {
        let metrics: FyreScrollMetrics
        let topInset: Double
    }

    /// Does not update the view, because it changes at every step of a scroll.
    private final class LastPosition {
        var value: Position?
    }

    @State private var position = ScrollPosition()
    @State private var lastPosition = LastPosition()
    @State private var lastCommandID: UInt64 = 0
    /// Repeats the last scroll. The next command stops it.
    @State private var repetition: Task<Void, Never>?
    /// Scrolls to the exact place after an animation. A lazy stack only guesses how high the rows on the way are.
    @State private var correction: (() -> Void)?
    #if os(macOS)
    @State private var tableScroll = FyreTableScroll()
    #endif

    /// The session, unless the page is frozen.
    private var liveSession: FyreTabSession? {
        isFrozenSnapshot || fyreContext.isFrozenSnapshot ? nil : session ?? fyreContext.session
    }

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .scrollPosition($position)
                .onScrollGeometryChange(for: Position.self) {
                    Position(metrics: FyreScrollMetrics($0), topInset: $0.contentInsets.top)
                } action: { _, position in
                    report(position)
                }
                .onReturn(to: node, isFrozen: liveSession == nil) { lastPosition.value.map(report) }
                .onScrollPhaseChange { oldPhase, newPhase in
                    guard newPhase != .animating else { return }
                    if oldPhase == .animating, newPhase == .idle { correction?() }
                    correction = nil
                }
                .onAppear { carryOutCommands(with: proxy) }
                .onChange(of: liveSession?.scrollCommandRevision) { carryOutCommands(with: proxy) }
                #if os(macOS)
                .environment(\.fyreTableScroll, tableScroll)
                .onChange(of: tableScroll.metrics) { _, metrics in
                    metrics.map { report(Position(metrics: $0, topInset: tableScroll.topInset)) }
                }
                #endif
        }
    }

    private func report(_ position: Position) {
        lastPosition.value = position
        node.topInset = position.topInset
        guard let liveSession, liveSession.store.node(for: node.id) === node else { return }
        // For a form that does not scroll, SwiftUI reports the position of a scroll view inside it.
        if node.tagName == "Form", !formScrolls, node.shownChildren.contains(where: { !$0.outermostScrollContainers.isEmpty }) {
            return
        }
        liveSession.geometry.updateScroll(node.id, metrics: position.metrics)
        liveSession.notifyLayoutUpdated()
    }

    // MARK: - Commands

    private func carryOutCommands(with proxy: ScrollViewProxy) {
        guard let liveSession else { return }
        // A command that an outer container passes on can come after a newer one. Then the newer one counts.
        for command in liveSession.takeScrollCommands(for: node) where command.id > lastCommandID {
            lastCommandID = command.id
            repetition?.cancel()
            correction = nil
            let animation: Animation? = command.animated ? .default : nil
            switch command.target {
            case let .offset(_, x, y):
                withAnimation(animation) { position.scrollTo(x: x, y: y) }
                if animation == nil { repeatScroll(toX: x, y: y) }
            case let .node(nodeID, anchor):
                guard let target = liveSession.store.node(for: nodeID) else { continue }
                // The view of a container inside this one may only exist after this one has scrolled to it.
                let inner = target.path(in: node).dropLast().first(where: \.isScrollContainer)
                scroll(to: inner ?? target, anchor: UnitPoint(anchor), animation: animation, with: proxy) {
                    inner.map { liveSession.pass(command, to: $0) }
                }
            }
        }
    }

    /// On macOS 27.0, a new lazy stack goes back to its start when it has built its first rows.
    ///
    /// Only scrolls if the position is not reached: after a scroll to the place where it already is, SwiftUI can miss
    /// the next command.
    private func repeatScroll(toX x: Double, y: Double) {
        repetition = Task {
            for _ in 0..<2 {
                await Task.yield()
                guard !Task.isCancelled, let metrics = liveSession?.geometry.scrollPosition(for: node.id) else { return }
                if !metrics.isScrolled(toX: x, y: y) { position.scrollTo(x: x, y: y) }
            }
        }
    }

    private func scroll(
        to target: FyreNode,
        anchor: UnitPoint?,
        animation: Animation?,
        with proxy: ScrollViewProxy,
        completion: @escaping () -> Void
    ) {
        let path = target.path(in: node)
        #if os(macOS)
        // A list on a Mac guesses the height of rows that it has not built, and an animation then ends somewhere else.
        let animation = node.tagName == "List" && !target.lastReportedIsRendered ? nil : animation
        #endif
        func scroll() {
            withAnimation(animation) {
                // First to the row, because SwiftUI ignores an element that it has not built yet.
                for element in path {
                    proxy.scrollTo(element, anchor: anchor)
                }
            }
        }
        scroll()
        if animation != nil { correction = scroll }
        // Once the row has been built, its height and what is inside it are known.
        repetition = Task {
            for _ in 0..<2 {
                await Task.yield()
                guard !Task.isCancelled else { break }
                scroll()
            }
            completion()
        }
    }
}

/// Finds a row of a `<Form>`. On a Mac, SwiftUI does not find it by its other ids.
struct FyreFormRowID: Hashable {
    let viewID: FyreNodeID
}

@MainActor
private extension ScrollViewProxy {
    /// Scrolls to `node` by each id that its view can have. SwiftUI ignores the others.
    func scrollTo(_ node: FyreNode, anchor: UnitPoint?) {
        #if !os(tvOS) && !os(watchOS)
        if node.tagName == "TableRow" {
            scrollTo(Table.rowID(for: node), anchor: anchor)
            return
        }
        #endif
        scrollTo(node.baseRenderID, anchor: anchor)
        if let id = node.explicitID, !id.isEmpty {
            scrollTo(id, anchor: anchor)
        }
        scrollTo(FyreFormRowID(viewID: node.viewID), anchor: anchor)
    }
}

extension FyreNode {
    var isScrollContainer: Bool {
        kind == .element && ["ScrollView", "List", "Table", "Form"].contains(tagName)
    }

    /// The outermost element around this one that can scroll.
    var outermostScrollContainer: FyreNode? {
        var container: FyreNode?
        var ancestor = parent
        while let node = ancestor {
            if node.isScrollContainer { container = node }
            ancestor = node.parent
        }
        return container
    }

    /// This element if it can scroll, or else the first ones inside it that can.
    var outermostScrollContainers: [FyreNode] {
        var containers: [FyreNode] = []
        var stack = [self]
        while let node = stack.popLast() {
            if node.isScrollContainer {
                containers.append(node)
            } else {
                stack.append(contentsOf: node.shownChildren.reversed())
            }
        }
        return containers
    }

    /// The first row of this list, table or form that no bar covers. Headers do not count, because they can stay on
    /// screen while their rows scroll.
    var firstRowOnScreen: FyreNode? {
        guard let top = lastReportedFrame.map({ $0.y + topInset }) else { return nil }
        func isOnScreen(_ node: FyreNode) -> Bool {
            guard node.lastReportedIsRendered, let frame = node.lastReportedFrame else { return false }
            return frame.y + frame.height > top + 1
        }
        var stack = Array(children.reversed())
        while let node = stack.popLast() {
            if node.templateName == "header" || node.templateName == "footer" { continue }
            if isOnScreen(node) || (node.tagName == "TableRow" && node.children.contains(where: isOnScreen)) {
                return node
            }
            if !NodeView.isMeasured(node) {
                stack.append(contentsOf: node.children.reversed())
            }
        }
        return nil
    }

    /// The elements from `ancestor` down to this one, without `ancestor`.
    func path(in ancestor: FyreNode) -> [FyreNode] {
        var path: [FyreNode] = []
        var next: FyreNode? = self
        while let node = next, node !== ancestor {
            path.append(node)
            next = node.parent
        }
        return path.reversed()
    }
}

private extension FyreScrollMetrics {
    /// Whether this is the place where a scroll to this position ends. Nothing scrolls beyond the end.
    func isScrolled(toX x: Double, y: Double) -> Bool {
        abs(offsetX - max(min(x, contentWidth - viewportWidth), 0)) < 1
            && abs(offsetY - max(min(y, contentHeight - viewportHeight), 0)) < 1
    }

    init(_ geometry: ScrollGeometry) {
        func finite(_ value: CGFloat) -> Double {
            value.isFinite ? Double(value) : 0
        }
        self.init(
            offsetX: finite(geometry.contentOffset.x),
            offsetY: finite(geometry.contentOffset.y),
            contentWidth: finite(geometry.contentSize.width),
            contentHeight: finite(geometry.contentSize.height),
            viewportWidth: finite(geometry.visibleRect.width),
            viewportHeight: finite(geometry.visibleRect.height)
        )
    }
}

private extension UnitPoint {
    init?(_ anchor: FyreScrollAnchor) {
        switch anchor {
        case .top: self = .top
        case .center: self = .center
        case .bottom: self = .bottom
        case .leading: self = .leading
        case .trailing: self = .trailing
        case .nearest: return nil
        }
    }
}
