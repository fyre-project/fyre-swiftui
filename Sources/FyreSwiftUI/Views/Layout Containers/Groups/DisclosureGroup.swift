//
//  DisclosureGroup.swift
//  FyreSwiftUI
//

import FyreBridge
import SwiftUI

#if !os(tvOS) && !os(watchOS)

/// An expandable section of content whose `isExpanded` state syncs via `FyreTabSession`.
struct DisclosureGroup: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreRowContainer) private var rowContainer
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    @State private var localExpanded: Bool
    @State private var hasLocalOverride: Bool = false

    init(node: FyreNode) {
        self.node = node
        let initial = Self.authoritativeExpanded(for: node) ?? false
        self._localExpanded = State(initialValue: initial)
    }

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var authoritativeExpanded: Bool? {
        Self.authoritativeExpanded(for: node)
    }

    private var currentExpanded: Bool {
        if activeSession == nil, hasLocalOverride {
            return localExpanded
        }
        return authoritativeExpanded ?? localExpanded
    }

    private var isExpandedBinding: Binding<Bool> {
        Binding(
            get: { currentExpanded },
            set: { newValue in
                let isFrozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
                guard !node.isDisabled, newValue != currentExpanded,
                      activeSession?.drops("change", of: node, if: isFrozen) != true else { return }
                localExpanded = newValue
                if activeSession == nil {
                    hasLocalOverride = true
                }
                FyreControlHelpers.editControl(
                    node,
                    state: .checked(newValue),
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
        )
    }

    var body: some View {
        SwiftUI.DisclosureGroup(isExpanded: isExpandedBinding) {
            if let rowContainer {
                rows(in: rowContainer)
            } else {
                node.childrenViews(in: "content", default: true)
            }
        } label: {
            node.childrenViews(in: "label")
                .environment(\.fyreRowContainer, nil)
        }
        .onEveryChange(of: authoritativeExpanded) { _, newValue in
            hasLocalOverride = false
            if let newValue {
                localExpanded = newValue
            }
        }
    }

    private func rows(in container: FyreRowContainer) -> FyreRows {
        let children = node.childNodes(in: "content", default: true).filter { $0.isRenderableInContainer && !$0.isEmptyView }
        return FyreRows(parent: node, items: FyreNode.disambiguatedChildren(children), container: container, isEditable: false)
    }

    @MainActor
    private static func authoritativeExpanded(for node: FyreNode) -> Bool? {
        if case .checked(let isChecked) = node.controlState { isChecked } else { nil }
    }
}
#endif
