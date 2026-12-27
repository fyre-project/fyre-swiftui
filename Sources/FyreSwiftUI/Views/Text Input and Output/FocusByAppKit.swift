#if os(macOS)
import AppKit
import SwiftUI

/// Gives a text control the keyboard with AppKit if SwiftUI has not done that a moment after the client has asked for it.
///
/// SwiftUI leaves this request lying when the user comes back to a page: on macOS 26 in one of four cases, and after a step over two pages also on
/// macOS 27. Whatever the user types next would go nowhere. The cause is not known (#429).
///
/// SwiftUI only answers such a request when something else gets the keyboard, and then after all newer ones. So a control that is no longer to have
/// the focus takes its request back.
@MainActor
final class FocusByAppKit {
    /// SwiftUI mostly needs 100 ms for this. The longest in 398 tries on slow Macs were 275 ms.
    private static let patience = Duration.milliseconds(300)

    /// Is behind the control, so it finds it.
    fileprivate weak var anchor: NSView?
    private var wait: Task<Void, Never>?
    private var monitor: Any?
    private var takeBack: (() -> Void)?

    /// The client has asked SwiftUI to give `node` the focus. If the control has no keyboard a moment later, and nobody has moved the focus since,
    /// it gets it once. Otherwise `takeBack` tells SwiftUI that nobody wants that any more.
    func expectFocus(on node: FyreNode, in session: FyreTabSession, takeBack: @escaping () -> Void) {
        stop()
        guard let request = session.store.focusRequest, request.nodeID == node.id else { return }
        // The page can still be on its way into the window.
        let window = anchor?.window ?? session.window
        let responder = window?.firstResponder
        self.takeBack = takeBack
        // A key does not count: until the control has the keyboard, what somebody types goes nowhere and moves nothing.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.giveUp()
            return event
        }
        wait = Task { [weak self, weak session, weak node, weak window, weak responder] in
            await session?.sleep(Self.patience)
            guard !Task.isCancelled, let self else { return }
            guard let session, let node, let window, session.store.focusRequest == request, session.store.node(for: node.id) === node,
                  !node.isDisabled, let control = control(in: window),
                  // Without a focus, the window itself is the first responder, for example when the page that has closed had it.
                  control.hasKeyboard || window.firstResponder === window || window.firstResponder === responder else { return giveUp() }
            stop()
            if !control.hasKeyboard { window.makeFirstResponder(control) }
        }
    }

    /// The control does not have to get the focus any more.
    func giveUp() {
        guard let takeBack else { return }
        let hasKeyboard = anchor?.window.flatMap(control(in:))?.hasKeyboard == true
        stop()
        if !hasKeyboard { takeBack() }
    }

    private func stop() {
        wait?.cancel()
        monitor.map(NSEvent.removeMonitor)
        (wait, monitor, takeBack) = (nil, nil, nil)
    }

    isolated deinit { stop() }

    /// The control that stands where the anchor is.
    private func control(in window: NSWindow) -> NSView? {
        guard let anchor, anchor.window === window else { return nil }
        let place = anchor.convert(anchor.bounds, to: nil)
        return sequence(first: anchor, next: \.superview).dropFirst().lazy.compactMap { $0.textControl(at: place) }.first
    }
}

/// Goes behind a text control, for ``FocusByAppKit``.
struct FocusAnchor: NSViewRepresentable {
    let focus: FocusByAppKit

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) { focus.anchor = view }
}

private extension NSView {
    /// Whether the user types into this control now. A field does that with an editor of its window.
    var hasKeyboard: Bool {
        guard let responder = window?.firstResponder else { return false }
        return responder === self || (responder as? NSTextView)?.delegate === self
    }

    /// The first control in this view that takes text and is seen at `place` in the window.
    func textControl(at place: NSRect) -> NSView? {
        let takesText = (self as? NSTextField)?.isEditable == true || (self as? NSTextView).map { $0.isEditable && !$0.isFieldEditor } == true
        if takesText, convert(visibleRect, to: nil).intersects(place) { return self }
        return subviews.lazy.compactMap { $0.textControl(at: place) }.first
    }
}
#endif
