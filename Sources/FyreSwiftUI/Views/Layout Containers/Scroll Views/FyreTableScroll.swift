#if os(macOS)
import AppKit
import FyreBridge
import SwiftUI

extension EnvironmentValues {
    /// Set inside a `<Table>`.
    @Entry var fyreTableScroll: FyreTableScroll?
}

/// The position of a `<Table>`. On a Mac, `onScrollGeometryChange` says nothing about a table.
@Observable
@MainActor
final class FyreTableScroll: NSObject {
    private(set) var metrics: FyreScrollMetrics?
    var topInset: Double { Double(insets.top) }
    private var insets: NSEdgeInsets { scrollView?.contentView.contentInsets ?? NSEdgeInsets() }
    @ObservationIgnored private weak var scrollView: NSScrollView?

    func follow(_ newScrollView: NSScrollView?) {
        guard let newScrollView, let document = newScrollView.documentView, newScrollView !== scrollView else { return }
        scrollView = newScrollView
        observe(NSView.boundsDidChangeNotification, of: newScrollView.contentView)
        observe(NSView.frameDidChangeNotification, of: newScrollView.contentView)
        observe(NSView.frameDidChangeNotification, of: document)
        update()
    }

    private func observe(_ name: Notification.Name, of view: NSView) {
        view.postsBoundsChangedNotifications = true
        view.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(update), name: name, object: view)
    }

    @objc private func update() {
        guard let visible = scrollView?.contentView.bounds, let content = scrollView?.documentView?.frame.size else { return }
        let newMetrics = FyreScrollMetrics(
            offsetX: visible.minX + insets.left,
            offsetY: visible.minY + insets.top,
            contentWidth: content.width,
            contentHeight: content.height,
            viewportWidth: visible.width - insets.left - insets.right,
            viewportHeight: visible.height - insets.top - insets.bottom
        )
        if metrics != newMetrics {
            metrics = newMetrics
        }
    }
}

/// An invisible view inside a cell. It tells `FyreTableScroll` which scroll view the table has.
struct FyreTableScrollFinder: NSViewRepresentable {
    let tableScroll: FyreTableScroll

    final class FinderView: NSView {
        var tableScroll: FyreTableScroll?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tableScroll?.follow(enclosingScrollView)
        }
    }

    func makeNSView(context: Context) -> FinderView {
        let view = FinderView()
        view.tableScroll = tableScroll
        return view
    }

    func updateNSView(_ view: FinderView, context: Context) {
        view.tableScroll = tableScroll
    }
}
#endif
