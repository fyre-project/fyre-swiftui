//
//  SecureField.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

/// A form element for entering private text such as passwords.
///
/// ## Attributes
/// * `text`, or its alias `value`
/// * `prompt`
struct SecureField: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreIsInAlert) private var isInAlert
    @FocusState private var isFocused: Bool
    @State private var draftState = FyreTextDraftState()

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var isDisabled: Bool {
        FyreControlHelpers.isDisabled(node)
    }

    private func submit() {
        let isFrozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
        guard !isDisabled, activeSession?.drops("submit", of: node, if: isFrozen) != true else { return }
        activeSession?.submit(node.id, isInAlert: isInAlert)
    }

    private var prompt: String? {
        node.attributeValue(for: "prompt")
    }

    private var currentText: String {
        node.typedText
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
                    draftState: draftState,
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
                if !isFocused { activeSession?.finishFilledText(node.id) }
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
        .modifier(FyreTextTraits(node: node))
        .focused($isFocused)
        .onSteadySubmit(submit)
        .onAppear {
            draftState.syncFromAuthoritative(currentText)
            let shouldFocus = !isDisabled && activeSession?.store.focusRequest?.nodeID == node.id
            if isFocused != shouldFocus { isFocused = shouldFocus }
        }
        .onEveryChange(of: FyrePageText(currentText, of: node)) { _, _ in
            draftState.syncFromAuthoritative(currentText)
        }
        .onEveryChange(of: draftState.replacement) { _, _ in
            _ = draftState.showReplacement()
        }
        .onEveryChange(of: isDisabled) { _, disabled in
            if disabled && isFocused {
                isFocused = false
            }
        }
        .onEveryChange(of: isFocused) { _, focused in
            let isFrozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
            guard let activeSession,
                  !activeSession.drops(focused ? "focus" : "blur", of: node, if: isFrozen) else { return }
            if focused {
                guard !isDisabled else {
                    isFocused = false
                    return
                }
                if activeSession.pendingFocusNodeID != node.id {
                    activeSession.setFocus(node.id)
                }
            } else {
                activeSession.finishTextEdit(node.id)
                activeSession.loseFocus(node.id) { isFocused }
            }
        }
        .modifier(FyrePageFocus(
            node: node,
            session: activeSession,
            isFrozen: isFrozenSnapshot || fyreContext.isFrozenSnapshot,
            isFocused: $isFocused
        ))
    }
}
