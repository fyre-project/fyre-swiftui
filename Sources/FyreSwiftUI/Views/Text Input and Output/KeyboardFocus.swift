//
//  KeyboardFocus.swift
//  FyreSwiftUI
//

import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS) || os(visionOS)
import UIKit
#endif

/// What the user is typing into on a page. Another window can show the same page, so only the one of the tab counts.
@MainActor
enum KeyboardFocus {
    /// Whether the user is composing a word with an input method (IME).
    static func isComposing(in session: FyreTabSession?) -> Bool {
        #if os(macOS)
        textInput(in: session)?.hasMarkedText() == true
        #elseif os(iOS) || os(visionOS)
        textInput(in: session)?.markedTextRange != nil
        #else
        false
        #endif
    }

    /// What is selected in the control that the user is typing into, if it shows `text`. The positions count in UTF-16.
    static func selection(in text: String, of session: FyreTabSession?) -> Range<Int>? {
        #if os(macOS)
        guard let editor = textInput(in: session), editor.string == text else { return nil }
        return Range(editor.selectedRange())
        #elseif os(iOS) || os(visionOS)
        guard let input = textInput(in: session), let selected = input.selectedTextRange,
              let all = input.textRange(from: input.beginningOfDocument, to: input.endOfDocument),
              input.text(in: all) == text else { return nil }
        let start = input.offset(from: input.beginningOfDocument, to: selected.start)
        return start..<start + input.offset(from: selected.start, to: selected.end)
        #else
        return nil
        #endif
    }

    /// Whether the control that has just got the focus selects what the system does by itself: a field on a Mac selects its
    /// whole text, and one elsewhere puts the cursor at the end. A text editor keeps what was selected in it.
    static func isSelectionOfSystem(in session: FyreTabSession?) -> Bool {
        #if os(macOS)
        guard let editor = textInput(in: session), editor.isFieldEditor else { return false }
        return editor.selectedRange() == NSRange(location: 0, length: editor.string.utf16.count)
        #elseif os(iOS) || os(visionOS)
        guard let field = textInput(in: session) as? UITextField, let selected = field.selectedTextRange else { return false }
        return selected.isEmpty && field.compare(selected.end, to: field.endOfDocument) == .orderedSame
        #else
        return false
        #endif
    }

    /// Whether an alert closes now, or anything else in front of the page, such as a sheet or the photo library.
    static func isAlertClosing(in session: FyreTabSession?) -> Bool {
        #if os(iOS) || os(visionOS)
        var controller = session?.window?.rootViewController
        while let next = controller?.presentedViewController { controller = next }
        return controller?.isBeingDismissed == true
        #else
        return false
        #endif
    }

    /// Moves the focus because the page wants it.
    ///
    /// On macOS 15, SwiftUI only finds a control that the window knows. In a popover, the window has looked for them before a
    /// `FyreView` shows its page. So the client asks it to look again.
    static func move<Value: Hashable>(_ focus: FocusState<Value>.Binding, to value: Value, in session: FyreTabSession?) {
        #if os(macOS)
        if #unavailable(macOS 26) { session?.keyboard.findControls() }
        #endif
        focus.wrappedValue = value
    }

