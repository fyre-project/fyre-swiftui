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
        (UIResponder.current as? any UITextInput)?.markedTextRange != nil
        #else
        false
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
