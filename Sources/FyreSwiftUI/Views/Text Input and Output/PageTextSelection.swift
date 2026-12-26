//
//  PageTextSelection.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

/// What is selected in a text control. All positions count in UTF-16.
///
/// The control only updates when the page selects something. When the user moves the cursor, an update would disturb
/// typing, as in ``SteadyTextControl``. So SwiftUI writes into a box that no view watches.
@MainActor
struct PageTextSelection: DynamicProperty {
    private final class Box {
        /// A `TextSelection`, or the `AttributedTextSelection` of a rich text editor.
        var selection: Any?
        /// Whether `selection` comes from the page or from the client, and not from SwiftUI.
        var isFromPage = false
        /// Whether the page has selected something that the control does not have yet.
        var isWaiting = false
        var isReporting = false
    }

    @State private var box = Box()
    /// Changes when the control has to show another selection.
    @State private(set) var revision = 0

    /// Takes over what the page has selected, now that the control has the text of the page. `oldText` is the one that it
    /// had before. `makeSelection` makes a selection of SwiftUI out of positions in the new text.
    func pageChanged(
        _ node: FyreNode, from oldText: String, isFocused: Bool, makeSelection: (Range<Int>) -> Any?
    ) {
        guard node.hasNewSelection || node.typedText != oldText else { return }
        node.hasNewSelection = false
        // A field selects everything when it gets the focus. Before version 26, SwiftUI then forgets what the page has selected.
        if !isFocused, node.selectedPositions != nil { node.isWaitingForFocus = true }
        // A new text puts the cursor at its end. Without the focus, SwiftUI has to select everything on the Tab key.
        let end = node.typedText.utf16.count
        show((node.selectedPositions ?? (isFocused ? end..<end : nil)).flatMap(makeSelection))
    }

    /// Lets the control select something that the user has not selected.
    func show(_ selection: Any?) {
        prepare(selection)
        revision += 1
    }

    /// The same for a control that is just built with a new text.
    func prepare(_ selection: Any?) {
        box.selection = selection
        box.isFromPage = true
        box.isWaiting = true
    }

    /// Forgets a selection in a text that the control does not have any more.
    func reset() { box.selection = nil }

    /// What the user has selected in a control that shows `text`, if that is not what the page knows.
    static func newSelection(
        in text: String, known: Range<Int>?, of node: FyreNode, session: FyreTabSession?
    ) -> Range<Int>? {
        let end = text.utf16.count
        guard session?.pendingFocusNodeID == node.id, !node.hasNewSelection, !node.isWaitingForFocus,
              !KeyboardFocus.isComposing(in: session),
              let selected = KeyboardFocus.selection(in: text, of: session), selected != known ?? end..<end else { return nil }
        return selected
    }

    /// Calls `report` in a moment. SwiftUI writes a selection before the text that it belongs to. When the user taps into a text,
    /// it also writes the selection before it says that the control has the focus.
    func reportSoon(_ report: @escaping @MainActor () -> Void) {
        guard !box.isReporting else { return }
        box.isReporting = true
        Task {
            box.isReporting = false
            if !box.isWaiting { report() }
        }
    }

    /// Gives the control its selection when it updates. When SwiftUI has written another one, `report` gets called.
    ///
    /// With a new font or color, SwiftUI selects again what the control was built with, also if the user has moved the cursor since.
    /// So the control only gets what the page has selected, and is built once more without it as soon as the user selects something
    /// else. A rich text editor `needsSelection`, because SwiftUI has no empty one for it. It keeps the cursor by itself.
    func binding<Selection>(
        _ type: Selection.Type, needsSelection: Bool = false, report: @escaping @MainActor () -> Void
    ) -> Binding<Selection?> {
        box.isWaiting = false
        return Binding(
            get: {
                box.isFromPage || needsSelection ? box.selection as? Selection : nil
            },
            set: { newValue in
                guard !box.isWaiting else { return }
                if box.isFromPage, !needsSelection { Task { revision += 1 } }
                box.selection = newValue
                box.isFromPage = false
                reportSoon(report)
            }
        )
    }
}

extension FyreNode {
    /// Selects what the page knows, now that this text control has the focus. If the user has clicked somewhere to give it the
    /// focus, that counts.
    func bringBackSelection(in session: FyreTabSession?) {
        // When an alert closes, nobody has clicked. The system gives the focus back by itself.
        guard isWaitingForFocus || KeyboardFocus.isAlertClosing(in: session) else { return }
        isWaitingForFocus = false
        guard KeyboardFocus.isSelectionOfSystem(in: session) else { return }
        hasNewSelection = true
        bumpServerControlSyncRevision()
    }
}

#if os(iOS) || os(macOS) || os(visionOS)
extension TextSelection {
    /// Selects these positions. They count in UTF-16, and one behind the end is the end.
    init(_ positions: Range<Int>, in text: String) {
        // SwiftUI 27 takes many positions behind an emoji or an accent for the end of the text, unless the text counts in
        // UTF-16 like this one.
        let text = NSString(characters: Array(text.utf16), length: text.utf16.count) as String
        let positions = positions.clamped(to: 0..<text.utf16.count)
        let start = String.Index(utf16Offset: positions.lowerBound, in: text)
        let end = String.Index(utf16Offset: positions.upperBound, in: text)
        self = start == end ? TextSelection(insertionPoint: start) : TextSelection(range: start..<end)
    }
}
#endif
