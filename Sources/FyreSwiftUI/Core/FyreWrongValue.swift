import FyreBridge
import Observation
import SwiftUI

/// What the engine has found wrong with a control of a form, while the client shows it (client-spec 4.5).
@MainActor
@Observable
final class FyreWrongValue {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    let message: String
    /// Where the message is, while it is on the screen. On a Mac, in the window of its popover.
    var messageFrame: CGRect?
    /// Until the view of the control has taken the focus.
    @ObservationIgnored private var wantsFocus = true
    #if os(iOS) || os(visionOS)
    /// Where the control is.
    var frame: CGRect?
    /// The page, or what a style has opened, that the control is in. It shows the message.
    var layer: UUID?
    #endif

    init(message: String) {
        self.message = message
    }

    /// Whether the view of the control has to take the focus. Only the first one that asks does.
    func takeFocus() -> Bool {
        defer { wantsFocus = false }
        return wantsFocus
    }
}

/// Shows the message at the first wrong control that the user can see, and takes it away again.
@MainActor
@Observable
final class FyreWrongValues {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    /// The alert of an Apple TV or an Apple Watch. The engine does not know it.
    static let dialogID = UInt64.max - 1

    /// The control with the message.
    private(set) var control: FyreNode?

    @ObservationIgnored private unowned let session: FyreTabSession
    @ObservationIgnored private var search: Task<Void, Never>?

    init(session: FyreTabSession) {
        self.session = session
    }

    /// Whether an Apple TV or an Apple Watch shows the alert now.
    var isInAlert: Bool { session.activeDialog?.id == Self.dialogID }

    /// The engine has found these controls, in page order. None means that the message goes.
    func show(_ controls: [FyreInvalidControls.Control]) {
        end()
        guard !controls.isEmpty else { return }
        // The search waits, and the tab can close in the meantime. So the task keeps it.
        search = Task { [session] in
            await showFirst(of: controls)
            withExtendedLifetime(session) {}
        }
    }

    /// The user has changed a value, chosen files, or closed the message.
    func end() {
        search?.cancel()
        search = nil
        guard let control else { return }
        self.control = nil
        control.wrongValue = nil
        #if os(tvOS) || os(watchOS)
        session.receiveCancellation(of: FyreCancelledRequest(tabID: session.id, kind: .dialog, id: Self.dialogID))
        #endif
    }

    /// The user has pressed something else.
    func userPressed(_ nodeID: FyreNodeID) {
        // The control can be the button that chooses a file.
        if nodeID != control?.id { end() }
    }

    /// The focus has moved. While the client still looks for a control, a script of the page can move it, too.
    func focusMoved(from previous: FyreNodeID?, to nodeID: FyreNodeID?) {
        // The alert takes the focus itself.
        #if !os(tvOS) && !os(watchOS)
        guard let control else { return }
        if previous == control.id || nodeID != nil && nodeID != control.id { end() }
        #endif
    }

    /// The page has changed.
    func pageChanged() {
        if let control, session.store.node(for: control.id) !== control { end() }
    }

    private func showFirst(of controls: [FyreInvalidControls.Control]) async {
        // The page may just have opened what a control is in.
        await session.measure()
        var shown: FyreNode?
        for wrong in controls {
            guard !Task.isCancelled else { return }
            guard let node = session.store.node(for: wrong.nodeID) else { continue }
            if !isInReach(node) {
                report(node, wrong.message)
            } else if shown != nil {
                // Nothing scrolls any more. What is only scrolled away, or in a row that a list has not built, can be seen.
                if !node.isOnScreen, node.outermostScrollContainer?.isOnScreen != true { report(node, wrong.message) }
            } else if await bringOnScreen(node) {
                guard !Task.isCancelled else { return }
                shown = node
                await present(node, wrong.message)
            } else if !Task.isCancelled {
                report(node, wrong.message)
            }
        }
        #if os(iOS)
        if let shown { await scrollAboveKeyboard(shown) }
        #endif
    }

    /// Whether the user could see the control, if it were not scrolled away.
    private func isInReach(_ node: FyreNode) -> Bool {
        guard !node.isInHiddenElement else { return false }
        let contents = session.contentsOfStyles.allObjects
        // A sheet or a cover hides all that it does not contain.
        if contents.contains(where: { $0.isSheet && $0.isOpen && !$0.contains(node) }) { return false }
        var child = node
        while let parent = child.parent {
            if parent.isClosed(around: child) || contents.contains(where: { $0.shows(child) && !$0.isOpen }) { return false }
            child = parent
        }
        return true
    }

