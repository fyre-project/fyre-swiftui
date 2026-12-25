import SwiftUI
import Testing
#if os(macOS)
import AppKit

/// What a user does with the controls that the system draws. Each one gets the change as from the user.
extension HostedWindow {
    /// One of the controls of this type, from top to bottom.
    private func control<Control: NSView>(
        _ type: Control.Type, _ index: Int = 0, where isMeant: (Control) -> Bool = { _ in true }
    ) -> Control? {
        layout()
        var found: [Control] = []
        var views: [NSView] = [hosting]
        while let view = views.popLast() {
            if let control = view as? Control, isMeant(control) { found.append(control) }
            views += view.subviews
        }
        found.sort { $0.convert($0.bounds, to: hosting).minY < $1.convert($1.bounds, to: hosting).minY }
        if found.indices.contains(index) { return found[index] }
        Issue.record("There are only \(found.count) \(type)")
        return nil
    }

    private func use<Control: NSControl>(_ type: Control.Type, _ index: Int = 0, change: (Control) -> Void) {
        guard let control = control(type, index) else { return }
        change(control)
        control.sendAction(control.action, to: control.target)
    }

    /// A `TextField` or a `SecureField`.
    private func field(_ index: Int) -> NSTextField? { control(NSTextField.self, index) { $0.isEditable } }

    private var editor: NSTextView? { control(NSTextView.self) { !$0.isFieldEditor } }

    public func text(in index: Int) -> String { field(index)?.stringValue ?? "" }
    public var textInEditor: String { editor?.string ?? "" }

    /// Replaces the text of a `TextField` or a `SecureField`.
    public func write(_ text: String, in index: Int) { write(text, in: field(index)) }
    public func writeInEditor(_ text: String) { write(text, in: editor) }

    private func write(_ text: String, in control: NSView?) {
        window.makeFirstResponder(control)
        guard let editor = window.firstResponder as? NSTextView else { return }
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        window.makeFirstResponder(nil)
        layout()
    }

    /// Presses the Return key in a `TextField` or a `SecureField`.
    public func pressReturn(in index: Int) {
        window.makeFirstResponder(field(index))
        press(.return)
    }

    /// Clicks into a `TextField` or a `SecureField`.
    public func focus(in index: Int) { window.makeFirstResponder(field(index)) }

