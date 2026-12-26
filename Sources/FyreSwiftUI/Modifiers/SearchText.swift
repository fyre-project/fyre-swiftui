import SwiftUI
import FyreBridge

/// Gives a search field the text of an attribute. What the user types shows at once, and the page hears about it.
struct SearchText<Field: View>: View {
    let attribute: NodeAttributeReference<String>
    let node: FyreNode
    let session: FyreTabSession
    let isFrozen: Bool
    @ViewBuilder let field: (Binding<String>) -> Field

    @Environment(\.searchSelection) private var selectionSource
    @State private var draft = SearchDraft()
    /// Whether the page has a new text that waits until the user has finished a word.
    @State private var hasWaitingText = false

    private var isTyping: Bool {
        #if os(tvOS) || os(watchOS)
        // SwiftUI does not tell when the user leaves the field. So this ends when the page has the newest text.
        draft.text != nil && draft.text != pageText
        #else
        KeyboardFocus.isInSearchField(of: session)
        #endif
    }

    private var pageText: String {
        attribute.text(on: node) ?? ""
    }

    private var text: Binding<String> {
        Binding(
            get: { draft.text ?? pageText },
            set: { newValue in
                guard newValue != draft.text ?? pageText, !session.drops("input", of: node, if: isFrozen) else { return }
                draft.type(newValue)
                attribute.sendInput(newValue, node: node, session: session)
            }
        )
    }

    var body: some View {
        selecting(field(text))
            .onEveryChange(of: pageText, initial: true) { showPageText() }
            .task(every: hasWaitingText) {
                while hasWaitingText {
                    guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { return }
                    showPageText()
                }
            }
            #if !os(tvOS) && !os(watchOS)
            // `searchFocused` would take the focus away from a page that listens for it with the same modifier.
            .onReceive(NotificationCenter.default.publisher(for: KeyboardFocus.didLeaveField)) { _ in
                Task {
                    if !isTyping { showPageText() }
                }
            }
            #endif
    }

    /// Adds what `searchSelection` asks for. SwiftUI takes it after `searchable`.
    @ViewBuilder
    private func selecting(_ searchable: Field) -> some View {
        #if os(iOS) || os(macOS) || os(visionOS)
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *), let selectionSource {
            searchable.modifier(SearchSelectionField(
                source: selectionSource, session: session, isFrozen: isFrozen,
                text: { draft.text ?? pageText }, hasTyped: { draft.hasTyped($0) }
            ))
        } else {
            searchable
        }
        #else
        searchable
        #endif
    }

    private func showPageText() {
        hasWaitingText = isTyping && KeyboardFocus.isComposing(in: session)
        if !hasWaitingText {
            draft.pageChanged(to: pageText, isTyping: isTyping)
        }
    }
}

extension View {
    /// Tells the page when the user closes the search field. Use it on the view that `searchable` is added to.
    /// With `isPresented`, that attribute says it, and no `dismiss` is sent here.
    @MainActor
    func reportingSearchEnd(to session: FyreTabSession, of node: FyreNode, isFrozen: Bool, sendsDismiss: Bool = true) -> some View {
        #if os(tvOS) || os(watchOS)
        self
        #else
        background(SearchCloser(node: node, session: session, isFrozen: isFrozen, sendsDismiss: sendsDismiss))
        #endif
    }
}

#if !os(tvOS) && !os(watchOS)
/// Only a view inside the searched one can see whether the user searches.
private struct SearchCloser: View {
    let node: FyreNode
    let session: FyreTabSession
    let isFrozen: Bool
    let sendsDismiss: Bool

    @Environment(\.isSearching) private var isSearching
    @Environment(\.fyreIsCovered) private var isCovered
    @State private var place = PageKeyboard.Place()

    var body: some View {
        SwiftUI.Color.clear
            .background { PageAnchor(session: session, place: place) }
            .onEveryChange(of: isSearching && !isFrozen, initial: true) { place.isSearching = isSearching && !isFrozen }
            .onEveryChange(of: isCovered, initial: true) { place.isCovered = isCovered }
            .onEveryChange(of: isSearching) { wasSearching, isSearching in
                guard sendsDismiss, wasSearching, !isSearching, !session.drops("dismiss", of: node, if: isFrozen) else { return }
                session.dispatchCustomEvent(node.id, name: "dismiss", detailJSON: "{}", isFromUser: true)
            }
    }
}
#endif

#if os(iOS) || os(macOS) || os(visionOS)
/// Shows and hides the search as the attribute says. What the user does shows at once, and the page hears about it.
struct SearchPresentation<Field: View>: View {
    let attribute: NodeAttributeReference<Bool>
    let node: FyreNode
    let session: FyreTabSession
    let isFrozen: Bool
    @ViewBuilder let field: (Binding<Bool>) -> Field

    /// What the user has done, until the page asks for something else.
    @State private var chosen: Bool?

    private var isPresented: Binding<Bool> {
        Binding(
            get: { !isFrozen && (chosen ?? attribute.value(on: node)) },
            set: { newValue in
                let requested = attribute.value(on: node)
                guard newValue != chosen ?? requested,
                      !session.drops(newValue ? "change" : "dismiss", of: node, if: isFrozen) else { return }
                chosen = newValue
                attribute.report(
                    newValue, insteadOf: requested, to: node, in: session,
                    as: newValue ? "change" : "dismiss", isFromUser: true
                )
            }
        )
    }

    var body: some View {
        field(isPresented)
            .onEveryChange(of: attribute.value(on: node)) { chosen = nil }
            .onEveryChange(of: node.instanceID) { chosen = nil }
    }
}
#endif