    /// Scrolls to the control, and builds its row in a long list. Returns whether it is on the screen then.
    private func bringOnScreen(_ node: FyreNode) async -> Bool {
        if node.outermostScrollContainer != nil { session.scrollIntoView(nodeID: node.id, anchor: .nearest) }
        // A sheet may still be opening, and a list needs a moment to scroll and to build a row.
        for _ in 0..<20 where !Task.isCancelled {
            await session.sleep(.milliseconds(50))
            await session.measure()
            if node.isOnScreen { break }
        }
        return node.isOnScreen
    }

    private func present(_ node: FyreNode, _ message: String) async {
        // The view gets what a screen reader needs for this. SwiftUI builds it anew then, so that comes first.
        node.hasBeenDescribed = true
        node.hasHadFocus = true
        await session.sleep(.milliseconds(50))
        guard !Task.isCancelled else { return }
        node.wrongValue = FyreWrongValue(message: message)
        control = node
        #if os(iOS) || os(visionOS)
        // The keyboard of a field that the user leaves goes, also if this control cannot have the focus.
        if !node.isTextField { session.window?.endEditing(true) }
        #elseif os(tvOS) || os(watchOS)
        if !node.choosesWithFocus { await giveFocus(to: node, message) }
        guard !Task.isCancelled else { return }
        session.receiveDialog(FyreDialogRequest(id: Self.dialogID, tabID: session.id, kind: .alert(message: message)))
        #endif
    }

    #if os(tvOS) || os(watchOS)
    /// Waits until the control has the focus, before the alert takes it for a while.
    ///
    /// An Apple TV moves the focus a moment after the view asks for it, and only to what is on the screen by then. On a
    /// watch it comes at once or not at all, as with a text field, which takes none from `@FocusState`.
    private func giveFocus(to node: FyreNode, _ message: String) async {
        #if os(watchOS)
        await session.sleep(.milliseconds(100))
        #else
        session.tellFirstFocus(at: node.id)
        for step in 1..<20 where !Task.isCancelled && session.pendingFocusNodeID != node.id {
            await session.sleep(.milliseconds(50))
            guard !Task.isCancelled, step.isMultiple(of: 5), session.pendingFocusNodeID != node.id else { continue }
            // A new one, so that the view asks for the focus once more.
            node.wrongValue = FyreWrongValue(message: message)
        }
        #endif
    }
    #endif

    #if os(iOS)
    /// The keyboard of a field covers a part of the page, and not every list scrolls to the field then.
    private func scrollAboveKeyboard(_ node: FyreNode) async {
        guard node.isTextField, let container = node.outermostScrollContainer else { return }
        for _ in 0..<20 where !Task.isCancelled {
            await session.sleep(.milliseconds(50))
            await session.measure()
            guard let frame = node.lastReportedFrame, let area = container.lastReportedFrame else { return }
            if frame.y + frame.height > area.y + area.height + 1 {
                session.scrollIntoView(nodeID: node.id, anchor: .nearest)
                return
            }
        }
    }
    #endif

    private func report(_ node: FyreNode, _ message: String) {
        FyreDiagnostics.emit(
            code: .form001,
            message: "Cannot show what is wrong with the control '\(node.attributes["name"] ?? "")': \(message)",
            hint: "Open what the control is in before the form is sent, or handle its `invalid` event.",
            node: node,
            session: session
        )
    }
}

extension FyreNode {
    /// Whether the element is a field that the user types in.
    var isTextField: Bool { ["TextField", "SecureField", "TextEditor"].contains(tagName) }

    /// Whether a view of the element is on the screen.
    var isOnScreen: Bool { renderStates.contains(where: \.isShown) }

    /// Whether the focus alone chooses a value here, so that only the user may move it. On an Apple TV, a picker without a style has
    /// segments, and the first one is chosen as soon as they have the focus. The client cannot be sure of the style.
    var choosesWithFocus: Bool {
        #if os(tvOS)
        tagName == "Picker"
        #else
        false
        #endif
    }

    /// Whether the element is a group or a section that does not show `child`.
    fileprivate func isClosed(around child: FyreNode) -> Bool {
        switch tagName {
        case "DisclosureGroup":
            child.templateName != "label" && controlState != .checked(true)
        case "Section":
            child.templateName != "header" && attributes["isExpanded"] != nil && controlState == .checked(false)
        default:
            false
        }
    }
}
