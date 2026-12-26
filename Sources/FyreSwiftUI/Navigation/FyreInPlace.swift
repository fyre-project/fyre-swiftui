import SwiftUI
import FyreBridge

/// What the last page was like right before the engine has sent the next one.
struct FyreLastPage {
    /// The scroll view that is the page itself for the user.
    let mainScrollView: FyreNode?
    /// The field with the keyboard.
    let field: FyreNode?
    let isInSearchField: Bool

    var isTyping: Bool { field != nil || isInSearchField }
}

/// The next page comes in place of the last one, without a transition (client-spec 9.1). What is on both of them stays on the
/// screen. Only views stay, and never what the user has done with them.
extension FyreTabSession {
    func notePage() -> FyreLastPage {
        let page = page(for: navigation.topEntry)
        // Of those on the screen that are in no other, the largest one. A column with a list of what to choose from is no page.
        let scrollViews = page.root?.outermostScrollContainers.filter { $0.isOnScreen && !$0.isInEarlierColumn } ?? []
        func area(of node: FyreNode) -> Double {
            geometry.scrollPosition(for: node.id).map { $0.viewportWidth * $0.viewportHeight } ?? 0
        }
        #if os(tvOS) || os(watchOS)
        let isInSearchField = false
        #else
        let isInSearchField = KeyboardFocus.isInSearchField(of: self)
        #endif
        return FyreLastPage(
            mainScrollView: scrollViews.max { area(of: $0) < area(of: $1) },
            field: pendingFocusNodeID.flatMap(store.node(for:)).flatMap { $0.isTextField ? $0 : nil },
            isInSearchField: isInSearchField
        )
    }

    /// Lets the page of the engine take over the views of the one before. Returns the main scroll view if it still has its view.
    func takeViewsInPlace(from previous: FyreNode, last: FyreLastPage?) -> FyreNode? {
        guard let root = store.root else { return nil }
        // Whoever is typing in it goes on where the field is.
        let isTypingInMain = last?.field.map { field in
            field.ancestors.contains { $0 === last?.mainScrollView } && root.element(at: field)?.staysInPlace(of: field) == true
        } == true
        var main: FyreNode?
        root.takeViews(from: previous) { stack in
            guard let inner = navigation.innerStack(stack.viewID), !inner.path.isEmpty else { return stack }
            // Behind another page, nobody sees what this one has in the stack.
            return inner.path.last?.entryKey == navigation.activeCommittedEntryKey ? stack : nil
        } keeping: { node, previous in
            guard node.staysInPlace(of: previous) else { return .nothing }
            // Nobody knows where a scroll view was that has not been on the screen.
            guard previous === last?.mainScrollView || last == nil && node.isScrollContainer else { return .all }
            // It begins at its start, unless the user goes on in it.
            guard isTypingInMain || last != nil && node.hasSameContent(as: previous) else { return .style }
            main = node
            return .all
        }
        return main
    }
}

extension FyreNode {
    /// What the user presses or opens here must not act on the next page. So these get new views.
    private static let controls: Set<String> = [
        "Button", "EditButton", "RenameButton", "PasteButton", "SignInWithAppleButton", "Link", "NavigationLink", "ShareLink", "TextFieldLink",
        "Menu", "Picker", "DatePicker", "MultiDatePicker", "ColorPicker", "PhotosPicker", "Slider", "Stepper", "Toggle",
    ]

    /// Whether the view of `previous`, an element of the last page, stays for this one at the same place of the next page.
    func staysInPlace(of previous: FyreNode) -> Bool {
        if isTextField { return tagName != "SecureField" && attributes["name"] == previous.attributes["name"] }
        #if !os(tvOS)
        // On an Apple TV, one of them has the focus, and it stays where it is.
        if Self.controls.contains(tagName) { return false }
        #endif
        // One inside of another one begins at its start.
        if isScrollContainer { return previous.outermostScrollContainer == nil }
        // A row with an open swipe action, or with an open menu, is only the same one if it shows the same.
        if ["swipeActions", "contextMenu"].contains(where: previous.usesModifier) { return hasSameContent(as: previous) }
        return true
    }

    /// Whether both show the same: the same elements with the same attributes and texts.
    func hasSameContent(as other: FyreNode) -> Bool {
        var stack = [(self, other)]
        while let (node, other) = stack.popLast() {
            guard node.kind == other.kind, node.tagName == other.tagName, node.textValue == other.textValue,
                  node.attributes == other.attributes, node.controlState == other.controlState,
                  node.rawChildren.count == other.rawChildren.count else { return false }
            stack += zip(node.rawChildren, other.rawChildren)
        }
        return true
    }

    private func usesModifier(_ name: String) -> Bool {
        resolvedStyleStatements?.contains { $0.contains(name) } ?? style?.contains(name) ?? false
    }

    /// The element of this page at the place where `element` is on another one.
    func element(at element: FyreNode) -> FyreNode? {
        var match: FyreNode? = self
        for (parent, child) in zip(element.ancestors.reversed(), element.ancestors.reversed().dropFirst()) {
            match = match?.child(at: child, of: parent)
        }
        return match
    }

    private func child(at child: FyreNode, of parent: FyreNode) -> FyreNode? {
        let same = parent.rawChildren.filter { $0.isSameElement(as: child) }
        guard let position = same.firstIndex(where: { $0 === child }) else { return nil }
        return rawChildren.filter { $0.isSameElement(as: child) }.dropFirst(position).first
    }

    /// The `<NavigationSplitView>` in which a link here shows its page, as in SwiftUI, and the column for that. `nil` if there is no other
    /// column behind this one, or if the link is in a stack, which then pushes the page.
    var splitViewOfLink: (node: FyreNode, nextColumn: NavigationSplitViewColumn)? {
        let container = ancestors.first { ["NavigationStack", "NavigationSplitView"].contains($0.tagName) }
        guard isInEarlierColumn, let container, container.tagName == "NavigationSplitView" else { return nil }
        return (container, isInMiddleColumn || container.middleColumn.isEmpty ? .detail : .content)
    }

    /// Whether this element is in a column of a `<NavigationSplitView>` that has another one behind it.
    var isInEarlierColumn: Bool { isInSidebar || isInMiddleColumn }

    private var isInMiddleColumn: Bool {
        ancestors.contains { column in column.parent?.middleColumn.contains { $0 === column } == true }
    }

    /// What is in the second of the three columns of a `<NavigationSplitView>`.
    private var middleColumn: [FyreNode] {
        guard tagName == "NavigationSplitView" else { return [] }
        if ["sidebar", "content", "detail"].contains(where: { hasTemplate($0) }) { return children.filter { $0.templateName == "content" } }
        let columns = NavigationSplitView.positionalChildren(for: self)
        return columns.count >= 3 ? [columns[1]] : []
    }
}

extension FyreNavigationEvent {
    /// The same page, but in place.
    var inPlace: FyreNavigationEvent { with(kind, hint: nil) }

    /// The entry is there already, but opens as a new one.
    var asNewEntry: FyreNavigationEvent { with(.sameDocumentPush, hint: presentationHint) }

    private func with(_ kind: FyreNavigationKind, hint: FyrePresentationHint?) -> FyreNavigationEvent {
        FyreNavigationEvent(
            tabID: tabID, kind: kind, url: url, title: title, entryIndex: entryIndex, entryKey: entryKey, presentationHint: hint,
            isRestored: isRestored, sourceNodeID: sourceNodeID
        )
    }
}