/// The attribute that says which part of the search text is selected, and the element with `searchSelection`.
struct SearchSelectionSource {
    let node: FyreNode
    let attribute: NodeAttributeReference<[Int]>
}

extension EnvironmentValues {
    @Entry var searchSelection: SearchSelectionSource?
}

#if os(iOS) || os(macOS) || os(visionOS)
/// Selects what the attribute says, and tells the page what else the user selects.
@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct SearchSelectionField: ViewModifier {
    let source: SearchSelectionSource
    let session: FyreTabSession
    let isFrozen: Bool
    /// What the field shows. It is asked for late, so that a new text of the same update counts.
    let text: @MainActor () -> String
    let hasTyped: @MainActor (String) -> Bool

    @State private var selection: TextSelection?
    /// The positions that the field and the page last agreed on.
    @State private var known: [Int]?
    /// What the user has selected since entering the field. The page's answer to an older one changes nothing.
    @State private var picked: Set<[Int]> = []
    /// The value of the attribute that has been shown.
    @State private var shownValue: String?
    /// The text that the positions in `known` belong to.
    @State private var knownText: String?

    private var pageValue: String? {
        source.attribute.text(on: source.node)
    }

    func body(content: Content) -> some View {
        content
            .searchSelection($selection)
            .onEveryChange(of: pageValue, initial: true) {
                Task { showPageSelection() }
            }
            .onEveryChange(of: selection) { report(writtenPositions) }
            #if os(macOS)
            .background {
                SidebarSearchReader {
                    report(KeyboardFocus.selection(in: text(), of: session).map { [$0.lowerBound, $0.upperBound] })
                }
            }
            #endif
    }

    /// What SwiftUI says is selected.
    private var writtenPositions: [Int]? {
        let range: Range<String.Index>? = switch selection?.indices {
        case .selection(let selected): selected
        case .multiSelection(let selected): selected.ranges.first
        case nil: nil
        @unknown default: nil
        }
        let text = text()
        return range.map { [$0.lowerBound, $0.upperBound].map { min($0, text.endIndex).utf16Offset(in: text) } }
    }

    private func showPageSelection() {
        shownValue = pageValue
        guard let data = pageValue?.data(using: .utf8),
              let positions = try? JSONDecoder().decode([Int].self, from: data),
              positions.count == 2, positions[0] >= 0, positions[0] <= positions[1] else {
            return
        }
        if !KeyboardFocus.isInSearchField(of: session) {
            picked = []
        } else if picked.contains(positions) || KeyboardFocus.isComposing(in: session) {
            return
        }
        let text = text()
        let clamped = positions.map { min($0, text.utf16.count) }
        known = clamped
        knownText = text
        selection = TextSelection(clamped[0]..<clamped[1], in: text)
        #if os(macOS)
        let range = NSRange(location: clamped[0], length: clamped[1] - clamped[0])
        KeyboardFocus.selectInSearchField(range, of: text, in: session)
        #endif
    }

    private func report(_ positions: [Int]?) {
        // Outside the field, nothing that changes the selection comes from the user. A new selection of the page
        // may still be on its way: what a new text of the same update does to the old one does not count.
        guard KeyboardFocus.isInSearchField(of: session), pageValue == shownValue, let positions, positions != known,
              !session.drops("change", of: source.node, if: isFrozen) else {
            return
        }
        let text = text()
        // A new text of the page moves the cursor to its end. That is not the doing of the user.
        let isAtEnd = positions == [text.utf16.count, text.utf16.count]
        let isFromUser = !isAtEnd || text == knownText || hasTyped(text)
        known = positions
        knownText = text
        if isFromUser {
            picked.insert(positions)
        }
        session.dispatchCustomEvent(
            source.node.id,
            name: "change",
            detailJSON: NodeAttributeReference<[Int]>.encodeRawJSONEventDetail(
                attribute: source.attribute.attributeName, rawJSON: "[\(positions[0]),\(positions[1])]"
            ),
            isFromUser: isFromUser
        )
    }
}
#endif

#if os(macOS)
/// Hears when the user selects something in the search field above the content of a sidebar. For that field, SwiftUI
/// never writes the binding of `searchSelection`.
private struct SidebarSearchReader: NSViewRepresentable {
    let onSelect: @MainActor () -> Void

    final class ReaderView: NSView {
        var onSelect: (@MainActor () -> Void)?

        @objc func selectionChanged(_ notification: Notification) {
            // Other fields can show the same text, in the toolbar or in another window.
            let column = sequence(first: self as NSView, next: \.superview).first { $0.superview is NSSplitView }
            guard let column, let editor = notification.object as? NSTextView,
                  let field = editor.delegate as? NSSearchField, field.isDescendant(of: column) else { return }
            // AppKit says it before SwiftUI knows the text that the selection belongs to.
            Task { onSelect?() }
        }
    }

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        NotificationCenter.default.addObserver(
            view,
            selector: #selector(ReaderView.selectionChanged),
            name: NSTextView.didChangeSelectionNotification,
            object: nil
        )
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.onSelect = onSelect
    }
}
#endif

/// What the user has typed since entering a search field.
/// An attribute has no edit numbers, so a text that was typed before counts as the answer to an older edit.
private struct SearchDraft {
    /// What the field shows.
    private(set) var text: String?
    private var typedTexts: Set<String> = []

    init(text: String? = nil) {
        self.text = text
    }

    func hasTyped(_ text: String) -> Bool {
        typedTexts.contains(text)
    }

    mutating func type(_ newText: String) {
        text = newText
        typedTexts.insert(newText)
    }

    mutating func pageChanged(to pageText: String, isTyping: Bool) {
        if !isTyping {
            self = SearchDraft(text: pageText)
        } else if !typedTexts.contains(pageText) {
            text = pageText
        }
    }
}
