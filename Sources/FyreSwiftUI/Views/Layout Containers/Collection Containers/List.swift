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

    @State private var latchedMultiSelect: Bool

    init(node: FyreNode) {
        self.node = node
        self._latchedMultiSelect = State(initialValue: Self.initialMultiSelectLatch(for: node))
    }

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
        FyreControlHelpers.select(
            values, in: node, session: session, fyreContext: fyreContext, isFrozenSnapshot: isFrozenSnapshot
        )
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
            } else {
                SwiftUI.List {
                    FyreRows(parent: node, container: FyreRowContainer(isList: true))
                }
            }
        }
        .modifier(FyreScrollContainer(node: node))
        .onEveryChange(of: node.id) { _, _ in
            latchedMultiSelect = Self.initialMultiSelectLatch(for: node)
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

    /// The values of the selected rows.
    var selectedValues: [String] {
        if case .selection(let values) = controlState { values } else { [] }
    }

    /// Brings the values of selected rows into the order of the rows. What the Swift code of an element names comes last.
    fileprivate func inOrder(_ values: Set<String>) -> [String] {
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
