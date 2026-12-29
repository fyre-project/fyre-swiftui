import SwiftUI
#if os(visionOS)
import UIKit
#endif

extension View {
    /// Goes around each native page, and lets the bar above it follow what the page puts there.
    ///
    /// On a Vision Pro, a bar with a title or a button has a blur. SwiftUI takes both away in the middle of a layout of the page, and UIKit only takes the
    /// blur away with the next one. If nothing else changes, that never comes, and the top of the page stays blurred. SwiftUI alone does that, too, but not
    /// as often (#494). This can go when `blurOfBar` in `PageInPlaceTests` passes without it.
    func correctsBar() -> some View {
        #if os(visionOS)
        background { BarOfPage() }
        #else
        self
        #endif
    }
}

#if os(visionOS)
private struct BarOfPage: UIViewRepresentable {
    final class ListenerView: UIView {
        private var changes: [NSKeyValueObservation] = []

        override func didMoveToWindow() {
            super.didMoveToWindow()
            changes = []
            guard window != nil else { return }
            let controllers = sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }
            guard let page = controllers.first(where: { $0.parent is UINavigationController }) else { return }
            /// Lets the page lay out once more after a change, still before the next frame.
            func follow<Value>(_ part: KeyPath<UINavigationItem, Value>) -> NSKeyValueObservation {
                page.navigationItem.observe(part) { [weak page] _, _ in
                    MainActor.assumeIsolated { page?.viewIfLoaded?.setNeedsLayout() }
                }
            }
            changes = [
                follow(\.title), follow(\.titleView), follow(\.leadingItemGroups), follow(\.centerItemGroups), follow(\.trailingItemGroups),
                follow(\.pinnedTrailingGroup),
            ]
        }
    }

    func makeUIView(context: Context) -> ListenerView {
        let view = ListenerView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ListenerView, context: Context) {}
}
#endif
