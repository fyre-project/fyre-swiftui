//
//  KeyboardFocus.swift
//  FyreSwiftUI
//

#if os(macOS)
import AppKit
#elseif os(iOS) || os(visionOS)
import UIKit
#endif

/// What the user is typing into.
@MainActor
enum KeyboardFocus {
    /// Whether the user is composing a word with an input method (IME).
    static var isComposing: Bool {
        #if os(macOS)
        editors.contains { $0.hasMarkedText() }
        #elseif os(iOS) || os(visionOS)
        textInput?.markedTextRange != nil
        #else
        false
        #endif
    }

    /// What is selected in the control that the user is typing into, if it shows `text`. The positions count in UTF-16.
    static func selection(in text: String) -> Range<Int>? {
        #if os(macOS)
        let editors = editors.filter { $0.string == text }
        return (editors.first { $0.window?.isKeyWindow == true } ?? editors.first).flatMap { Range($0.selectedRange()) }
        #elseif os(iOS) || os(visionOS)
        guard let input = textInput, let selected = input.selectedTextRange,
              let all = input.textRange(from: input.beginningOfDocument, to: input.endOfDocument),
              input.text(in: all) == text else { return nil }
        let start = input.offset(from: input.beginningOfDocument, to: selected.start)
        return start..<start + input.offset(from: selected.start, to: selected.end)
        #else
        return nil
        #endif
    }

    #if !os(tvOS) && !os(watchOS)
    /// Whether the user is in a search field.
    static var isInSearchField: Bool {
        #if os(macOS)
        editors.contains { $0.delegate is NSSearchField }
        #else
        UIResponder.current is UISearchTextField
        #endif
    }

    /// Comes when the user leaves a text field. On a Mac, Return sends it too, and the user stays.
    static var didLeaveField: Notification.Name {
        #if os(macOS)
        NSControl.textDidEndEditingNotification
        #else
        UITextField.textDidEndEditingNotification
        #endif
    }
    #endif

    #if os(macOS)
    /// Selects part of the search field that has the focus and shows `text`. SwiftUI on macOS keeps a new
    /// `searchSelection` to itself until something else updates the field.
    static func selectInSearchField(_ range: NSRange, of text: String) {
        editors.first { $0.delegate is NSSearchField && $0.string == text }?.setSelectedRange(range)
    }

    /// The text that has the focus in each window.
    private static var editors: [NSTextView] {
        NSApplication.shared.windows.compactMap { $0.firstResponder as? NSTextView }
    }
    #elseif os(iOS) || os(visionOS)
    /// The control that the user is typing into.
    static var textInput: (any UITextInput)? { UIResponder.current as? any UITextInput }
    #endif
}

#if os(iOS) || os(visionOS)
private extension UIResponder {
    private static weak var found: UIResponder?

    /// UIKit does not tell which view has the focus, but it sends an action without a target there.
    static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(fyreReportFocus), to: nil, from: nil, for: nil)
        return found
    }

    @objc func fyreReportFocus() {
        UIResponder.found = self
    }
}
#endif