    /// Moves the focus to where the page wants it when a control has just appeared. `willMove` comes right before.
    static func moveToNewControl<Value: Hashable & Sendable>(
        _ focus: FocusState<Value>.Binding,
        to goal: @escaping @autoclosure () -> Value,
        in session: FyreTabSession?,
        willMove: @escaping (Value) -> Void = { _ in }
    ) {
        @MainActor func move() {
            let value = goal()
            guard focus.wrappedValue != value else { return }
            willMove(value)
            Self.move(focus, to: value, in: session)
        }
        #if os(macOS)
        // On macOS 15, the control is not in its window yet, and a popover only takes the focus one turn of the main thread later.
        if #unavailable(macOS 26), focus.wrappedValue != goal() {
            Task { move() }
            return
        }
        #endif
        move()
    }

    #if !os(tvOS) && !os(watchOS)
    /// Whether the user is in a search field.
    static func isInSearchField(of session: FyreTabSession) -> Bool {
        #if os(macOS)
        textInput(in: session)?.delegate is NSSearchField
        #else
        textInput(in: session) is UISearchTextField
        #endif
    }

    /// The field with the keyboard stays, but its text comes from another page now. So the word that an input method composes ends, and
    /// nothing is selected any more.
    static func endWord(in session: FyreTabSession) {
        guard let input = textInput(in: session) else { return }
        #if os(macOS)
        input.inputContext?.discardMarkedText()
        if input.hasMarkedText() { input.unmarkText() }
        input.setSelectedRange(NSRange(location: NSMaxRange(input.selectedRange()), length: 0))
        #else
        if input.markedTextRange != nil {
            input.setMarkedText("", selectedRange: NSRange())
            input.unmarkText()
        }
        if let end = input.selectedTextRange?.end { input.selectedTextRange = input.textRange(from: end, to: end) }
        #endif
    }

    /// After this, "undo" brings nothing back that the user has typed. For the system, the text of the new page is an edit, too, so that has
    /// to be in the field already.
    static func forgetEdits(in session: FyreTabSession) {
        #if os(macOS)
        _ = session.layOut()
        let input = textInput(in: session)
        input?.breakUndoCoalescing()
        #else
        let input = textInput(in: session) as? UIResponder
        #endif
        // A field has an undo manager of its own, and not that of the window.
        input?.undoManager?.removeAllActions()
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
    /// Selects part of the search field that has the focus, if it shows `text`. SwiftUI on macOS keeps a new
    /// `searchSelection` to itself until something else updates the field.
    static func selectInSearchField(_ range: NSRange, of text: String, in session: FyreTabSession) {
        guard isInSearchField(of: session), let editor = textInput(in: session), editor.string == text else { return }
        editor.setSelectedRange(range)
    }

    /// The text that has the focus. Each window remembers its own, also while another one has the keyboard.
    static func textInput(in session: FyreTabSession?) -> NSTextView? {
        let editors = NSApplication.shared.windows
            .compactMap { $0.firstResponder as? NSTextView }
            .filter { isPart($0, of: session?.window) }
        return editors.first { $0.window?.isKeyWindow == true } ?? editors.first
    }

    /// Presses the button with `keyboardShortcut(.defaultAction)` in the window of the text that has the focus. Returns false
    /// if there is none, or if it is disabled.
    static func pressDefaultButton(in session: FyreTabSession) -> Bool {
        // The place of the Return key.
        textInput(in: session)?.window.map { pressButton(for: "\r", keyCode: 36, in: $0) } ?? false
    }

    /// Presses the button of a window that listens to a key. Returns false if there is none, or if it is disabled.
    static func pressButton(for character: String, keyCode: UInt16, in window: NSWindow) -> Bool {
        guard let key = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: character,
            charactersIgnoringModifiers: character,
            isARepeat: false,
            keyCode: keyCode
        ) else { return false }
        return window.performKeyEquivalent(with: key)
    }

    /// The window that a text belongs to. In full screen, the toolbar of a window has another one.
    static func window(of editor: NSTextView, in session: FyreTabSession?) -> NSWindow? {
        guard let window = session?.window, isInToolbar(editor, of: window) else { return editor.window }
        return window
    }

    /// Sheets and popovers of a page have windows of their own, and in full screen the toolbar has one, too.
    private static func isPart(_ editor: NSTextView, of window: NSWindow?) -> Bool {
        guard let window, let own = editor.window else { return true }
        return sequence(first: own, next: { $0.sheetParent ?? $0.parent }).contains(window) || isInToolbar(editor, of: window)
    }

    private static func isInToolbar(_ editor: NSTextView, of window: NSWindow) -> Bool {
        (window.toolbar?.items ?? []).contains { item in
            let view = (item as? NSSearchToolbarItem)?.searchField ?? item.view
            return view.map(editor.isDescendant) == true
        }
    }
    #elseif os(iOS) || os(visionOS)
    /// The control that has the focus, if it takes text.
    static func textInput(in session: FyreTabSession?) -> (any UITextInput)? {
        guard let view = UIResponder.current as? UIView else { return nil }
        if let scene = session?.window?.windowScene, view.window?.windowScene !== scene { return nil }
        return view as? any UITextInput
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
