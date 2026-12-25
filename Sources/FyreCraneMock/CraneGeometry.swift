import CCraneMock
import FyreBridge

/// The copy of a ``GeometrySnapshot`` that the mock engine keeps.
final class CraneGeometry: @unchecked Sendable {
    private let handle: OpaquePointer

    /// Lets the engine know where the elements of a tab are, for example to scroll a page back to where the user was.
    static func follow(_ geometry: GeometrySnapshot, of tabID: FyreTabID, in host: OpaquePointer) {
        let copy = CraneGeometry()
        crane_mock_host_set_geometry(host, tabID, copy.handle)
        geometry.onReport { copy.take($0) }
    }

    private init() {
        guard let handle = crane_geometry_create() else { fatalError("The engine has no memory left") }
        self.handle = handle
    }

    deinit {
        crane_geometry_destroy(handle)
    }

    private func take(_ report: GeometrySnapshot.Report) {
        switch report {
        case .element(let id, let geometry):
            let frame = geometry.frame
            withCraneBytes(geometry.renderedText ?? "") { text in
                crane_geometry_update_node(
                    handle,
                    id,
                    crane_rect_t(x: frame.x, y: frame.y, width: frame.width, height: frame.height),
                    geometry.isRendered,
                    Int64(geometry.zOrder),
                    false,
                    crane_scroll_metrics_t(),
                    geometry.renderedText != nil,
                    text
                )
            }
        case .scroll(let id, let metrics, let isFromUser):
            let scroll = crane_scroll_metrics_t(
                offset_x: metrics.offsetX,
                offset_y: metrics.offsetY,
                content_width: metrics.contentWidth,
                content_height: metrics.contentHeight,
                viewport_width: metrics.viewportWidth,
                viewport_height: metrics.viewportHeight
            )
            crane_geometry_update_scroll(handle, id, scroll, isFromUser)
        case .firstRow(let row, let scrollView):
            crane_geometry_update_first_row(handle, scrollView, row ?? 0)
        case .removed(let ids):
            for id in ids { crane_geometry_remove_node(handle, id) }
        case .viewport(let viewport):
            crane_geometry_update_viewport(handle, crane_viewport_metrics_t(
                width: viewport.width,
                height: viewport.height,
                scale_factor: viewport.scaleFactor,
                refresh_rate_hz: viewport.refreshRateHz
            ))
        case .reset:
            crane_geometry_reset(handle)
        }
    }
}
