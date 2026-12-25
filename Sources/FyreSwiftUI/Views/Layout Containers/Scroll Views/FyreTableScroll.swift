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
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    private(set) var metrics: FyreScrollMetrics?
    var topInset: Double { Double(insets.top) }
    private var insets: NSEdgeInsets { scrollView?.contentView.contentInsets ?? NSEdgeInsets() }
    @ObservationIgnored private weak var scrollView: NSScrollView?

    /// The rows on the screen, and those that are so close to it that the table has prepared them.
    var rowsOnScreen: [MeasuredRow] {
        guard let table = scrollView?.documentView as? NSTableView, table.window != nil else { return [] }
        let rows = table.rows(in: table.preparedContentRect)
        return (rows.lowerBound..<rows.upperBound).compactMap {
            table.rowView(atRow: $0, makeIfNecessary: false)?.measuredRow
        }
    }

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

/// An invisible view inside each row. It tells `FyreTableScroll` which scroll view the table has, and knows where the row is.
struct FyreTableScrollFinder: NSViewRepresentable {
    let tableScroll: FyreTableScroll
    let row: MeasuredRow

    final class FinderView: NSView {
        var tableScroll: FyreTableScroll?
        weak var row: MeasuredRow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tableScroll?.follow(enclosingScrollView)
        }

        /// Whether the row is on the screen, or so close to it that the table has prepared it.
        var isRowNeeded: Bool {
            var view: NSView = self
            while let parent = view.superview {
                if let table = parent as? NSTableView { return view.frame.intersects(table.preparedContentRect) }
                view = parent
            }
            return true
        }
    }

    func makeNSView(context: Context) -> FinderView {
        let view = FinderView()
        view.tableScroll = tableScroll
        return view
    }

    func updateNSView(_ view: FinderView, context: Context) {
        view.tableScroll = tableScroll
        view.row = row
        // AppKit keeps this view for a while after the row has left the screen, or throws it away. A row that comes back then gets a new one.
        row.isNeeded = { [weak view] in view?.isRowNeeded == true }
    }
}

private extension NSView {
    /// The row whose finder is inside this view.
    var measuredRow: MeasuredRow? {
        (self as? FyreTableScrollFinder.FinderView)?.row ?? subviews.lazy.compactMap(\.measuredRow).first
    }
}
#endif
