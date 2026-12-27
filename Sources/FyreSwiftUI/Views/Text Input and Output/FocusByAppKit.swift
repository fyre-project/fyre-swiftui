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
    private var startWait: (() -> Void)?
    private var wait: Task<Void, Never>?
    private var monitor: Any?
    /// Hears when something gets the keyboard, or loses it.
    private var moves: NSKeyValueObservation?
    private var takeBack: (() -> Void)?
    /// What had the keyboard at the request. After a click, it can be what the user wants to have it.
    private weak var owner: NSResponder?

    /// The client has asked SwiftUI to give `node` the focus. If the control has had no keyboard a moment later, and nobody has moved the focus since,
    /// it gets it once. Otherwise `takeBack` tells SwiftUI that nobody wants that any more.
    ///
    /// Once the control has had the keyboard, this is over for good: whoever takes it away after that has the last word (#454).
    func expectFocus(on node: FyreNode, in session: FyreTabSession, takeBack: @escaping () -> Void) {
        stop()
        guard let request = session.store.focusRequest, request.nodeID == node.id else { return }
        // The page can still be on its way into the window.
        owner = (anchor?.window ?? session.window)?.keyboardOwner
        self.takeBack = takeBack
        // A key does not count: until the control has the keyboard, what somebody types goes nowhere and moves nothing.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            // It can move the focus right after this, and SwiftUI must not answer the old request then. If it moves nothing, the wait goes on.
            self?.takeRequestBack()
            self?.owner = nil
            return event
        }
        startWait = { [weak self, weak session, weak node] in
            self?.wait = Task {
                await session?.sleep(Self.patience)
                guard !Task.isCancelled, let self else { return }
                guard let session, let node, session.store.focusRequest == request, session.store.node(for: node.id) === node, !node.isDisabled,
                      let control = self.control, let window = control.window,
                      // Without a focus, the window itself is the first responder, for example when the page that has closed had it.
                      window.keyboardOwner === window || window.keyboardOwner === self.owner else { return self.giveUp() }
                self.stop()
                window.makeFirstResponder(control)
            }
        }
        if anchor?.window != nil { controlIsInWindow() }
    }

    /// The time only counts from here. On a slow Mac, a page can need longer than that until it is in the window.
    fileprivate func controlIsInWindow() {
        guard let startWait else { return }
        self.startWait = nil
        // SwiftUI can have been quicker than the client.
        if control?.hasKeyboard == true { return stop() }
        moves = anchor?.window?.observe(\.firstResponder) { [weak self] _, _ in
            MainActor.assumeIsolated {
                if self?.control?.hasKeyboard == true { self?.stop() }
            }
        }
        startWait()
    }

    /// The control does not have to get the focus any more.
    func giveUp() {
        takeRequestBack()
        stop()
    }

    private func takeRequestBack() {
        guard let takeBack, control?.hasKeyboard != true else { return }
        self.takeBack = nil
        takeBack()
    }

    private func stop() {
        wait?.cancel()
        monitor.map(NSEvent.removeMonitor)
        moves?.invalidate()
        (startWait, wait, monitor, moves, takeBack, owner) = (nil, nil, nil, nil, nil, nil)
    }

    isolated deinit { stop() }

    /// The control that stands where the anchor is.
    private var control: NSView? {
        guard let anchor, anchor.window != nil else { return nil }
        return sequence(first: anchor, next: \.superview).dropFirst().lazy.compactMap { $0.textControl(over: anchor) }.first
    }
}

/// Goes behind a text control, for ``FocusByAppKit``.
struct FocusAnchor: NSViewRepresentable {
    let focus: FocusByAppKit

    final class AnchorView: NSView {
        weak var focus: FocusByAppKit?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { focus?.controlIsInWindow() }
        }
    }

    func makeNSView(context: Context) -> AnchorView { AnchorView() }

    func updateNSView(_ view: AnchorView, context: Context) {
        view.focus = focus
        focus.anchor = view
    }
}

private extension NSWindow {
    /// What has the keyboard. All fields of a window share one editor, so that says nothing by itself.
    var keyboardOwner: NSResponder? {
        guard let editor = firstResponder as? NSTextView, editor.isFieldEditor, let field = editor.delegate as? NSResponder else { return firstResponder }
        return field
    }
}

private extension NSView {
    /// Whether the user types into this control now.
    var hasKeyboard: Bool { window?.keyboardOwner === self }

    /// The first control in this view that takes text and stands where `anchor` is, also if both are scrolled out of sight. In another scroll view,
    /// one can be at the same place without anyone seeing it there.
    func textControl(over anchor: NSView) -> NSView? {
        if let area = textArea, area.enclosingScrollView === anchor.enclosingScrollView {
            let middle = anchor.convert(NSPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
            if area.convert(area.bounds, to: nil).contains(middle) { return self }
        }
        return subviews.lazy.compactMap { $0.textControl(over: anchor) }.first
    }

    /// What a control that takes text covers. An editor scrolls its text in a view of its own.
    private var textArea: NSView? {
        if let field = self as? NSTextField { return field.isEditable ? field : nil }
        guard let editor = self as? NSTextView, editor.isEditable, !editor.isFieldEditor else { return nil }
        return editor.enclosingScrollView ?? editor
    }
}
#endif
