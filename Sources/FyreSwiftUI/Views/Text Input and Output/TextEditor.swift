//
//  TextEditor.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

#if os(iOS) || os(macOS) || os(visionOS)

/// A multi-line, long-form text editor with optional rich Markdown editing on OS 26+.
///
/// ## Attributes
/// * `value` / `text` — plain text or Markdown string (single source of truth in `FyreControlState.text`)
/// * `rich` — opt-in boolean (`rich="true"`) enabling rich `AttributedString` editing on iOS/macOS/visionOS 26+
/// * `format` — set `format="markdown"` to opt in to rich Markdown editing on iOS/macOS/visionOS 26+
struct TextEditor: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fontResolutionContext) private var fontResolutionContext
    @FocusState private var isFocused: Bool
    @State private var draftState = FyreTextDraftState()
    @State private var richDraft: AttributedString
    @State private var richDraftSourceMarkdown: String
    private var selection = PageTextSelection()

    init(node: FyreNode) {
        self.node = node
        let initialText = Self.resolveText(for: node)
        let isRich = Self.isRichTextMode(for: node)
        self._richDraft = State(initialValue: isRich ? Self.attributedString(fromMarkdown: initialText) : AttributedString())
        self._richDraftSourceMarkdown = State(initialValue: isRich ? initialText : "")
    }

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var isDisabled: Bool {
        FyreControlHelpers.isDisabled(node)
    }

    private var isRichTextMode: Bool {
        Self.isRichTextMode(for: node)
    }

    private var currentText: String {
        Self.resolveText(for: node)
    }

    private var textBinding: Binding<String> {
        Binding(
            get: {
                // Reading the text of the page here, too, would let SwiftUI update the editor as soon as that changes. The draft
                // would still be the old one, and SwiftUI would take back the word that the user has just composed.
                draftState.draftText ?? currentText
            },
            set: { newValue in
                applyLocalEdit(newValue, selection: KeyboardFocus.selection(in: newValue, of: activeSession))
            }
        )
    }

    @available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
    private var richTextBinding: Binding<AttributedString> {
        Binding(
            get: {
                let displayed = draftState.displayedText(authoritative: currentText)
                if richDraftSourceMarkdown == displayed {
                    return richDraft
                }
                return Self.attributedString(fromMarkdown: displayed)
            },
            set: { newAttributed in
                guard !isDisabled, !isFrozenSnapshot, !fyreContext.isFrozenSnapshot else { return }
                richDraft = newAttributed
                let markdown = MarkdownText(newAttributed, fontContext: fontResolutionContext)
                richDraftSourceMarkdown = markdown.text
                applyLocalEdit(
                    markdown.text,
                    selection: KeyboardFocus.selection(in: String(newAttributed.characters), of: activeSession)
                        .map(markdown.positions(of:))
                )
            }
        )
    }

    private func applyLocalEdit(_ newValue: String, selection: Range<Int>?) {
        FyreControlHelpers.editText(
            node,
            text: newValue,
            selection: selection,
            authoritative: currentText,
            draftState: $draftState,
            session: session,
            fyreContext: fyreContext,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }

    private func syncRichDraftIfNeeded(for text: String, force: Bool = false) {
        guard isRichTextMode else { return }
        if force || richDraftSourceMarkdown != text {
            richDraft = Self.attributedString(fromMarkdown: text)
            richDraftSourceMarkdown = text
        }
    }

    @ViewBuilder
    private var editorView: some View {
        if isRichTextMode, #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
            steady(richTextBinding.wrappedValue) {
                SwiftUI.TextEditor(text: richTextBinding, selection: richSelectionBinding)
            }
        } else {
            steady(textBinding.wrappedValue) {
                SwiftUI.TextEditor(
                    text: textBinding,
                    selection: selection.binding(TextSelection.self) { reportSelection() }
                )
            }
        }
    }

    @available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
    private var richSelectionBinding: Binding<AttributedTextSelection> {
        let binding = selection.binding(AttributedTextSelection.self) { reportSelection() }
        return Binding(
            get: { binding.wrappedValue ?? AttributedTextSelection() },
            set: { binding.wrappedValue = $0 }
        )
    }

    private var isRichEditor: Bool { Self.isRichEditor(node) }

    static func isRichEditor(_ node: FyreNode) -> Bool {
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) { isRichTextMode(for: node) } else { false }
    }

    /// The Markdown of the rich text. There is none if the page writes its Markdown in another way than this client, so
    /// that the positions in it are not known.
    private var richMarkdown: MarkdownText? {
        let markdown = MarkdownText(richDraft, fontContext: fontResolutionContext)
        return markdown.text == richDraftSourceMarkdown ? markdown : nil
    }

    private func showPageText() {
        let oldText = draftState.displayedText(authoritative: currentText)
        draftState.syncFromAuthoritative(currentText)
        syncRichDraftIfNeeded(for: currentText)
        selection.pageChanged(node, from: oldText, isFocused: isFocused) { positions in
            guard isRichEditor else { return TextSelection(positions, in: currentText) }
            guard #available(iOS 26.0, macOS 26.0, visionOS 26.0, *),
                  let shown = richMarkdown?.characters(at: positions),
                  let range = Range<AttributedString.Index>(NSRange(shown), in: richDraft) else { return nil }
            return range.isEmpty
                ? AttributedTextSelection(insertionPoint: range.lowerBound)
                : AttributedTextSelection(range: range)
        }
    }

    private func reportSelection() {
        let text = draftState.displayedText(authoritative: currentText)
        guard !isFrozenSnapshot, !fyreContext.isFrozenSnapshot, text == currentText else { return }
        // In a rich text editor, the positions of the page are those in its Markdown.
        let markdown = isRichEditor ? richMarkdown : nil
        guard !isRichEditor || markdown != nil else { return }
        let known = node.selectedPositions.map { markdown?.characters(at: $0) ?? $0 }
        guard let selected = PageTextSelection.newSelection(
            in: isRichEditor ? String(richDraft.characters) : text, known: known, of: node, session: activeSession
        ) else { return }
        activeSession?.reportSelection(markdown?.positions(of: selected) ?? selected, in: node)
    }

    private func steady(_ text: some Equatable, editor: @escaping () -> SwiftUI.TextEditor) -> some View {
        SteadyTextControl(
            text: text,
            selection: selection.revision,
            instanceID: node.instanceID,
            isFrozen: isFrozenSnapshot || fyreContext.isFrozenSnapshot,
            control: editor
        )
        .equatable()
    }

    var body: some View {
        editorView
            .focused($isFocused)
            .onAppear {
                showPageText()
                let shouldFocus = !isDisabled && activeSession?.store.focusedNodeID == node.id
                if isFocused != shouldFocus {
                    isFocused = shouldFocus
                }
            }
            .onChange(of: isRichTextMode) { _, nowRich in
                selection.reset()
                if nowRich {
                    let displayed = draftState.displayedText(authoritative: currentText)
                    richDraft = Self.attributedString(fromMarkdown: displayed)
                    richDraftSourceMarkdown = displayed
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
            .modifier(FyrePageFocus(
                node: node,
                session: activeSession,
                isFrozen: isFrozenSnapshot || fyreContext.isFrozenSnapshot,
                isFocused: $isFocused
            ))
    }

    // MARK: - Rich Text / Markdown Helpers

    @MainActor
    static func resolveText(for node: FyreNode) -> String {
        if case let .text(value, _, _) = node.controlState {
            return value
        }
        return node.attributeValue(for: "value")
            ?? node.attributeValue(for: "text")
            ?? ""
    }

    @MainActor
    static func isRichTextMode(for node: FyreNode) -> Bool {
        if node.attributeValue(for: "rich") != nil {
            return node.presenceBool(for: "rich")
        }
        if let rawFormat = node.attributeValue(for: "format") {
            let normalized = rawFormat.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalized == "markdown"
        }
        return false
    }

    static func attributedString(fromMarkdown markdown: String) -> AttributedString {
        guard !markdown.isEmpty else { return AttributedString() }
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let parsed = try? AttributedString(markdown: markdown, options: options) {
            return parsed
        }
        return AttributedString(markdown)
    }

    static func markdown(from attributed: AttributedString, fontContext: Font.Context? = nil) -> String {
        MarkdownText(attributed, fontContext: fontContext).text
    }
}
#endif
