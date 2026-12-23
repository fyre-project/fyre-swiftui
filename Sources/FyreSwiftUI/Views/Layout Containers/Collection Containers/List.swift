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

    private var usesSelection: Bool {
        if case .selection = node.controlState {
            return true
        }
        return node.attributes["selection"] != nil
            || node.attributes["selectionMode"] != nil
            || node.boolAttribute("allowsMultipleSelection")
    }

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
        return String(child.id)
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
        if let rawAllow = node.attributeValue(for: "allowsMultipleSelection")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        {
            return rawAllow != "false"
        }
        return nil
    }

    @MainActor
    static func initialMultiSelectLatch(for node: FyreNode) -> Bool {
        if let explicit = explicitMultipleSelectionPreference(for: node) {
            return explicit
        }
        if let raw = node.attributeValue(for: "selection")?.trimmingCharacters(in: .whitespacesAndNewlines),
           raw.hasPrefix("[")
        {
            return true
        }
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
        if let raw = node.attributeValue(for: "selection")?.trimmingCharacters(in: .whitespacesAndNewlines),
           raw.hasPrefix("[")
        {
            return true
        }
        return latchedMultiSelect
    }

    @MainActor
    static func authoritativeValues(for node: FyreNode, session: FyreTabSession?) -> [String]? {
        if case .selection(let values) = node.controlState {
            return values
        }
        guard let raw = node.attributeValue(for: "selection") else {
            return nil
        }
        return parseSelectionValues(raw, node: node, session: session)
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

    @MainActor
    static func parseSelectionValues(
        _ raw: String,
        node: FyreNode? = nil,
        session: FyreTabSession? = nil
    ) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return []
        }
        if trimmed.hasPrefix("[") {
            if let data = trimmed.data(using: .utf8),
               let array = try? JSONSerialization.jsonObject(with: data) as? [String]
            {
                return array
            }
            FyreDiagnostics.emit(
                severity: .warning,
                category: .attribute,
                code: "FYRE-ATTR-001",
                message: "Ignored malformed JSON array selection=\"\(trimmed)\" (expected a JSON array of strings).",
                hint: "Provide valid JSON such as selection='[\"row1\", \"row2\"]' or a single row identifier.",
                node: node,
                session: session,
                dedupeKey: "selection-json:\(node?.id ?? 0):\(trimmed)",
                deferSessionRecord: true
            )
            return []
        }
        return [trimmed]
    }
}
