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

    /// How far the scroll view of the page is from its end. Below 0, there is something further down.
    public var placeFromEnd: Int? {
        layout()
        var views: [NSView] = [hosting]
        while let view = views.popLast() {
            if let view = view as? NSScrollView, let content = view.documentView, content.frame.height > view.frame.height {
                return Int((view.documentVisibleRect.maxY - content.frame.height).rounded())
            }
            views += view.subviews
        }
        return nil
    }

    /// A `TextField` or a `SecureField`.
    private func field(_ index: Int) -> NSTextField? { control(NSTextField.self, index) { $0.isEditable } }

    private var editor: NSTextView? { control(NSTextView.self) { !$0.isFieldEditor } }

    public func text(in index: Int) -> String { field(index)?.stringValue ?? "" }
    public var textInEditor: String { editor?.string ?? "" }

    /// Replaces the text of a `TextField` or a `SecureField`.
    public func write(_ text: String, in index: Int, andStay stays: Bool = false) { write(text, in: field(index), andStay: stays) }
    public func writeInEditor(_ text: String) { write(text, in: editor, andStay: false) }

    /// Replaces the text of the search in the toolbar.
    public func writeInSearch(_ text: String) {
        var views = [window.contentView?.superview].compactMap(\.self)
        while let view = views.last, !(view is NSSearchField) {
            views.removeLast()
            views += view.subviews
        }
        write(text, in: views.last, andStay: false)
    }

    private func write(_ text: String, in control: NSView?, andStay stays: Bool) {
        window.makeFirstResponder(control)
        guard let editor = window.firstResponder as? NSTextView else { return }
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        if !stays { window.makeFirstResponder(nil) }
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
    public func switchToggle() async { #expect(accessibilityElement("AXCheckBox")?.press() == true) }

    /// Moves the thumb of a `Slider` from its lowest value to one of `count` steps.
    public func slide(to step: Int, of count: Int) async {
        let slider = accessibilityElement("AXSlider")
        #expect(slider != nil)
        for _ in 0..<step { slider?.increment() }
    }

    private func accessibilityElement(_ role: String) -> AccessibilityElement? {
        accessibilityElements.flatMap(\.all).first { $0.role == role }
    }

    /// Chooses a part of a segmented `Picker`.
    public func choose(_ index: Int) { use(NSSegmentedControl.self) { $0.selectedSegment = index } }
    public func step(to value: Double) async { use(NSStepper.self) { $0.doubleValue = value } }
    public func pick(_ date: Date, in index: Int) { use(NSDatePicker.self, index) { $0.dateValue = date } }
    public func pick(_ color: CGColor) { use(NSColorWell.self) { $0.color = NSColor(cgColor: color) ?? .black } }
    public func selectRow(_ index: Int) { control(NSTableView.self)?.selectRowIndexes([index], byExtendingSelection: false) }
}
#elseif canImport(UIKit) && !os(watchOS)
import UIKit

/// What a user does with the controls that the system draws. Each one gets the change as from the user.
extension HostedWindow {
    /// One of the controls of this type, from top to bottom.
    private func control<Control: UIView>(
        _ type: Control.Type, _ index: Int = 0, where isMeant: (Control) -> Bool = { _ in true }
    ) -> Control? {
        let found = controls(type, where: isMeant)
        if found.indices.contains(index) { return found[index] }
        Issue.record("There are only \(found.count) \(type)")
        return nil
    }

    /// All controls of this type, from top to bottom.
    private func controls<Control: UIView>(_ type: Control.Type, where isMeant: (Control) -> Bool = { _ in true }) -> [Control] {
        layout()
        var found: [Control] = []
        var views: [UIView] = [hosting.view]
        while let view = views.popLast() {
            if let control = view as? Control, isMeant(control) { found.append(control) }
            views += view.subviews
        }
        return found.sorted { $0.convert($0.bounds, to: window).minY < $1.convert($1.bounds, to: window).minY }
    }

    private var longPage: UIScrollView? { controls(UIScrollView.self) { $0.contentSize.height > $0.bounds.height }.first }

    /// How far the scroll view of the page is from its end. Below 0, there is something further down.
    public var placeFromEnd: Int? {
        longPage.map { Int(($0.contentOffset.y + $0.bounds.height - $0.adjustedContentInset.bottom - $0.contentSize.height).rounded()) }
    }

    #if !os(tvOS)
    /// Moves the page with a finger, and keeps it on the page if `andHold` says so. These are the calls that UIKit makes then.
    public func drag(by distances: [CGFloat], andHold: Bool = false) {
        guard let view = longPage else { return }
        view.delegate?.scrollViewWillBeginDragging?(view)
        for distance in distances { view.contentOffset.y -= distance }
        if !andHold { letGo() }
    }

    /// Takes the finger away again.
    public func letGo() {
        guard let view = longPage else { return }
        var end = view.contentOffset
        view.delegate?.scrollViewWillEndDragging?(view, withVelocity: .zero, targetContentOffset: &end)
        view.delegate?.scrollViewDidEndDragging?(view, willDecelerate: false)
    }
    #endif

    private func use<Control: UIControl>(_ type: Control.Type, _ index: Int = 0, change: (Control) -> Void) {
        guard let control = control(type, index) else { return }
        change(control)
        control.sendActions(for: .valueChanged)
    }

    #if !os(tvOS)
    private var spinner: UIRefreshControl? { control(UIScrollView.self) { $0.refreshControl != nil }?.refreshControl }

    /// Pulls a list down so far that it loads again, and lets go.
    public func pullDown() {
        spinner?.beginRefreshing()
        spinner?.sendActions(for: .valueChanged)
    }

    /// Whether the list that the user has pulled down still has its spinner.
    public var isRefreshing: Bool { spinner?.isRefreshing ?? false }

    #endif
    /// What a `TextField` or a `SecureField` shows.
    public func text(in index: Int) -> String { control(UITextField.self, index)?.text ?? "" }

    /// Replaces the text of a `TextField` or a `SecureField`.
    public func write(_ text: String, in index: Int, andStay stays: Bool = false) {
        if let field = control(UITextField.self, index) { write(text, in: field, andStay: stays) }
    }

    public func write(_ text: String, in field: UITextField, andStay stays: Bool = false) {
        #if os(tvOS)
        // The user writes on another screen, which gives the text to the field.
        field.text = text
        field.sendActions(for: .editingChanged)
        field.sendActions(for: .editingDidEnd)
        #else
        field.becomeFirstResponder()
        field.selectAll(nil)
        field.insertText(text)
        if !stays { field.resignFirstResponder() }
        #endif
        layout()
    }

    /// Presses the Return key of the on-screen keyboard in a `TextField` or a `SecureField`.
    public func pressReturn(in index: Int) {
        if let field = control(UITextField.self, index) { pressReturn(in: field) }
    }

    public func pressReturn(in field: UITextField) {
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

    /// The text fields of the alert in front of the view, once it is open.
    public var fieldsOfAlert: [UITextField] {
        guard let alert = hosting.presentedViewController as? UIAlertController, !alert.isBeingPresented else { return [] }
        return (alert.textFields ?? []).filter { $0.window != nil }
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

    /// Replaces the text of the search in the navigation bar.
    public func writeInSearch(_ text: String) {
        if let field = control(UITextField.self, where: { $0 is UISearchTextField }) { write(text, in: field) }
    }

    /// Taps the search field in the navigation bar.
    public func focusSearch() { control(UITextField.self) { $0 is UISearchTextField }?.becomeFirstResponder() }

    /// Whether the search field has been tapped, and the search is not open yet.
    public var isSearchOpening: Bool {
        var controllers: [UIViewController] = [hosting]
        while let controller = controllers.popLast() {
            if controller is UISearchController, controller.isBeingPresented { return true }
            controllers += controller.children + [controller.presentedViewController].compactMap(\.self)
        }
        return false
    }

    #if os(visionOS)
    /// On visionOS 27.2 and later, SwiftUI draws a `Toggle`, a `Slider` and a `Stepper` itself, as on a Mac. VoiceOver can use them.
    public func switchToggle() async {
        guard controls(UISwitch.self).isEmpty else { return useSwitch() }
        await useElement("a toggle") { $0.accessibilityTraits.contains(.toggleButton) } change: { #expect($0.accessibilityActivate()) }
    }

    /// Moves the thumb of a `Slider` from its lowest value to one of `count` steps.
    public func slide(to step: Int, of count: Int) async {
        guard controls(UISlider.self).isEmpty else { return useSlider(step: step, of: count) }
        await useElement("a slider") { $0.accessibilityTraits.contains(.adjustable) && $0.accessibilityLabel != nil } change: { slider in
            for _ in 0..<step { slider.accessibilityIncrement() }
        }
    }

    /// Moves a `Stepper`, one at a time, up to `value`.
    public func step(to value: Double) async {
        guard controls(UIStepper.self).isEmpty else { return useStepper(value: value) }
        // Its name is an element of its own.
        await useElement("a stepper") { $0.accessibilityTraits.contains(.adjustable) && $0.accessibilityLabel == nil } change: { stepper in
            guard let now = stepper.accessibilityValue.flatMap(Double.init), now <= value else {
                Issue.record("The stepper is at \(stepper.accessibilityValue ?? "nothing"), and not below \(value)")
                return
            }
            for _ in 0..<Int(value - now) { stepper.accessibilityIncrement() }
        }
    }

    /// Changes the first element for VoiceOver that is meant. SwiftUI only makes them while VoiceOver or a similar app runs, so this says
    /// that one does.
    private func useElement(_ name: String, where isMeant: (NSObject) -> Bool, change: (NSObject) -> Void) async {
        typealias Setter = @convention(c) (Int32) -> Void
        let symbol = dlsym(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), "_AXSApplicationAccessibilitySetEnabled")
        let setEnabled = symbol.map { unsafeBitCast($0, to: Setter.self) }
        setEnabled?(1)
        defer { setEnabled?(0) }
        var element: NSObject?
        _ = await waitUntil {
            layout()
            element = elementsForVoiceOver.first(where: isMeant)
            return element != nil
        }
        guard let element else {
            Issue.record("There is not \(name)")
            return
        }
        change(element)
    }

    /// From top to bottom.
    private var elementsForVoiceOver: [NSObject] {
        var found: [NSObject] = [], objects: [NSObject] = [hosting.view]
        while let object = objects.popLast() {
            if object.isAccessibilityElement { found.append(object) }
            let elements = (object.accessibilityElements ?? []).compactMap { $0 as? NSObject }
            objects += (elements.isEmpty ? (object as? UIView)?.subviews ?? [] : elements).reversed()
        }
        return found
    }
    #else
    public func switchToggle() async { useSwitch() }
    /// Moves the thumb of a `Slider` from its lowest value to one of `count` steps.
    public func slide(to step: Int, of count: Int) async { useSlider(step: step, of: count) }
    public func step(to value: Double) async { useStepper(value: value) }
    #endif

    private func useSwitch() { use(UISwitch.self) { $0.setOn(!$0.isOn, animated: false) } }

    private func useSlider(step: Int, of count: Int) {
        // SwiftUI gives it a scale of its own.
        use(UISlider.self) { $0.value = $0.minimumValue + ($0.maximumValue - $0.minimumValue) * Float(step) / Float(count) }
    }

    private func useStepper(value: Double) { use(UIStepper.self) { $0.value = value } }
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

    private var list: UICollectionView? {
        // A calendar shows its days in one, too.
        control(UICollectionView.self) { view in !sequence(first: view as UIView, next: \.superview).contains { $0 is UICalendarView } }
    }

    /// Whether a row of a list looks pressed or selected. While another page covers the list, there can be none.
    public var hasSelectedRow: Bool { controls(UICollectionView.self).contains { $0.indexPathsForSelectedItems?.isEmpty == false } }

    public func selectRow(_ index: Int) {
        guard let list else { return }
        let path = IndexPath(item: index, section: 0)
        list.selectItem(at: path, animated: false, scrollPosition: [])
        list.delegate?.collectionView?(list, didSelectItemAt: path)
    }
    #endif

    #if os(iOS)
    /// The buttons of the dialog in front of the view.
    public var buttonsOfDialog: [String] {
        (hosting.presentedViewController as? UIAlertController)?.actions.compactMap(\.title) ?? []
    }

    public var messageOfDialog: String? { (hosting.presentedViewController as? UIAlertController)?.message }

    /// Opens a `Menu` as a tap does, and closes it again. Returns what was in it.
    public func openMenu() async -> [String] {
        guard let button = control(UIButton.self, where: { $0.menu != nil }) else { return [] }
        button.performPrimaryAction()
        var items: [String] = []
        _ = await waitUntil {
            button.contextMenuInteraction?.updateVisibleMenu { menu in
                items = menu.children.map(\.title)
                return menu
            }
            return !items.isEmpty
        }
        button.contextMenuInteraction?.dismissMenu()
        return items
    }

    /// What is in the menu of the title.
    public var titleMenu: [String] {
        var controllers: [UIViewController] = [hosting]
        while let controller = controllers.popLast() {
            if let menu = controller.navigationItem.titleMenuProvider?([]) { return menu.children.map(\.title) }
            controllers += controller.children
        }
        return []
    }

    /// What is in the menu that a long touch in the middle of the view opens. UIKit tells it only itself, so this asks in private.
    public var contextMenu: [String] {
        let provider = NSSelectorFromString("actionProvider")
        typealias Provider = @convention(block) (NSArray) -> UIMenu?
        layout()
        var views: [UIView] = [hosting.view]
        while let view = views.popLast() {
            views += view.subviews
            for case let interaction as UIContextMenuInteraction in view.interactions {
                let center = window.convert(CGPoint(x: window.bounds.midX, y: window.bounds.midY), to: view)
                let configuration = interaction.delegate?.contextMenuInteraction(interaction, configurationForMenuAtLocation: center)
                guard let configuration, configuration.responds(to: provider),
                      let block = configuration.perform(provider)?.takeUnretainedValue() else { continue }
                return unsafeBitCast(block, to: Provider.self)([])?.children.map(\.title) ?? []
            }
        }
        return []
    }

    /// The buttons that a swipe over the first row brings out. They are private in UIKit, too.
    public var swipeActions: [String] {
        let actions = NSSelectorFromString("_trailingSwipeActionsConfigurationForIndexPath:")
        guard let layout = control(UICollectionView.self)?.collectionViewLayout, layout.responds(to: actions) else { return [] }
        let configuration = layout.perform(actions, with: IndexPath(item: 0, section: 0))?.takeUnretainedValue()
        return (configuration as? UISwipeActionsConfiguration)?.actions.compactMap(\.title) ?? []
    }
    #endif
}
#endif
