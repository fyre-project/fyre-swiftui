import Synchronization

/// Where an element was when the client last measured it.
public struct FyreNodeGeometry: Sendable, Equatable {
    public var frame: FyreRect
    public var isRendered: Bool
    public var zOrder: Int
    public var renderedText: String?

    public init(frame: FyreRect, isRendered: Bool, zOrder: Int = 0, renderedText: String? = nil) {
        self.frame = frame
        self.isRendered = isRendered
        self.zOrder = zOrder
        self.renderedText = renderedText
    }
}

/// Where the elements of a tab are, and how far its scroll views have scrolled.
///
/// The client writes it, and an engine reads it from any thread, without waiting for the main actor. An engine that keeps the
/// positions itself listens from the start of the tab, with ``onReport(_:)``.
public final class GeometrySnapshot: Sendable {
    /// What the client says.
    public enum Report: Sendable, Equatable {
        case element(FyreNodeID, FyreNodeGeometry)
        /// `isFromUser` says that the user scrolls this view right now, with a finger, a wheel, a key or a scroll bar.
        case scroll(FyreNodeID, FyreScrollMetrics, isFromUser: Bool)
        /// The first row of a list on the screen, or `nil` if there is none. The next ``scroll(_:_:isFromUser:)`` of the list makes it
        /// out of date.
        case firstRow(FyreNodeID?, of: FyreNodeID)
        case removed([FyreNodeID])
        case viewport(FyreViewportMetrics)
        /// All elements are gone. The viewport stays.
        case reset
    }

    private struct State: Sendable {
        var elements: [FyreNodeID: (geometry: FyreNodeGeometry, update: UInt64)] = [:]
        var scrolls: [FyreNodeID: FyreScrollMetrics] = [:]
        var viewport = FyreViewportMetrics()
        var updates: UInt64 = 0
        var listeners: [@Sendable (Report) -> Void] = []
    }

    private let state = Mutex(State())

    public init() {}

    /// From now on, `listener` hears each report, on the thread of the client.
    public func onReport(_ listener: @escaping @Sendable (Report) -> Void) {
        state.withLock { $0.listeners.append(listener) }
    }

    /// Changes something, and then tells it to all who listen.
    private func report(_ report: Report, _ change: (inout State) -> Void) {
        let listeners = state.withLock { state in
            change(&state)
            return state.listeners
        }
        for listener in listeners { listener(report) }
    }

    // MARK: - What the Client Says

    /// A frame that is not finite changes nothing. A negative size counts as 0.
    public func updateNode(
        _ nodeID: FyreNodeID,
        frame: FyreRect,
        isRendered: Bool,
        zOrder: Int = 0,
        renderedText: String? = nil
    ) {
        guard [frame.x, frame.y, frame.width, frame.height].allSatisfy(\.isFinite) else { return }
        let frame = FyreRect(x: frame.x, y: frame.y, width: max(0, frame.width), height: max(0, frame.height))
        let geometry = FyreNodeGeometry(frame: frame, isRendered: isRendered, zOrder: zOrder, renderedText: renderedText)
        report(.element(nodeID, geometry)) { state in
            state.updates += 1
            state.elements[nodeID] = (geometry, state.updates)
        }
    }

    public func updateNodes(
        _ updates: [(nodeID: FyreNodeID, frame: FyreRect, isRendered: Bool, zOrder: Int, renderedText: String?)]
    ) {
        for update in updates {
            updateNode(
                update.nodeID,
                frame: update.frame,
                isRendered: update.isRendered,
                zOrder: update.zOrder,
                renderedText: update.renderedText
            )
        }
    }

