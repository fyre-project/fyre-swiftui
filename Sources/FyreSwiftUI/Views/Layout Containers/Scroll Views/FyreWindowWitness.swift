#if os(macOS)
import AppKit
import SwiftUI

/// Goes behind a view, and says when that is about to come into a window, and when it is about to leave it. SwiftUI does not say so about the first
/// page of a stack.
struct FyreWindowWitness: NSViewRepresentable {
    let onMove: (_ isInWindow: Bool) -> Void

    final class WitnessView: NSView {
        var onMove: (_ isInWindow: Bool) -> Void = { _ in }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            onMove(newWindow != nil)
        }
    }

    func makeNSView(context: Context) -> WitnessView {
        let view = WitnessView()
        view.onMove = onMove
        return view
    }

    func updateNSView(_ view: WitnessView, context: Context) { view.onMove = onMove }
}
#endif
