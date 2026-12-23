//
//  TextField.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

/// A form element for entering text or formatted values.
///
/// ## Attributes
/// * `value` / `text`
/// * `prompt`
/// * `axis` (`horizontal`, `vertical`)
/// * `format` (`dateTime`, `url`, `iso8601`, `number`, `percent`, `currency`, `name`)
/// * `currencyCode`
/// * `nameStyle` (`short`, `medium`, `long`, `abbreviated`)
struct TextField: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @FocusState private var isFocused: Bool
    @State private var draftState = FyreTextDraftState()
    private var selection = PageTextSelection()

    init(node: FyreNode) {
        self.node = node
    }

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

    private var currentText: String {
        if case let .text(value, _, _) = node.controlState {
            return value
        }
        return node.attributeValue(for: "value")
            ?? node.attributeValue(for: "text")
            ?? ""
    }

    private var axis: Axis {
        node.attributeValue(for: "axis", strategy: .axis) ?? .horizontal
    }

    private var prompt: String? {
        node.attributeValue(for: "prompt")
    }

    private var format: String? {
        node.attributeValue(for: "format")
    }

    private var currencyCode: String? {
        guard let raw = node.attributeValue(for: "currencyCode")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private var nameStyle: PersonNameComponents.FormatStyle.Style {
        node.attributeValue(for: "nameStyle", strategy: PersonNameComponentsFormatStyleStyleParseStrategy()) ?? .medium
    }

    var body: some View {
        steadyField
            .focused($isFocused)
            .onSubmit(submit)
            .onAppear {
                showPageText()
                let shouldFocus = !isDisabled && activeSession?.store.focusedNodeID == node.id
                if isFocused != shouldFocus {
                    isFocused = shouldFocus
                }
            }
            .onChange(of: FyrePageText(currentText, of: node)) { _, _ in
                showPageText()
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

    private var steadyField: some View {
        SteadyTextControl(
            text: textBinding.wrappedValue,
            selection: selection.revision,
            instanceID: node.instanceID,
            isFrozen: isFrozenSnapshot || fyreContext.isFrozenSnapshot
        ) {
            field
        }
        .equatable()
    }

    @ViewBuilder
    private var field: some View {
        if let format {
            switch format {
            case "dateTime":
                let style: Date.FormatStyle = .dateTime
                SwiftUI.TextField(
                    value: valueBinding(format: style, fallbackParse: FyreDateParsing.parseISO8601DateTime),
                    format: style,
                    prompt: prompt.map(SwiftUI.Text.init)
                ) {
                    label
                }
            case "url":
                let style: URL.FormatStyle = .url
                SwiftUI.TextField(
                    value: valueBinding(format: style),
                    format: style,
                    prompt: prompt.map(SwiftUI.Text.init)
                ) {
                    label
                }
            case "iso8601":
                let style = Date.ISO8601FormatStyle()
                SwiftUI.TextField(
                    value: valueBinding(format: style, fallbackParse: FyreDateParsing.parseISO8601DateTime),
                    format: style,
                    prompt: prompt.map(SwiftUI.Text.init)
                ) {
                    label
                }
            case "number":
                let style: FloatingPointFormatStyle<Double> = .number
                SwiftUI.TextField(
                    value: valueBinding(format: style, fallbackParse: { FyreNumberParsing.parseDouble($0) }),
                    format: style,
                    prompt: prompt.map(SwiftUI.Text.init)
                ) {
                    label
                }
            case "percent":
                let style: FloatingPointFormatStyle<Double>.Percent = .percent
                SwiftUI.TextField(
                    value: valueBinding(format: style, fallbackParse: { FyreNumberParsing.parseDouble($0) }),
                    format: style,
                    prompt: prompt.map(SwiftUI.Text.init)
                ) {
                    label
                }
            case "currency":
                if let currencyCode, !currencyCode.isEmpty {
                    let style: FloatingPointFormatStyle<Double>.Currency = .currency(code: currencyCode)
                    SwiftUI.TextField(
                        value: valueBinding(format: style, fallbackParse: { FyreNumberParsing.parseDouble($0) }),
                        format: style,
                        prompt: prompt.map(SwiftUI.Text.init)
                    ) {
                        label
                    }
                } else {
                    plainField
                }
            case "name":
                let style: PersonNameComponents.FormatStyle = .name(style: nameStyle)
                SwiftUI.TextField(
                    value: valueBinding(format: style),
                    format: style,
                    prompt: prompt.map(SwiftUI.Text.init)
                ) {
                    label
                }
            default:
                plainField
            }
        } else {
            plainField
        }
    }

    private var plainField: some View {
        #if os(tvOS) || os(watchOS)
        SwiftUI.TextField(text: textBinding, prompt: prompt.map(SwiftUI.Text.init), axis: axis) {
            label
        }
        #else
        SwiftUI.TextField(
            text: textBinding,
            selection: selection.binding(TextSelection.self) { reportSelection() },
            prompt: prompt.map(SwiftUI.Text.init),
            axis: axis
        ) {
            label
        }
        #endif
    }

    private func showPageText() {
        let oldText = draftState.displayedText(authoritative: currentText)
        draftState.syncFromAuthoritative(currentText)
        #if !os(tvOS) && !os(watchOS)
        selection.pageChanged(node, from: oldText, isFocused: isFocused) { TextSelection($0, in: currentText) }
        #endif
    }

    private func reportSelection() {
        let text = draftState.displayedText(authoritative: currentText)
        guard !isFrozenSnapshot, !fyreContext.isFrozenSnapshot, text == currentText,
              let selected = PageTextSelection.newSelection(
                  in: text, known: node.selectedPositions, of: node, session: activeSession
              ) else { return }
        activeSession?.reportSelection(selected, in: node)
    }

    private var label: some View {
        node.childrenViews()
    }

    // MARK: - Binding Helpers

    private func valueBinding<S: ParseableFormatStyle>(
        format: S,
        fallbackParse: ((String) -> S.FormatInput?)? = nil
    ) -> Binding<S.FormatInput?> where S.FormatOutput == String {
        Binding(
            get: {
                let text = draftState.displayedText(authoritative: currentText)
                guard !text.isEmpty else { return nil }
                if let parsed = try? format.parseStrategy.parse(text) {
                    return parsed
                }
                return fallbackParse?(text)
            },
            set: { newValue in
                let formatted = newValue.map(format.format) ?? ""
                FyreControlHelpers.editText(
                    node,
                    text: formatted,
                    authoritative: currentText,
                    draftState: $draftState,
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
        )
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
                    selection: KeyboardFocus.selection(in: newValue, of: activeSession),
                    authoritative: currentText,
                    draftState: $draftState,
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
        )
    }
}

extension ParseStrategy where Self == AxisParseStrategy {
    static var axis: AxisParseStrategy { AxisParseStrategy() }
}

struct AxisParseStrategy: ParseStrategy, Sendable {
    typealias ParseInput = String
    typealias ParseOutput = Axis

    func parse(_ value: String) throws -> Axis {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.hasPrefix(".") ? String(trimmed.dropFirst()) : trimmed
        switch normalized {
        case "horizontal":
            return .horizontal
        case "vertical":
            return .vertical
        default:
            throw FyreControlParseError()
        }
    }
}
