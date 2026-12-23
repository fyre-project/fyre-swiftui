import CCraneMock
import Foundation
import Synchronization

/// Snapshot of layout, visibility, scroll, and text metrics for a single rendered node.
public struct FyreNodeGeometry: Sendable, Equatable {
    public var frame: FyreRect
    public var isRendered: Bool
    public var zOrder: Int
    public var scroll: FyreScrollMetrics?
    public var renderedText: String?

    public init(
        frame: FyreRect,
        isRendered: Bool,
        zOrder: Int = 0,
        scroll: FyreScrollMetrics? = nil,
        renderedText: String? = nil
    ) {
        self.frame = frame
        self.isRendered = isRendered
        self.zOrder = zOrder
        self.scroll = scroll
        self.renderedText = renderedText
    }
}

/// Lock-protected, actor-agnostic snapshot of rendered node geometry and viewport metrics,
/// backed directly by the shared thread-safe `crane_geometry_t` engine in `CCraneMock`.
///
/// Designed with zero `@MainActor` isolation so engine threads (such as a browser layout/JS
/// thread) can read layout boxes and perform hit-testing synchronously without hopping to the
/// main actor or risking deadlock.
public final class GeometrySnapshot: @unchecked Sendable {
    /// What the client says about a scroll view.
    enum ScrollReport: Sendable, Equatable {
        case position(of: FyreNodeID, offsetY: Double, isFromUser: Bool)
        case firstRow(of: FyreNodeID, FyreNodeID?)
    }

    private let handle: OpaquePointer

    /// Hears each report. The engine does not give them back, so a test listens here.
    let onScrollReport = Mutex<(@Sendable (ScrollReport) -> Void)?>(nil)

    public init() {
        guard let ptr = crane_geometry_create() else {
            fatalError("crane_geometry_create failed to allocate GeometrySnapshot")
        }
        self.handle = ptr
    }

    deinit {
        crane_geometry_destroy(handle)
    }

    /// Updates or inserts layout geometry for `nodeID`, preserving any existing scroll metrics.
    ///
    /// Frames with non-finite coordinates or extents (`NaN`, `±Infinity`) are rejected.
    /// Negative `width` or `height` values are clamped to `0`.
    public func updateNode(
        _ nodeID: FyreNodeID,
        frame: FyreRect,
        isRendered: Bool,
        zOrder: Int = 0,
        renderedText: String? = nil
    ) {
        let cFrame = crane_rect_t(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
        let emptyScroll = crane_scroll_metrics_t()
        if let renderedText {
            withCraneBytes(renderedText) { textBytes in
                crane_geometry_update_node(
                    handle,
                    nodeID,
                    cFrame,
                    isRendered,
                    Int64(zOrder),
                    false,
                    emptyScroll,
                    true,
                    textBytes
                )
            }
        } else {
            crane_geometry_update_node(
                handle,
                nodeID,
                cFrame,
                isRendered,
                Int64(zOrder),
                false,
                emptyScroll,
                false,
                crane_bytes_t(ptr: nil, len: 0)
            )
        }
    }

    /// Batch-updates layout geometry for multiple nodes.
    ///
    /// Entries with non-finite frames are skipped; negative `width` or `height` values are clamped to `0`.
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

    /// Updates scroll metrics for `nodeID`, ignoring payloads containing non-finite values.
    ///
    /// Negative `contentWidth`, `contentHeight`, `viewportWidth`, and `viewportHeight` extents
    /// are clamped to `0`, while negative `offsetX`/`offsetY` values are preserved for overscroll bounce.
    ///
    /// `isFromUser` says that the user scrolls this view right now. The engine remembers where the user has left each view,
    /// and stops scrolling a page back once the user scrolls it.
    public func updateScroll(_ nodeID: FyreNodeID, metrics: FyreScrollMetrics, isFromUser: Bool) {
        let cScroll = crane_scroll_metrics_t(
            offset_x: metrics.offsetX,
            offset_y: metrics.offsetY,
            content_width: metrics.contentWidth,
            content_height: metrics.contentHeight,
            viewport_width: metrics.viewportWidth,
            viewport_height: metrics.viewportHeight
        )
        crane_geometry_update_scroll(handle, nodeID, cScroll, isFromUser)
        onScrollReport.withLock(\.self)?(.position(of: nodeID, offsetY: metrics.offsetY, isFromUser: isFromUser))
    }

    /// Says that `row` is the first row of a list on the screen, or `nil` if there is none. Call this when the list comes to
    /// rest, after its last ``updateScroll(_:metrics:isFromUser:)``: the next step makes it out of date.
    public func updateFirstRow(of scrollView: FyreNodeID, to row: FyreNodeID?) {
        crane_geometry_update_first_row(handle, scrollView, row ?? 0)
        onScrollReport.withLock(\.self)?(.firstRow(of: scrollView, row))
    }

    /// Lets the engine read the scroll positions of a tab here, so that it can scroll a page back to where the user was.
    func attach(to host: OpaquePointer, tabID: FyreTabID) {
        crane_mock_host_set_geometry(host, tabID, handle)
    }

    /// Removes geometry, rendered text, and scroll metrics for a single node.
    public func removeNode(_ nodeID: FyreNodeID) {
        crane_geometry_remove_node(handle, nodeID)
    }

    /// Removes geometry, rendered text, and scroll metrics for a sequence of node IDs.
    ///
    /// Non-contiguous sequences are materialized before removing so lazy or custom sequences
    /// that inspect this snapshot during iteration cannot observe mid-removal state or deadlock.
    public func removeNodes<S: Sequence>(_ ids: S) where S.Element == FyreNodeID {
        let handledContiguously: Bool? = ids.withContiguousStorageIfAvailable { buffer in
            for id in buffer {
                crane_geometry_remove_node(handle, id)
            }
            return true
        }
        if handledContiguously != nil {
            return
        }
        let materialized = Array(ids)
        for id in materialized {
            crane_geometry_remove_node(handle, id)
        }
    }

    /// Updates the current viewport dimensions and display metrics.
    ///
    /// Rejects non-finite metrics as well as non-positive `scaleFactor` or `refreshRateHz`.
    /// Negative `width` or `height` values are clamped to `0`.
    public func updateViewport(_ viewport: FyreViewportMetrics) {
        let cVP = crane_viewport_metrics_t(
            width: viewport.width,
            height: viewport.height,
            scale_factor: viewport.scaleFactor,
            refresh_rate_hz: viewport.refreshRateHz
        )
        crane_geometry_update_viewport(handle, cVP)
    }

    /// Clears all tracked node geometries, rendered texts, and scroll metrics while preserving the current viewport.
    public func reset() {
        crane_geometry_reset(handle)
    }

    /// Returns the stored layout rectangle for `nodeID`, or `nil` if not tracked.
    public func layoutBox(for nodeID: FyreNodeID) -> FyreRect? {
        var rect = crane_rect_t()
        guard crane_geometry_get_layout_box(handle, nodeID, &rect) else {
            return nil
        }
        return FyreRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }

    /// Returns client rectangles for `nodeID`, or an empty array when the node is unknown or not rendered.
    public func clientRects(for nodeID: FyreNodeID) -> [FyreRect] {
        guard crane_geometry_is_rendered(handle, nodeID) else {
            return []
        }
        var rect = crane_rect_t()
        guard crane_geometry_get_layout_box(handle, nodeID, &rect) else {
            return []
        }
        return [FyreRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)]
    }

