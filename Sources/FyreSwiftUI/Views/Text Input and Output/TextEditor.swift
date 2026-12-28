//
//  TextEditor.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

#if os(iOS) || os(macOS) || os(visionOS)

/// A multi-line, long-form text editor with optional rich Markdown editing.
///
/// ## Attributes
/// * `text`, or its alias `value` — plain text or Markdown string (single source of truth in `FyreControlState.text`)
/// * `rich` — opt-in boolean (`rich="true"`) enabling rich `AttributedString` editing
/// * `format` — set `format="markdown"` to opt in to rich Markdown editing
///
/// A rich text has the formats of Markdown: bold, italics, strikethrough, code and links. What the user types never turns into one.
/// Of a picture, the editor only shows the words that describe it. The picture stays in the text for as long as they do.
struct TextEditor: View {
    private let newNode: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fontResolutionContext) private var fontResolutionContext
    @FocusState private var isFocused: Bool
    @State private var element: Element
    @State private var draftState = FyreTextDraftState()
    @State private var richDraft: RichDraft
    private var selection = PageTextSelection()

    /// The element, and whether another page covers it. The bindings of the editor ask here each time. If the editor
    /// updated instead whenever the user comes back to a page, its row on iOS would get higher than in an app.
    @MainActor
    private final class Element {
        var node: FyreNode
        var isFrozen = false
        /// Whether the user has been in the editor.
        var isUsed = false
        /// How often the editor had to update although its text is the same.
        var updates = 0
        var pageText: FyrePageText?

        init(node: FyreNode) {
            self.node = node
        }
    }

    /// The rich text, and the Markdown that it stands for. It is an object for the same reason as ``FyreTextDraftState``.
    @MainActor
    @Observable
    final class RichDraft {
        @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

        var text = AttributedString()
        var markdown = ""
        @ObservationIgnored var pictures = MarkdownPictures(in: AttributedString())
        /// Where the cursor was before the last change of the user, in the text as it shows. It goes back there if the editor does
        /// not take the change.
        @ObservationIgnored var cursorBeforeEdit = 0

        func show(_ markdown: String) {
            (text, pictures) = TextEditor.richText(of: markdown)
            self.markdown = markdown
        }

        func take(_ newText: AttributedString) {
            pictures.follow(from: text, to: newText)
            text = newText
        }
    }

    init(node: FyreNode) {
        newNode = node
        _element = State(initialValue: Element(node: node))
        let richDraft = RichDraft()
        if Self.isRichTextMode(for: node) { richDraft.show(node.typedText) }
        _richDraft = State(initialValue: richDraft)
    }

    private var node: FyreNode { element.node }
    private var isFrozen: Bool { element.isFrozen }

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var isDisabled: Bool {
        FyreControlHelpers.isDisabled(node)
    }

    private var isRichTextMode: Bool {
        Self.isRichTextMode(for: node, session: activeSession)
    }

    private var currentText: String {
        node.typedText
    }

    private var textBinding: Binding<String> {
        Binding(
            get: {
                // Reading the text of the page here, too, would let SwiftUI update the editor as soon as that changes, and once more
                // when the draft has it.
                draftState.draftText ?? currentText
            },
            set: { newValue in
                applyLocalEdit(newValue, selection: KeyboardFocus.selection(in: newValue, of: activeSession))
            }
        )
    }

    private var displayedText: String { draftState.displayedText(authoritative: currentText) }

    private var shownRichText: AttributedString {
        richDraft.markdown == displayedText ? richDraft.text : Self.attributedString(fromMarkdown: displayedText)
    }

    private var richTextBinding: Binding<AttributedString> {
        Binding(
            get: { shownRichText },
            set: { newAttributed in
                let isSame = newAttributed == shownRichText
                guard !isDisabled, isSame ? !isFrozen : activeSession?.drops("input", of: node, if: isFrozen) != true else { return }
                if richDraft.markdown != displayedText { richDraft.show(displayedText) }
                let before = String(richDraft.text.characters)
                let known = node.selectedPositions.flatMap { richMarkdown?.characters(at: $0).upperBound }
                // SwiftUI often sets the same text again. If nobody takes it, a new color of the editor ends the word that the user composes.
                richDraft.take(newAttributed)
                // The page keeps its own Markdown until there is an edit.
                guard !isSame else { return }
                let markdown = MarkdownText(newAttributed, pictures: richDraft.pictures, fontContext: fontResolutionContext)
                richDraft.markdown = markdown.text
                let shown = String(newAttributed.characters)
                let selected = KeyboardFocus.selection(in: shown, of: activeSession)
                richDraft.cursorBeforeEdit = FyreTextLimit.cursor(before: shown, from: before, now: selected?.upperBound, known: known)
                applyLocalEdit(markdown.text, selection: selected.map(markdown.positions(of:)))
            }
        )
    }

    private func applyLocalEdit(_ newValue: String, selection: Range<Int>?) {
        FyreControlHelpers.editText(
            node,
            text: newValue,
            selection: selection,
            authoritative: currentText,
            draftState: draftState,
            session: session,
            fyreContext: fyreContext.withFrozenSnapshot(isFrozen),
            isFrozenSnapshot: isFrozen
        )
    }

    @ViewBuilder
    private var editorView: some View {
        if isRichTextMode {
            steady(richTextBinding.wrappedValue) {
                SwiftUI.TextEditor(text: richTextBinding, selection: richSelectionBinding)
            }
            .attributedTextFormattingDefinition(MarkdownFormats(fontContext: fontResolutionContext))
        } else {
            steady(textBinding.wrappedValue) {
                SwiftUI.TextEditor(
                    text: textBinding,
                    selection: selection.binding(TextSelection.self) { reportSelection() }
                )
            }
        }
    }

    private var richSelectionBinding: Binding<AttributedTextSelection> {
        let binding = selection.binding(AttributedTextSelection.self, needsSelection: true) { reportSelection() }
        return Binding(
            get: { binding.wrappedValue ?? AttributedTextSelection() },
            set: { binding.wrappedValue = $0 }
        )
    }

    private var isRichEditor: Bool { Self.isRichEditor(node) }

    static func isRichEditor(_ node: FyreNode) -> Bool {
        isRichTextMode(for: node)
    }

    /// The Markdown of the rich text. There is none if the page writes its Markdown in another way than this client, so
    /// that the positions in it are not known.
    private var richMarkdown: MarkdownText? {
        let markdown = MarkdownText(richDraft.text, pictures: richDraft.pictures, fontContext: fontResolutionContext)
        return markdown.text == richDraft.markdown ? markdown : nil
    }

    private func showPageText() {
        let oldText = draftState.displayedText(authoritative: currentText)
        draftState.syncFromAuthoritative(currentText, isComposing: isFocused && KeyboardFocus.isComposing(in: activeSession))
        if isRichTextMode, richDraft.markdown != currentText { richDraft.show(currentText) }
        selection.pageChanged(node, from: oldText, isFocused: isFocused) { positions in
            guard isRichEditor else { return TextSelection(positions, in: currentText) }
            return (richMarkdown?.characters(at: positions)).flatMap(richSelection)
        }
    }

    /// Selects these positions of the rich text as it shows.
    private func richSelection(_ positions: Range<Int>) -> AttributedTextSelection? {
        guard let range = Range<AttributedString.Index>(NSRange(positions), in: richDraft.text) else { return nil }
        return range.isEmpty
            ? AttributedTextSelection(insertionPoint: range.lowerBound)
            : AttributedTextSelection(range: range)
    }

    private func showReplacement() {
        guard let cursor = draftState.showReplacement() else { return }
        let text = draftState.displayedText(authoritative: currentText)
        guard isRichEditor else { return selection.show(TextSelection(cursor..<cursor, in: text)) }
        richDraft.show(text)
        // It takes the cursor of no page: its positions are those in the Markdown.
        richSelection(richDraft.cursorBeforeEdit..<richDraft.cursorBeforeEdit).map(selection.show)
    }

    private func reportSelection() {
        let text = draftState.displayedText(authoritative: currentText)
        guard text == currentText, activeSession?.drops("selectionchange", of: node, if: isFrozen) != true else { return }
        // In a rich text editor, the positions of the page are those in its Markdown.
        let markdown = isRichEditor ? richMarkdown : nil
        guard !isRichEditor || markdown != nil else { return }
        let known = node.selectedPositions.map { markdown?.characters(at: $0) ?? $0 }
        guard let selected = PageTextSelection.newSelection(
            in: isRichEditor ? String(richDraft.text.characters) : text, known: known, of: node, session: activeSession
        ) else { return }
        activeSession?.reportSelection(markdown?.positions(of: selected) ?? selected, in: node)
    }

    private func steady(_ text: some Equatable, editor: @escaping () -> SwiftUI.TextEditor) -> some View {
        SteadyTextControl(text: text, revision: selection.revision + element.updates, control: editor).equatable()
    }

    /// Runs before the editor shows anything.
    private func prepare() {
        let isFrozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
        element.isUsed = element.isUsed || isFocused
        // An input method can finish a word after the page was covered. Then the editor has to show the text of the page again.
        if element.isUsed, element.node !== newNode || element.isFrozen != isFrozen { element.updates += 1 }
        element.node = newNode
        element.isFrozen = isFrozen
        draftState.start(with: currentText)
        let pageText = FyrePageText(currentText, of: node)
        if pageText.isEdit(since: element.pageText) { takeWord() }
        element.pageText = pageText
    }

    /// On a Mac, the page knows a word before SwiftUI hands it over. The editor needs it at once: if SwiftUI updates the editor
    /// in the same moment, because of its color for example, it writes the text again that the editor was built with.
    private func takeWord() {
        // A rich text editor hands over its words before they are finished.
        guard isFocused, !isRichEditor, draftState.takeWord(in: currentText) else { return }
        let end = currentText.utf16.count
        selection.prepare(TextSelection(node.selectedPositions ?? end..<end, in: currentText))
    }

    var body: some View {
        let _ = prepare()
        editorView
            .modifier(FyreTextTraits(node: node))
            .focused($isFocused)
            .onAppear {
                showPageText()
                let shouldFocus = !isDisabled && activeSession?.store.focusRequest?.nodeID == node.id
                if isFocused != shouldFocus { isFocused = shouldFocus }
            }
            .onEveryChange(of: isRichTextMode) { _, nowRich in
                selection.reset()
                if nowRich { richDraft.show(draftState.displayedText(authoritative: currentText)) }
            }
            .onEveryChange(of: FyrePageText(currentText, of: node)) { _, _ in
                showPageText()
            }
            .onEveryChange(of: draftState.replacement) { _, _ in
                showReplacement()
            }
            .onEveryChange(of: isDisabled) { _, disabled in
                if disabled && isFocused {
                    isFocused = false
                }
            }
            .onEveryChange(of: isFocused) { _, focused in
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
                    selection.reportSoon(reportSelection)
                } else {
                    activeSession.finishTextEdit(node.id)
                    activeSession.loseFocus(node.id) { isFocused }
                }
            }
            .modifier(FyrePageFocus(
                node: node,
                session: activeSession,
                isFrozen: isFrozen,
                isFocused: $isFocused
            ))
    }

    // MARK: - Rich Text / Markdown Helpers

    @MainActor
    static func isRichTextMode(for node: FyreNode, session: FyreTabSession? = nil) -> Bool {
        if node.attributeValue(for: "rich") != nil {
            return node.presenceBool(for: "rich", session: session)
        }
        if let rawFormat = node.attributeValue(for: "format") {
            let normalized = rawFormat.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalized == "markdown"
        }
        return false
    }

    static func attributedString(fromMarkdown markdown: String) -> AttributedString { richText(of: markdown).text }

    static func richText(of markdown: String) -> (text: AttributedString, pictures: MarkdownPictures) {
        if !markdown.isEmpty, let read = try? MarkdownPictures.read(markdown) { return read }
        let text = AttributedString(markdown)
        return (text, MarkdownPictures(in: text))
    }

    static func markdown(from attributed: AttributedString, fontContext: Font.Context? = nil) -> String {
        MarkdownText(attributed, fontContext: fontContext).text
    }
}
#endif
