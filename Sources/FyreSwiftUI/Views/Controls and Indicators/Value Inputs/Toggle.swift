//
//  Toggle.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

/// A form element that controls a boolean value.
///
/// ## Attributes
/// * `isOn`, or its alias `value`
struct Toggle: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    @MainActor
    static func resolveIsOn(for node: FyreNode) -> Bool {
        if case let .checked(value) = node.controlState { value } else { false }
    }

    var body: some View {
        StableToggle(
            node: node,
            session: session ?? fyreContext.session,
            isFrozenSnapshot: isFrozenSnapshot || fyreContext.isFrozenSnapshot
        )
    }
}

/// Runs again only if one of its values has changed, for the same reasons as `StableButton`.
private struct StableToggle: View {
    let node: FyreNode
    let session: FyreTabSession?
    let isFrozenSnapshot: Bool

    private var isDisabled: Bool {
        FyreControlHelpers.isDisabled(node)
    }

    private var currentIsOn: Bool {
        Toggle.resolveIsOn(for: node)
    }

    private var isOn: Binding<Bool> {
        Binding(
            get: { currentIsOn },
            set: { newValue in
                guard !isDisabled, newValue != currentIsOn else { return }
                FyreControlHelpers.editControl(
                    node,
                    state: .checked(newValue),
                    session: session,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
        )
    }

    var body: some View {
        SwiftUI.Toggle(isOn: isOn) {
            ControlLabel(children: node.disambiguatedRenderableNonTemplateChildren())
        }
    }
}