    /// Numbers that are not finite change nothing. A negative size counts as 0, and an offset can be negative while a view bounces.
    ///
    /// `isFromUser` says that the user scrolls this view right now. The engine remembers where the user has left each view,
    /// and stops scrolling a page back once the user scrolls it.
    public func updateScroll(_ nodeID: FyreNodeID, metrics: FyreScrollMetrics, isFromUser: Bool) {
        let sizes = [metrics.contentWidth, metrics.contentHeight, metrics.viewportWidth, metrics.viewportHeight]
        guard ([metrics.offsetX, metrics.offsetY] + sizes).allSatisfy(\.isFinite) else { return }
        let metrics = FyreScrollMetrics(
            offsetX: metrics.offsetX,
            offsetY: metrics.offsetY,
            contentWidth: max(0, metrics.contentWidth),
            contentHeight: max(0, metrics.contentHeight),
            viewportWidth: max(0, metrics.viewportWidth),
            viewportHeight: max(0, metrics.viewportHeight)
        )
        report(.scroll(nodeID, metrics, isFromUser: isFromUser)) { $0.scrolls[nodeID] = metrics }
    }

    /// Says that `row` is the first row of a list on the screen, or `nil` if there is none. Call this when the list comes to
    /// rest, after its last ``updateScroll(_:metrics:isFromUser:)``: the next step makes it out of date.
    public func updateFirstRow(of scrollView: FyreNodeID, to row: FyreNodeID?) {
        report(.firstRow(row, of: scrollView)) { _ in }
    }

    public func removeNode(_ nodeID: FyreNodeID) {
        removeNodes([nodeID])
    }

    /// Forgets where these elements are, what they show, and how far they have scrolled.
    public func removeNodes(_ ids: some Sequence<FyreNodeID>) {
        // The sequence can ask this object while it runs.
        let ids = Array(ids)
        report(.removed(ids)) { state in
            for id in ids {
                state.elements[id] = nil
                state.scrolls[id] = nil
            }
        }
    }

    /// Numbers that are not finite, or a scale or a refresh rate of 0 or less, change nothing. A negative size counts as 0.
    public func updateViewport(_ viewport: FyreViewportMetrics) {
        guard [viewport.width, viewport.height, viewport.scaleFactor, viewport.refreshRateHz].allSatisfy(\.isFinite),
              viewport.scaleFactor > 0, viewport.refreshRateHz > 0 else { return }
        let viewport = FyreViewportMetrics(
            width: max(0, viewport.width),
            height: max(0, viewport.height),
            scaleFactor: viewport.scaleFactor,
            refreshRateHz: viewport.refreshRateHz
        )
        report(.viewport(viewport)) { $0.viewport = viewport }
    }

    /// Forgets all elements, but not the viewport.
    public func reset() {
        report(.reset) { state in
            state.elements = [:]
            state.scrolls = [:]
        }
    }

    // MARK: - What an Engine Asks

    public func layoutBox(for nodeID: FyreNodeID) -> FyreRect? {
        state.withLock { $0.elements[nodeID]?.geometry.frame }
    }

    /// Empty if the element is not on the screen.
    public func clientRects(for nodeID: FyreNodeID) -> [FyreRect] {
        let geometry = state.withLock { $0.elements[nodeID]?.geometry }
        return geometry.map { $0.isRendered ? [$0.frame] : [] } ?? []
    }

    public func isRendered(_ nodeID: FyreNodeID) -> Bool {
        state.withLock { $0.elements[nodeID]?.geometry.isRendered ?? false }
    }

    public func scrollPosition(for nodeID: FyreNodeID) -> FyreScrollMetrics? {
        state.withLock { $0.scrolls[nodeID] }
    }

    public func renderedText(for nodeID: FyreNodeID) -> String? {
        state.withLock { $0.elements[nodeID]?.geometry.renderedText }
    }

    /// The element in front at this point. Of two with the same `zOrder`, it is the one that has been updated last.
    public func hitTest(x: Double, y: Double) -> FyreNodeID? {
        let elements = state.withLock { $0.elements }
        return elements.filter { $0.value.geometry.isRendered && $0.value.geometry.frame.contains(x: x, y: y) }
            .max { ($0.value.geometry.zOrder, $0.value.update) < ($1.value.geometry.zOrder, $1.value.update) }?.key
    }

    public func viewport() -> FyreViewportMetrics {
        state.withLock { $0.viewport }
    }

    /// The number of elements whose place is known.
    package var trackedNodeCount: Int {
        state.withLock { $0.elements.count }
    }
}