    /// Returns whether `nodeID` is currently marked as rendered.
    public func isRendered(_ nodeID: FyreNodeID) -> Bool {
        crane_geometry_is_rendered(handle, nodeID)
    }

    /// Returns the most recently reported scroll metrics for `nodeID`, if any.
    public func scrollPosition(for nodeID: FyreNodeID) -> FyreScrollMetrics? {
        var scroll = crane_scroll_metrics_t()
        guard crane_geometry_get_scroll(handle, nodeID, &scroll) else {
            return nil
        }
        return FyreScrollMetrics(
            offsetX: scroll.offset_x,
            offsetY: scroll.offset_y,
            contentWidth: scroll.content_width,
            contentHeight: scroll.content_height,
            viewportWidth: scroll.viewport_width,
            viewportHeight: scroll.viewport_height
        )
    }

    /// Returns the most recently reported rendered text for `nodeID`, if any.
    public func renderedText(for nodeID: FyreNodeID) -> String? {
        var owned = crane_owned_bytes_t()
        guard crane_geometry_get_rendered_text(handle, nodeID, &owned) else {
            return nil
        }
        defer { crane_bytes_free(owned) }
        return craneOwnedBytesToString(owned)
    }

    /// Performs synchronous point hit-testing across all rendered nodes.
    ///
    /// Returns the node with the highest `zOrder` whose frame contains `(x, y)`, breaking ties
    /// in favor of the most recently updated node.
    public func hitTest(x: Double, y: Double) -> FyreNodeID? {
        var outNodeID: crane_node_id = 0
        guard crane_geometry_hit_test(handle, x, y, &outNodeID) else {
            return nil
        }
        return outNodeID
    }

    /// Returns the current viewport metrics.
    public func viewport() -> FyreViewportMetrics {
        let vp = crane_geometry_get_viewport(handle)
        return FyreViewportMetrics(
            width: vp.width,
            height: vp.height,
            scaleFactor: vp.scale_factor,
            refreshRateHz: vp.refresh_rate_hz
        )
    }

    /// Number of nodes currently tracked with layout geometry.
    public var trackedNodeCount: Int {
        Int(crane_geometry_tracked_count(handle))
    }
}
