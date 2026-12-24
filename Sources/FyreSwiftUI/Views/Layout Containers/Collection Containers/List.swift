//
//  List.swift
//  FyreSwiftUI
//

import Foundation
import FyreBridge
import SwiftUI

/// Presents rows of elements, with optional single- or multi-selection synchronized via `FyreTabSession`.
struct List: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    @State private var localSingleSelection: String?
    @State private var localMultiSelection: Set<String>
    @State private var hasLocalOverride: Bool = false
    @State private var latchedMultiSelect: Bool

    init(node: FyreNode) {
        self.node = node
        let initialValues = Self.authoritativeValues(for: node, session: nil)
        self._localSingleSelection = State(initialValue: initialValues?.first)
        self._localMultiSelection = State(initialValue: Set(initialValues ?? []))
        self._latchedMultiSelect = State(initialValue: Self.initialMultiSelectLatch(for: node))
    }

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var usesSelection: Bool { Self.usesSelection(node) }

    private var allowsMultipleSelection: Bool {
        Self.resolvedAllowsMultipleSelection(for: node, latchedMultiSelect: latchedMultiSelect)
    }

    private var authoritativeValues: [String]? {
        Self.authoritativeValues(for: node, session: activeSession)
    }

    private var currentSingleSelection: String? {
        Self.resolveSingleSelection(
            authoritativeValues: authoritativeValues,
            localSelection: localSingleSelection,
            hasLocalOverride: hasLocalOverride,
            isAttached: activeSession != nil
        )
    }

    private var currentMultiSelection: Set<String> {
        Self.resolveMultiSelection(
            authoritativeValues: authoritativeValues,
            localSelection: localMultiSelection,
            hasLocalOverride: hasLocalOverride,
            isAttached: activeSession != nil
        )
    }

    private var singleSelectionBinding: Binding<String?> {
        Binding(
            get: { currentSingleSelection },
            set: { newValue in
                guard !node.isDisabled, !isFrozenSnapshot, !fyreContext.isFrozenSnapshot else { return }
                let current = currentSingleSelection
                guard newValue != current else { return }
                localSingleSelection = newValue
                if activeSession == nil {
                    hasLocalOverride = true
                }
                FyreControlHelpers.editControl(
                    node,
                    state: .selection(values: newValue.map { [$0] } ?? []),
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
        )
    }

    private var multiSelectionBinding: Binding<Set<String>> {
        Binding(
            get: { currentMultiSelection },
            set: { newValue in
                guard !node.isDisabled, !isFrozenSnapshot, !fyreContext.isFrozenSnapshot else { return }
                let current = currentMultiSelection
                guard newValue != current else { return }
                localMultiSelection = newValue
                if activeSession == nil {
                    hasLocalOverride = true
                }
                FyreControlHelpers.editControl(
                    node,
                    state: .selection(values: newValue.sorted()),
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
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
        .onChange(of: node.id) { _, _ in
            hasLocalOverride = false
            let values = Self.authoritativeValues(for: node, session: activeSession)
            localSingleSelection = values?.first
            localMultiSelection = Set(values ?? [])
            latchedMultiSelect = Self.initialMultiSelectLatch(for: node)
        }
        .onChange(of: authoritativeValues) { _, newValue in
            hasLocalOverride = false
            localSingleSelection = newValue?.first
            localMultiSelection = Set(newValue ?? [])
            if Self.explicitMultipleSelectionPreference(for: node) == nil,
               let newValue,
               newValue.count > 1,
               !latchedMultiSelect
            {
                latchedMultiSelect = true
            }
        }
    }

    #if !os(watchOS)
    @ViewBuilder
    private var multiSelectList: some View {
        SwiftUI.List(selection: multiSelectionBinding) {
            selectableListRows
        }
    }
    #endif

    @ViewBuilder
    private var singleSelectList: some View {
        SwiftUI.List(selection: singleSelectionBinding) {
            selectableListRows
        }
    }

    private var selectableListRows: some View {
        FyreRows(parent: node, container: FyreRowContainer(isList: true, isSelectable: true))
    }

    // MARK: - Selection & Tag Helpers (Shared with Table / Section / Group)

    /// Whether the user can select rows. Every list has a state, so the page has to say it with an attribute.
    @MainActor
    static func usesSelection(_ node: FyreNode) -> Bool {
        node.attributes["selection"] != nil
            || node.attributes["selectionMode"] != nil
            || node.explicitBool(for: "allowsMultipleSelection") == true
    }

    /// The rows that the page selects with a list, such as `["a", "b"]`. The user can then select several rows, too.
    @MainActor
    private static func selectionList(of node: FyreNode) -> String? {
        let list = node.attributeValue(for: "selection")?.trimmingCharacters(in: .whitespacesAndNewlines)
        return list?.hasPrefix("[") == true ? list : nil
    }

    @MainActor
    static func rowTag(for child: FyreNode) -> String {
        if let styleTag = child.explicitStyleStringTag(), !styleTag.isEmpty {
            return styleTag
        }
        if let tag = child.attributeValue(for: "tag"), !tag.isEmpty {
            return tag
        }
        if let value = child.attributeValue(for: "value"), !value.isEmpty {
            return value
        }
        if let id = child.explicitID, !id.isEmpty {
            return id
        }
        return String(child.viewID)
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
    }

    @MainActor
    static func initialMultiSelectLatch(for node: FyreNode) -> Bool {
        if let explicit = explicitMultipleSelectionPreference(for: node) {
            return explicit
        }
        if selectionList(of: node) != nil { return true }
        if case .selection(let values) = node.controlState, values.count > 1 {
            return true
        }
        return false
    }

    @MainActor
    static func resolvedAllowsMultipleSelection(for node: FyreNode, latchedMultiSelect: Bool) -> Bool {
        if let explicit = explicitMultipleSelectionPreference(for: node) {
            return explicit
        }
        return selectionList(of: node) != nil || latchedMultiSelect
    }

    @MainActor
    static func authoritativeValues(for node: FyreNode, session: FyreTabSession?) -> [String]? {
        guard case .selection(let values) = node.controlState else { return nil }
        // The engine does not know such a list yet (crane-mock#36). It takes it for one row, or splits it at the commas.
        let isList = values.first?.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[") == true
        guard isList, let list = selectionList(of: node) else { return values }
        return parseSelectionList(list, node: node, session: session)
    }

    static func resolveSingleSelection(
        authoritativeValues: [String]?,
        localSelection: String?,
        hasLocalOverride: Bool,
        isAttached: Bool
    ) -> String? {
        if !isAttached, hasLocalOverride {
            return localSelection
        }
        if let authoritativeValues {
            return authoritativeValues.first
        }
        return localSelection
    }

    static func resolveMultiSelection(
        authoritativeValues: [String]?,
        localSelection: Set<String>,
        hasLocalOverride: Bool,
        isAttached: Bool
    ) -> Set<String> {
        if !isAttached, hasLocalOverride {
            return localSelection
        }
        if let authoritativeValues {
            return Set(authoritativeValues)
        }
        return localSelection
    }

    /// Reads a list such as `["a", "b"]`.
    @MainActor
    static func parseSelectionList(_ list: String, node: FyreNode, session: FyreTabSession?) -> [String] {
        if let values = try? JSONSerialization.jsonObject(with: Data(list.utf8)) as? [String] { return values }
        FyreDiagnostics.emit(
            code: .attr001,
            message: "Ignored malformed JSON array selection=\"\(list)\" (expected a JSON array of strings).",
            hint: "Provide valid JSON such as selection='[\"row1\", \"row2\"]' or a single row identifier.",
            node: node,
            session: session,
            dedupeKey: "selection-json:\(node.id):\(list)",
            deferSessionRecord: true
        )
        return []
    }
}
