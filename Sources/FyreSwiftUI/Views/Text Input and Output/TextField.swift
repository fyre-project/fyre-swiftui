//
//  TextField.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

/// A form element for entering text or formatted values.
///
/// ## Attributes
/// * `value` / `text` - With a `format`, the value and not its look: `0.25` for 25 %, and a date such as `2026-12-24T18:30`.
/// * `type` - `number` for a number, which the page writes and gets as `1234.5`, whatever the user writes.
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
    @Environment(\.fyreIsInAlert) private var isInAlert
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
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
        let isFrozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
        guard !isDisabled, activeSession?.drops("submit", of: node, if: isFrozen) != true else { return }
        activeSession?.submit(node.id, isInAlert: isInAlert)
    }

    private var currentText: String {
        node.typedText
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

    /// Whether the user reads and writes the value in another way than the page.
    static func hasFormat(_ node: FyreNode) -> Bool {
        node.tagName == "TextField" && (node.attributeValue(for: "format") != nil || isNumber(node))
    }

    private static func isNumber(_ node: FyreNode) -> Bool {
        node.attributeValue(for: "type")?.lowercased() == "number"
    }

    private var nameStyle: PersonNameComponents.FormatStyle.Style {
        node.attributeValue(for: "nameStyle", strategy: PersonNameComponentsFormatStyleStyleParseStrategy()) ?? .medium
    }

    var body: some View {
        steadyField
            .modifier(FyreTextTraits(node: node))
            .focused($isFocused)
            .onSteadySubmit(submit)
            .onAppear {
                showPageText()
                KeyboardFocus.moveToNewControl(
                    $isFocused, to: !isDisabled && activeSession?.store.focusRequest?.nodeID == node.id, in: activeSession
                )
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
                    selection.reportSoon(reportSelection)
                } else {
                    activeSession.finishTextEdit(node.id)
                    // SwiftUI does not hand over the word in a field that gets disabled.
                    showPageText()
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

    private var steadyField: some View {
        SteadyTextControl(
            text: textBinding.wrappedValue,
            revision: selection.revision,
            instanceID: node.instanceID,
            isFrozen: isFrozenSnapshot || fyreContext.isFrozenSnapshot
        ) {
            field
        }
        .equatable()
    }

    @ViewBuilder
    private var field: some View {
        switch format {
        case "dateTime":
            formatted(dateStyle, read: { dates.read($0) }, write: { dates.write($0, .dayAndTime) })
        case "iso8601":
            formatted(Date.ISO8601FormatStyle(), read: { dates.read($0) }, write: { dates.write($0, .dayAndTime) })
        case "url":
            formatted(URL.FormatStyle.url, read: { try? URL($0, strategy: .url) }, write: \.absoluteString)
        case "number":
            formatted(FloatingPointFormatStyle<Double>.number, read: FyreNumberParsing.parseDouble, write: FyreNumberParsing.text)
        case "percent":
            formatted(
                FloatingPointFormatStyle<Double>.Percent.percent, read: FyreNumberParsing.parseDouble, write: FyreNumberParsing.text
            )
        case "currency" where node.currencyCode != nil:
            formatted(
                FloatingPointFormatStyle<Double>.Currency.currency(code: node.currencyCode ?? ""),
                read: FyreNumberParsing.parseDouble, write: FyreNumberParsing.text
            )
        case "name":
            formatted(
                PersonNameComponents.FormatStyle.name(style: nameStyle),
                read: { try? PersonNameComponents($0) }, write: { $0.formatted(.name(style: .long)) }
            )
        default:
            plainField
        }
    }

    private var dates: FyreDates {
        FyreDates(in: timeZone)
    }

    private var dateStyle: Date.FormatStyle {
        var style = Date.FormatStyle.dateTime
        style.timeZone = timeZone
        return style
    }

    /// A field that shows the value of the page in the look of `style`.
    private func formatted<Style: ParseableFormatStyle>(
        _ style: Style, read: @escaping (String) -> Style.FormatInput?, write: @escaping (Style.FormatInput) -> String
    ) -> some View where Style.FormatOutput == String {
        SwiftUI.TextField(
            value: Binding(
                get: { read(draftState.displayedText(authoritative: currentText)) },
                set: { edit($0.map(write) ?? "") }
            ),
            format: style,
            prompt: prompt.map(SwiftUI.Text.init)
        ) {
            label
        }
    }

    @ViewBuilder
    private var plainField: some View {
        #if os(tvOS) || os(watchOS)
        fieldWithoutSelection
        #else
        if number == nil {
            SwiftUI.TextField(
                text: textBinding,
                selection: selection.binding(TextSelection.self) { reportSelection() },
                prompt: prompt.map(SwiftUI.Text.init),
                axis: axis
            ) {
                label
            }
        } else {
            fieldWithoutSelection
        }
        #endif
    }

    private var fieldWithoutSelection: some View {
        SwiftUI.TextField(text: textBinding, prompt: prompt.map(SwiftUI.Text.init), axis: axis) {
            label
        }
    }

    /// For a field with `type="number"`.
    private var number: FyreNumberText? {
        Self.isNumber(node) ? FyreNumberText(locale: locale) : nil
    }

    /// How the text of the page stands in the field.
    private var look: String {
        number?.look(currentText) ?? currentText
    }

    private func showPageText() {
        // On a Mac, the page knows a word before it is finished. SwiftUI must not get it from here: the next update of the
        // field would end the word, and the input method would write it a second time. A `TextEditor` does need it.
        guard !isFocused || !KeyboardFocus.isComposing(in: activeSession) else { return }
        // The user can write the number of the page in another way, such as `1,50`.
        if let number, let draft = draftState.draftText, number.value(draft) == currentText { return }
        let oldText = draftState.displayedText(authoritative: currentText)
        draftState.syncFromAuthoritative(look)
        #if !os(tvOS) && !os(watchOS)
        selection.pageChanged(node, from: oldText, isFocused: isFocused) { TextSelection($0, in: currentText) }
        #endif
    }

    private func reportSelection() {
        let text = draftState.displayedText(authoritative: currentText)
        let isFrozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
        guard !Self.hasFormat(node), text == currentText,
              activeSession?.drops("selectionchange", of: node, if: isFrozen) != true,
              let selected = PageTextSelection.newSelection(
                  in: text, known: node.selectedPositions, of: node, session: activeSession
              ) else { return }
        activeSession?.reportSelection(selected, in: node)
    }

    private var label: some View {
        node.childrenViews()
    }

    private var textBinding: Binding<String> {
        Binding(
            get: { draftState.displayedText(authoritative: look) },
            set: { edit($0) }
        )
    }

    private func edit(_ text: String) {
        FyreControlHelpers.editText(
            node,
            text: text,
            value: number?.value(text),
            // The positions in the look of a value are others for the page.
            selection: Self.hasFormat(node) ? nil : KeyboardFocus.selection(in: text, of: activeSession),
            authoritative: look,
            draftState: draftState,
            session: session,
            fyreContext: fyreContext,
            isFrozenSnapshot: isFrozenSnapshot
        )
        if !isFocused { activeSession?.finishFilledText(node.id) }
    }

    private func showReplacement() {
        guard let cursor = draftState.showReplacement() else { return }
        #if !os(tvOS) && !os(watchOS)
        selection.show(TextSelection(cursor..<cursor, in: textBinding.wrappedValue))
        #endif
    }
}

extension FyreNode {
    /// The currency of a value with `format="currency"`, such as `EUR`.
    var currencyCode: String? {
        guard let raw = attributeValue(for: "currencyCode")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }
}

/// A number in a field with `type="number"`. The page has `1234.5`, and the user reads and writes `1234,5` in German
/// (client-spec 4.5).
struct FyreNumberText {
    let locale: Locale

    /// What stands in the field. What is no number stays as it is.
    func look(_ value: String) -> String {
        FyreNumberParsing.parseDouble(value) == nil ? value : String(value.map { signsOfUser[$0] ?? $0 })
    }

    /// What the page gets: a number, also while the user still writes `12,`, or else the text as it is.
    func value(_ text: String) -> String {
        let signsOfPage = Dictionary(signsOfUser.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        var value = String(text.map { signsOfPage[$0] ?? $0 }).trimmingCharacters(in: .whitespaces)
        if value.last == "." { value.removeLast() }
        return FyreNumberParsing.parseDouble(value) == nil ? text : value
    }

    /// The digits and the point of the page, and what the user writes for them.
    private var signsOfUser: [Character: Character] {
        var signs: [Character: Character] = [:]
        for digit in 0...9 { signs[Character("\(digit)")] = digit.formatted(.number.locale(locale)).first }
        signs["."] = locale.decimalSeparator?.first
        return signs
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
