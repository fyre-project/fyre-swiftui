import SwiftUI
import FyreBridge

/// Gives a search field the text of an attribute. What the user types shows at once, and the page hears about it.
struct SearchText<Field: View>: View {
    let attribute: NodeAttributeReference<String>
    let node: FyreNode
    let session: FyreTabSession
    let isFrozen: Bool
    @ViewBuilder let field: (Binding<String>) -> Field

    @State private var draft = SearchDraft()
    /// Whether the page has a new text that waits until the user has finished a word.
    @State private var hasWaitingText = false

    private var isTyping: Bool {
        #if os(tvOS) || os(watchOS)
        // SwiftUI does not tell when the user leaves the field. So this ends when the page has the newest text.
        draft.text != nil && draft.text != pageText
        #else
        KeyboardFocus.isInSearchField
        #endif
    }

    private var pageText: String {
        node.attributeValue(for: attribute.attributeName) ?? ""
    }

    private var text: Binding<String> {
        Binding(
            get: { draft.text ?? pageText },
            set: { newValue in
                guard !isFrozen, newValue != draft.text ?? pageText else { return }
                draft.type(newValue)
                attribute.sendInput(newValue, node: node, session: session)
            }
        )
    }

    var body: some View {
        field(text)
            .onChange(of: pageText, initial: true) { showPageText() }
            .task(id: hasWaitingText) {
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

    private func showPageText() {
        hasWaitingText = isTyping && KeyboardFocus.isComposing
        if !hasWaitingText {
            draft.pageChanged(to: pageText, isTyping: isTyping)
        }
    }
}

extension View {
    /// Tells the page when the user closes the search field. Use it on the view that `searchable` is added to.
    @MainActor
    func reportingSearchEnd(to session: FyreTabSession, of node: FyreNode, isFrozen: Bool) -> some View {
        #if os(tvOS) || os(watchOS)
        self
        #else
        background(SearchCloser(node: node, session: session, isFrozen: isFrozen))
        #endif
    }
}

#if !os(tvOS) && !os(watchOS)
/// Only a view inside the searched one can see whether the user searches.
private struct SearchCloser: View {
    let node: FyreNode
    let session: FyreTabSession
    let isFrozen: Bool

    @Environment(\.isSearching) private var isSearching

    var body: some View {
        SwiftUI.Color.clear
            .onChange(of: isSearching) { wasSearching, isSearching in
                guard !isFrozen, wasSearching, !isSearching else { return }
                session.dispatchCustomEvent(node.id, name: "dismiss", detailJSON: "{}", isFromUser: true)
            }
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