    /// SwiftUI draws a `Toggle` and a `Slider` itself. VoiceOver can use them.
    public func switchToggle() { #expect(accessibilityElement("AXCheckBox")?.press() == true) }

    public func slide(by steps: Int) {
        let slider = accessibilityElement("AXSlider")
        for _ in 0..<steps { #expect(slider?.increment() == true) }
    }

    private func accessibilityElement(_ role: String) -> AccessibilityElement? {
        accessibilityElements.flatMap(\.all).first { $0.role == role }
    }

    /// Chooses a part of a segmented `Picker`.
    public func choose(_ index: Int) { use(NSSegmentedControl.self) { $0.selectedSegment = index } }
    public func step(to value: Double) { use(NSStepper.self) { $0.doubleValue = value } }
    public func pick(_ date: Date, in index: Int) { use(NSDatePicker.self, index) { $0.dateValue = date } }
    public func pick(_ color: CGColor) { use(NSColorWell.self) { $0.color = NSColor(cgColor: color) ?? .black } }
    public func selectRow(_ index: Int) { control(NSTableView.self)?.selectRowIndexes([index], byExtendingSelection: false) }
}
#elseif canImport(UIKit) && !os(watchOS)
import UIKit

/// What a user does with the controls that the system draws. Each one gets the change as from the user.
extension HostedWindow {
    /// One of the controls of this type, from top to bottom.
    private func control<Control: UIView>(_ type: Control.Type, _ index: Int = 0) -> Control? {
        layout()
        var found: [Control] = []
        var views: [UIView] = [hosting.view]
        while let view = views.popLast() {
            if let control = view as? Control { found.append(control) }
            views += view.subviews
        }
        found.sort { $0.convert($0.bounds, to: window).minY < $1.convert($1.bounds, to: window).minY }
        if found.indices.contains(index) { return found[index] }
        Issue.record("There are only \(found.count) \(type)")
        return nil
    }

    private func use<Control: UIControl>(_ type: Control.Type, _ index: Int = 0, change: (Control) -> Void) {
        guard let control = control(type, index) else { return }
        change(control)
        control.sendActions(for: .valueChanged)
    }

    /// What a `TextField` or a `SecureField` shows.
    public func text(in index: Int) -> String { control(UITextField.self, index)?.text ?? "" }

    /// Replaces the text of a `TextField` or a `SecureField`.
    public func write(_ text: String, in index: Int) {
        guard let field = control(UITextField.self, index) else { return }
        #if os(tvOS)
        // The user writes on another screen, which gives the text to the field.
        field.text = text
        field.sendActions(for: .editingChanged)
        field.sendActions(for: .editingDidEnd)
        #else
        field.becomeFirstResponder()
        field.selectAll(nil)
        field.insertText(text)
        field.resignFirstResponder()
        #endif
        layout()
    }

    /// Presses the Return key of the on-screen keyboard in a `TextField` or a `SecureField`.
    public func pressReturn(in index: Int) {
        guard let field = control(UITextField.self, index) else { return }
        field.becomeFirstResponder()
        if field.delegate?.textFieldShouldReturn?(field) != false { field.sendActions(for: .editingDidEndOnExit) }
        field.resignFirstResponder()
    }

    /// Taps into a `TextField` or a `SecureField`.
    public func focus(in index: Int) { control(UITextField.self, index)?.becomeFirstResponder() }

    /// Whether a `TextField` or a `SecureField` has the focus of a remote.
    public func isFocused(in index: Int) -> Bool { control(UITextField.self, index)?.isFocused ?? false }

    /// Where the first control of this type is, in the window.
    public func frame<Control: UIView>(of type: Control.Type) -> CGRect? {
        control(type).map { $0.convert($0.bounds, to: window) }
    }

    /// Whether a tap in the middle of the first control of this type reaches it.
    public func reaches<Control: UIView>(_ type: Control.Type) -> Bool {
        guard let control = control(type) else { return false }
        let middle = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: window)
        return window.hitTest(middle, with: nil)?.isDescendant(of: control) == true
    }

    /// Chooses a part of a segmented `Picker`.
    public func choose(_ index: Int) { use(UISegmentedControl.self) { $0.selectedSegmentIndex = index } }

    #if os(iOS) || os(visionOS)
    public var textInEditor: String { control(UITextView.self)?.text ?? "" }

    public func writeInEditor(_ text: String) {
        guard let editor = control(UITextView.self) else { return }
        editor.becomeFirstResponder()
        editor.selectAll(nil)
        editor.insertText(text)
        editor.resignFirstResponder()
        layout()
    }

    public func switchToggle() { use(UISwitch.self) { $0.setOn(!$0.isOn, animated: false) } }
    public func slide(by steps: Int) { use(UISlider.self) { $0.value += Float(steps) } }
    public func step(to value: Double) { use(UIStepper.self) { $0.value = value } }
    public func pick(_ date: Date, in index: Int) { use(UIDatePicker.self, index) { $0.date = date } }
    public func pick(_ color: CGColor) { use(UIColorWell.self) { $0.selectedColor = UIColor(cgColor: color) } }

    /// Adds the last day that a `MultiDatePicker` offers.
    public func pickLastDay() {
        guard let calendar = control(UICalendarView.self),
              let selection = calendar.selectionBehavior as? UICalendarSelectionMultiDate else { return }
        let end = calendar.availableDateRange.end
        let days = (0...2).map { calendar.calendar.date(byAdding: .day, value: -$0, to: end) ?? end }.map {
            calendar.calendar.dateComponents([.calendar, .era, .year, .month, .day], from: $0)
        }
        let last = days.first { selection.delegate?.multiDateSelection?(selection, canSelectDate: $0) != false }
        guard let last else { return }
        selection.setSelectedDates(selection.selectedDates + [last], animated: false)
        selection.delegate?.multiDateSelection(selection, didSelectDate: last)
    }

    public func selectRow(_ index: Int) {
        guard let list = control(UICollectionView.self) else { return }
        let path = IndexPath(item: index, section: 0)
        list.selectItem(at: path, animated: false, scrollPosition: [])
        list.delegate?.collectionView?(list, didSelectItemAt: path)
    }
    #endif
}
#endif
