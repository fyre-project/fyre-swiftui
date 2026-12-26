import FyreBridge
import SwiftUI

extension EnvironmentValues {
    /// Whether buttons, links and most other controls can have the focus. On an Apple TV and a watch they always can, and on a Mac only while
    /// "Keyboard navigation" is on in the settings. ``PageKeyboard`` finds that out. On an iPhone and an iPad, SwiftUI never gives it to a
    /// button or a link, also not with "Full Keyboard Access".
    #if os(tvOS) || os(watchOS)
    @Entry var fyreButtonsTakeFocus = true
    #else
    @Entry var fyreButtonsTakeFocus = false
    #endif
}

/// Gives a control or a link the focus when the page wants it to, or takes it away, and tells the page where the user moves it
/// (client-spec 10.4). A text field does that itself, see ``FyrePageFocus``.
struct FyreControlFocus: ViewModifier {
    /// The elements of SwiftUI that can have the focus only then. A text field, a date picker or a list always can.
    private static let buttons: Set = [
        "Button", "ColorPicker", "EditButton", "HelpLink", "Link", "Menu", "NavigationLink", "PasteButton", "PhotosPicker", "Picker",
        "RenameButton", "SettingsLink", "ShareLink", "SignInWithAppleButton", "Slider", "Stepper", "Toggle",
    ]

    /// Whether an element needs this. A long page has thousands of buttons and links, and opens faster if they only have this while they
    /// can have the focus.
    static func isNeeded(for node: FyreNode, in registry: FyreElementRegistry, buttonsTakeFocus: Bool) -> Bool {
        (buttonsTakeFocus || !buttons.contains(node.tagName)) && registry.isControlOrLink(node) && !node.isTextField
    }

    /// Whether the client gives the element the focus when the page wants it to. A disabled one cannot have it.
    static func canHaveFocus(_ node: FyreNode, in registry: FyreElementRegistry) -> Bool {
        registry.isControlOrLink(node) && !node.choosesWithFocus && !node.isDisabled
    }

    /// What can happen. A page can have many links, and one listener for all of it costs the least.
    private struct News: Equatable {
        let request: FyreNodeStore.FocusRequest?
        let wrongValue: ObjectIdentifier?
        /// The element of this view, while it has the focus. The next page can take over the view.
        let focusedNodeID: FyreNodeID?
        let isFrozen: Bool
    }

    private let node: FyreNode
    private let session: FyreTabSession?
    private let wrongValue: FyreWrongValue?
    private let request: FyreNodeStore.FocusRequest?
    private let isFrozen: Bool

    @FocusState private var isFocused: Bool

    /// Reads the element here, for ``NodeContent``. If `body` did, SwiftUI would follow the element once more.
    init(node: FyreNode, session: FyreTabSession?, isFrozen: Bool) {
        self.node = node
        self.session = session
        self.isFrozen = isFrozen
        wrongValue = node.wrongValue
        request = isFrozen ? nil : node.focusRequest
    }

    func body(content: Content) -> some View {
        let news = News(
            request: request, wrongValue: wrongValue.map(ObjectIdentifier.init),
            focusedNodeID: isFocused ? node.id : nil, isFrozen: isFrozen
        )
        content.focused($isFocused).onEveryChange(of: news, initial: true) { old, new in
            let isNewView = old == new
            if isNewView {
                followInNewView()
            } else if new.request != old.request {
                follow()
            }
            if isNewView || new.wrongValue != old.wrongValue { focusWrongValue() }
            if new.focusedNodeID != old.focusedNodeID || new.isFrozen != old.isFrozen {
                focusMoved(from: old.focusedNodeID, to: new.focusedNodeID)
            }
        }
    }

    // MARK: - What the Page Wants

    private func followInNewView() {
        guard request != nil else { return }
        #if os(macOS)
        // A list may still be building the row.
        Task { follow() }
        #else
        follow()
        #endif
    }

    /// Does what the page wants, unless the user has moved the focus since.
    private func follow() {
        guard let request, session?.store.focusRequest == request else { return }
        if request.nodeID == node.id {
            takeFocus()
        } else if isFocused {
            KeyboardFocus.move($isFocused, to: false, in: session)
        }
    }

    /// The engine has found the value of the control wrong.
    private func focusWrongValue() {
        guard !node.choosesWithFocus, wrongValue?.takeFocus() == true else { return }
        // Not right away: a list of a Mac may still be building the row.
        Task { takeFocus() }
    }

    private func takeFocus() {
        guard !node.choosesWithFocus, !node.isDisabled else { return }
        KeyboardFocus.move($isFocused, to: true, in: session)
    }

    // MARK: - What the User Does

    private func focusMoved(from lastNodeID: FyreNodeID?, to nodeID: FyreNodeID?) {
        // The system also gives the focus to a button on an offline screen, which has no page.
        guard let session, !session.isLifecycleScreen else { return }
        nodeID.map(session.store.focusArrived)
        if node.isList {
            lastNodeID.map { _ = session.store.focusedLists.remove($0) }
            nodeID.map { _ = session.store.focusedLists.insert($0) }
        }
        if let lastNodeID, let nodeID, lastNodeID != nodeID {
            // Another element has taken over the view, mostly on the next page. Nobody has moved the focus there.
            if session.pendingFocusNodeID != nodeID { session.store.firstFocusNodeID = nodeID }
            return
        }
        guard !isFrozen else { return }
        guard let nodeID else {
            if let lastNodeID { session.loseFocus(lastNodeID) { isFocused } }
            return
        }
        if node.isList {
            // Something in it can have the focus, too, and tells the page in the same moment.
            Task { if isFocused, !session.hasFocus(in: node) { session.setFocus(nodeID) } }
        } else if session.pendingFocusNodeID != nodeID {
            session.setFocus(nodeID)
        }
    }
}
