//
//  SecureField.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

/// A form element for entering private text such as passwords.
///
/// ## Attributes
/// * `value` / `text`
/// * `prompt`
struct SecureField: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @FocusState private var isFocused: Bool
    @State private var draftState = FyreTextDraftState()

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var isDisabled: Bool {
        FyreControlHelpers.isDisabled(node)
    }

    private func submit() {
        guard !isDisabled, !isFrozenSnapshot, !fyreContext.isFrozenSnapshot else { return }
        activeSession?.submit(node.id, isField: true)
    }

    private var prompt: String? {
        node.attributeValue(for: "prompt")
    }

    private var currentText: String {
        if case let .text(value, _, _) = node.controlState {
            return value
        }
        return node.attributeValue(for: "value")
            ?? node.attributeValue(for: "text")
            ?? ""
    }

    private var textBinding: Binding<String> {
        Binding(
            get: {
                draftState.displayedText(authoritative: currentText)
            },
            set: { newValue in
                FyreControlHelpers.editText(
                    node,
                    text: newValue,
                    authoritative: currentText,
                    draftState: $draftState,
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
        )
    }

    var body: some View {
        SteadyTextControl(
            text: textBinding.wrappedValue,
            instanceID: node.instanceID,
            isFrozen: isFrozenSnapshot || fyreContext.isFrozenSnapshot
        ) {
            SwiftUI.SecureField(
                text: textBinding,
                prompt: prompt.map(SwiftUI.Text.init)
            ) {
                node.childrenViews()
            }
        }
        .equatable()
        .focused($isFocused)
        .onSubmit(submit)
        .onAppear {
            draftState.syncFromAuthoritative(currentText)
            let shouldFocus = !isDisabled && activeSession?.store.focusedNodeID == node.id
            if isFocused != shouldFocus {
                isFocused = shouldFocus
            }
        }
        .onChange(of: FyrePageText(currentText, of: node)) { _, _ in
            draftState.syncFromAuthoritative(currentText)
        }
        .onChange(of: isDisabled) { _, disabled in
            if disabled && isFocused {
                isFocused = false
            }
        }
        .onChange(of: isFocused) { _, focused in
            guard !isFrozenSnapshot && !fyreContext.isFrozenSnapshot else { return }
            guard let activeSession else { return }
            activeSession.noteTextControl(node.id, hasFocus: focused)
            if focused {
                guard !isDisabled else {
                    isFocused = false
                    return
                }
                if activeSession.pendingFocusNodeID != node.id {
                    activeSession.setFocus(node.id)
                }
            } else {
                let targetNodeID = node.id
                activeSession.finishTextEdit(targetNodeID)
                Task { @MainActor in
                    if !isFocused && activeSession.pendingFocusNodeID == targetNodeID {
                        activeSession.setFocus(nil)
                    }
                }
            }
        }
        .onChange(of: activeSession?.store.focusedNodeID) { _, focusedNodeID in
            let shouldFocus = !isDisabled && focusedNodeID == node.id
            if isFocused != shouldFocus {
                isFocused = shouldFocus
            }
        }
    }
}
