//
//  List.swift
//  FyreSwiftUI
//

import Foundation
import FyreBridge
import SwiftUI

/// Presents rows of elements. The user can select one or several of them if the page says so.
struct List: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreNearestStack) private var nearestStack
    @Environment(\.fyreIsInStackOrColumn) private var isInStackOrColumn

    @State private var latchedMultiSelect: Bool
    /// The link that the user has chosen last. As in SwiftUI on a Mac, its row stays selected until the user comes back.
    ///
    /// It also stays if the click is over and no page has come. The selection says what the user has chosen, and not that something loads. Many
    /// routers stop the click, load the page themselves, and open it long after that.
    @State private var choice: Choice?

    /// It knows by itself when the user has come back. If the list took the selection away afterwards, the links of the new page would be there
    /// already, and SwiftUI on macOS 26 crashes when it asks the old one (#427).
    @MainActor
    private final class Choice {
        private let link: FyreLinkInList
        /// Which entry of the history was open when the user has chosen the link.
        let entryIndex: Int
        private var lastIndex: Int
        private var isOver = false

        init(_ link: FyreLinkInList, at entryIndex: Int) { (self.link, self.entryIndex, lastIndex) = (link, entryIndex, entryIndex) }

        /// The link whose row is selected while this entry is open.
        func link(at index: Int) -> FyreLinkInList? {
            if index < lastIndex, index <= entryIndex { isOver = true }
            lastIndex = index
            return isOver ? nil : link
        }
    }

    init(node: FyreNode) {
        self.node = node
        self._latchedMultiSelect = State(initialValue: Self.initialMultiSelectLatch(for: node))
    }

    private var activeSession: FyreTabSession? { session ?? fyreContext.session }

    private var usesSelection: Bool { Self.usesSelection(node) }

    private var allowsMultipleSelection: Bool {
        Self.resolvedAllowsMultipleSelection(for: node, latchedMultiSelect: latchedMultiSelect)
    }

    private var singleSelection: Binding<String?> {
        Binding(get: { node.selectedValues.first }, set: { select($0.map { [$0] } ?? []) })
    }

    private var multiSelection: Binding<Set<String>> {
        Binding(get: { Set(node.selectedValues) }, set: { select(node.inOrder($0)) })
    }

    private func select(_ values: [String]) {
        let added = followsLinks ? Set(values).subtracting(node.selectedValues) : []
        FyreControlHelpers.select(
            values, in: node, session: session, fyreContext: fyreContext, isFrozenSnapshot: isFrozenSnapshot
        )
        if added.count == 1 { follow(added.first.flatMap(node.row)?.linkInRow) }
    }

    /// Whether the user also follows a link by selecting its row, for example with the arrow keys. SwiftUI does that on a Mac.
    private var followsLinks: Bool {
        #if os(macOS)
        isInStackOrColumn
        #else
        false
        #endif
    }

    private var linkSelection: Binding<FyreLinkInList?> {
        Binding(get: { chosenLink }, set: { link in
            let last = choice
            choice = link.map { Choice($0, at: entryIndex) }
            guard let activeSession, let link = link.flatMap(node.link) else { return }
            follow(link)
            // After a click on a link to another website, the user is still where they were.
            if activeSession.hasJustActivated, !activeSession.opensPage(link) { Task { choice = last } }
        })
    }

    private var chosenLink: FyreLinkInList? { choice?.link(at: entryIndex) }

    private var entryIndex: Int { activeSession?.navigation.currentEntryIndex ?? 0 }

    private func follow(_ link: FyreNode?) {
        // Nobody wants to go to another website with the arrow keys. That needs a click.
        guard let link, activeSession?.opensPage(link) != false else { return }
        link.followLink(in: session, stack: nearestStack, fyreContext: fyreContext, isFrozenSnapshot: isFrozenSnapshot)
    }

    var body: some View {
        SwiftUI.Group {
            if usesSelection {
                if allowsMultipleSelection {
                    #if !os(watchOS)
                    multiSelectList
                    #else
                    singleSelectList
                    #endif
                } else {
                    singleSelectList
                }
            } else if followsLinks {
                SwiftUI.List(selection: linkSelection) { rows }
            } else {
                SwiftUI.List { rows }
            }
        }
        .environment(\.fyreSelectedRows, usesSelection ? .values(node.selectedValues) : .link(chosenLink))
        .scrollContainer(for: node)
        .onEveryChange(of: node.id) { _, _ in
            latchedMultiSelect = Self.initialMultiSelectLatch(for: node)
        }
        // While another page covers it, a list can miss that the user has come back.
        .onEveryChange(of: choice == nil ? 0 : entryIndex) { last, index in
            if let choice, index < last, index <= choice.entryIndex { self.choice = nil }
        }
        .onEveryChange(of: node.selectedValues.count > 1) { _, isSeveral in
            if isSeveral { latchedMultiSelect = true }
        }
    }

    #if !os(watchOS)
    @ViewBuilder
    private var multiSelectList: some View {
        SwiftUI.List(selection: multiSelection) {
            selectableListRows
        }
    }
    #endif

    @ViewBuilder
    private var singleSelectList: some View {
        SwiftUI.List(selection: singleSelection) {
            selectableListRows
        }
    }

    private var rows: some View {
        FyreRows(parent: node, container: FyreRowContainer(isList: true, followsLinks: followsLinks))
    }

    private var selectableListRows: some View {
        FyreRows(parent: node, container: FyreRowContainer(isList: true, isSelectable: true))
    }

    // MARK: - Whether the user can select rows, also for `<Table>`

    /// Whether the user can select rows. Every list has a state, so the page has to say it with an attribute.
    @MainActor
    static func usesSelection(_ node: FyreNode) -> Bool {
        node.attributes["selection"] != nil
            || node.attributes["selectionMode"] != nil
            || node.explicitBool(for: "allowsMultipleSelection") == true
            || node.presenceBool(for: "multiple")
    }

    /// Whether the page selects rows with a list, such as `["a", "b"]`. The user can then select several, too.
    @MainActor
    private static func hasSelectionList(_ node: FyreNode) -> Bool {
        guard let text = node.attributes["selection"], text.first(where: { !$0.isWhitespace }) == "[" else { return false }
        return (try? JSONDecoder().decode([String].self, from: Data(text.utf8))) != nil
    }

    @MainActor
    static func explicitMultipleSelectionPreference(for node: FyreNode) -> Bool? {
        if let rawMode = node.attributeValue(for: "selectionMode") {
            switch FyreContainerParsing.normalizeToken(rawMode) {
            case "multiple":
                return true
            case "single":
                return false
            default:
                break
            }
        }
        return node.explicitBool(for: "allowsMultipleSelection")
            ?? (node.attributeValue(for: "multiple") == nil ? nil : node.presenceBool(for: "multiple"))
    }

    @MainActor
    static func initialMultiSelectLatch(for node: FyreNode) -> Bool {
        if let explicit = explicitMultipleSelectionPreference(for: node) {
            return explicit
        }
        return hasSelectionList(node) || node.selectedValues.count > 1
    }

    @MainActor
    static func resolvedAllowsMultipleSelection(for node: FyreNode, latchedMultiSelect: Bool) -> Bool {
        if let explicit = explicitMultipleSelectionPreference(for: node) {
            return explicit
        }
        return hasSelectionList(node) || latchedMultiSelect
    }
}

extension FyreNode {
    /// What a `<List>` or a `<Table>` gets as its value when the user selects this row: its `tag`, or else its `id`. A row
    /// without both cannot be selected, because the page would have no name for it.
    var rowValue: String? {
        attributeValue(for: "tag") ?? explicitID.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The first link in this row, without those in a menu, in something else that opens, or in a row of its own.
    var linkInRow: FyreNode? {
        firstElement(where: { $0.tagName == "NavigationLink" }, in: { node in
            ["Menu", "DisclosureGroup"].contains(node.tagName) ? [] : node.shownChildren.filter { $0.templateName == nil }
        })
    }

    fileprivate func link(_ link: FyreLinkInList) -> FyreNode? {
        firstElement { $0.tagName == "NavigationLink" && FyreLinkInList($0) == link }
    }

    /// The row of this list with this value.
    fileprivate func row(with value: String) -> FyreNode? {
        firstElement { $0 !== self && $0.rowValue == value }
    }

    private func firstElement(where isRight: (FyreNode) -> Bool, in children: (FyreNode) -> [FyreNode] = \.children) -> FyreNode? {
        var stack = [self]
        while let next = stack.popLast() {
            if isRight(next) { return next }
            stack += children(next).reversed()
        }
        return nil
    }

    /// The values of the selected rows.
    var selectedValues: [String] {
        if case .selection(let values) = controlState { values } else { [] }
    }

    /// Brings the values of selected rows into the order of the rows. What the Swift code of an element names comes last.
    func inOrder(_ values: Set<String>) -> [String] {
        var rest = values
        var inOrder: [String] = []
        var stack = [self]
        while !rest.isEmpty, let next = stack.popLast() {
            if next !== self, let value = next.rowValue, rest.remove(value) != nil { inOrder.append(value) }
            stack += next.children.reversed()
        }
        return inOrder + rest.sorted()
    }
}

extension FyreControlHelpers {
    /// Sends which rows of a `<List>` or a `<Table>` are selected, if they are others than before.
    @MainActor
    static func select(
        _ values: [String],
        in node: FyreNode,
        session: FyreTabSession?,
        fyreContext: FyreRenderContext,
        isFrozenSnapshot: Bool
    ) {
        // A page can name the rows in any order.
        guard !node.isDisabled, Set(values) != Set(node.selectedValues) else { return }
        editControl(
            node,
            state: .selection(values: values),
            session: session,
            fyreContext: fyreContext,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }
}
