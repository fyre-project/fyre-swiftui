//
//  PageKeyboard.swift
//  FyreSwiftUI
//

import FyreBridge
import SwiftUI

/// Goes around the page, and around everything that it opens above itself.
struct PageKeyboardModifier: ViewModifier {
    let session: FyreTabSession
    /// Whether this is the page, and not something above it.
    var isPage = false
    /// Whether nobody can use the page now: another one or an offline screen covers it, or the next one is on its way.
    var isCovered = false

    #if os(iOS) || os(macOS) || os(visionOS)
    @State private var place = PageKeyboard.Place()
    @FocusState private var hasFocus: Bool

    func body(content: Content) -> some View {
        content
            .focused($hasFocus)
            .onEveryChange(of: hasFocus) { place.hasFocus = hasFocus }
            .onEveryChange(of: isCovered, initial: true) { place.isCovered = isCovered }
            .environment(\.fyreIsCovered, isCovered)
            #if os(macOS)
            .environment(\.fyreButtonsTakeFocus, session.buttonsTakeFocus)
            #endif
            .background { PageAnchor(session: session, place: place, isPage: isPage) }
    }
    #else
    func body(content: Content) -> some View { content }
    #endif
}

extension EnvironmentValues {
    /// Whether nobody can use the page around an element now.
    @Entry var fyreIsCovered = false
}

#if os(iOS) || os(macOS) || os(visionOS)
/// Tells the page which keys the user presses, and which word the user composes with an input method (IME).
///
/// As in a browser, the page hears a key before a control uses it. Here it cannot stop a key.
@MainActor
final class PageKeyboard {
    #if os(macOS)
    typealias TextInput = NSTextView
    typealias PlatformResponder = NSResponder
    typealias PlatformView = NSView
    typealias PlatformWindow = NSWindow
    #else
    typealias TextInput = any UITextInput
    typealias PlatformResponder = UIResponder
    typealias PlatformView = UIView
    typealias PlatformWindow = UIWindow
    #endif

    /// The page, or something that it has opened above itself, or its search field.
    final class Place {
        /// Whether something in it has the focus. SwiftUI does not count the search field, and on iOS nothing in a list.
        var hasFocus = false
        /// Whether the user is in the search field.
        var isSearching = false
        /// Whether nobody can use it now.
        var isCovered = false
    }

    private struct Composition {
        let nodeID: FyreNodeID
        weak var control: TextInput?
        /// The text around the word stays the same while the user composes it.
        let surroundings: Surroundings
        var word = ""
    }

    /// How much text is in front of a word or of the cursor, and how much behind it, in UTF-16.
    fileprivate struct Surroundings {
        let before: Int
        let after: Int
    }

    /// The views behind the page that are in a window.
    private let anchors = NSHashTable<AnchorView>.weakObjects()
    /// The last touch, if it is one in a website. On a Mac, the last press of the mouse or the last pinch.
    fileprivate(set) var websiteTouch: WebsiteTouch?
    private weak var session: FyreTabSession?
    /// The keys that the page takes for pressed.
    private var pressedKeys: Set<Int> = []
    private var composition: Composition?
    private var observers: [any NSObjectProtocol] = []
    #if os(macOS)
    private var monitor: Any?
    /// When the user has last scrolled, or used a key that does. SwiftUI does not say it of a list.
    var lastScroll: ContinuousClock.Instant?
    /// Where the cursor was before the user began a word.
    private var cursor: (control: ObjectIdentifier, surroundings: Surroundings)?
    #endif

    init(session: FyreTabSession) {
        self.session = session
    }

    private func add(_ anchor: AnchorView) {
        // On an offline, loading or error screen, keys and words stay there.
        guard let session, !session.isLifecycleScreen else { return }
        if anchor.isPage { session.window = anchor.window }
        if observers.isEmpty { listen() }
        anchors.add(anchor)
        #if os(macOS)
        // Not right away, because the window is just getting its views.
        Task { _ = checkNavigation() }
        #endif
    }

    private func remove(_ anchor: AnchorView) {
        anchors.remove(anchor)
        if anchors.allObjects.isEmpty { stopListening() }
    }

    private func listen() {
        #if os(macOS)
        // AppKit asks it before the menus, the shortcuts and the controls, and they all still get the event.
        let keys: NSEvent.EventTypeMask = [.keyDown, .keyUp, .flagsChanged]
        monitor = NSEvent.addLocalMonitorForEvents(matching: keys.union(WebsiteTouch.events)) { [weak self] event in
            if keys.contains(.init(type: event.type)) {
                self?.report(event)
            } else {
                self?.websiteTouch = WebsiteTouch(event, after: self?.websiteTouch)
            }
            return event
        }
        // After each step with a wheel, a trackpad or a scroll bar.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSScrollView.didLiveScrollNotification, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.lastScroll = .now }
        })
        // Perhaps the user comes back from the settings.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.checkNavigation() }
        })
        observe([NSText.didBeginEditingNotification]) { keyboard, control in
            // The text is still as it was before the first word.
            if keyboard.composition == nil { keyboard.rememberCursor(in: control) }
        }
        observe([NSTextView.didChangeSelectionNotification]) { $0.reportComposition(in: $1) }
        observe([NSText.didEndEditingNotification]) { keyboard, control in
            // A text field only finishes the word after this. An editor may not finish it at all, see `finishWord`.
            if control.isFieldEditor { Task { keyboard.finishComposition(in: control) } }
        }
        #else
        observe([UITextField.textDidChangeNotification, UITextView.textDidChangeNotification]) {
            $0.reportComposition(in: $1)
        }
        observe([UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification]) {
            $0.finishComposition(in: $1)
            $0.updateViews()
        }
        observe([UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification]) { keyboard, _ in
            keyboard.updateViews()
        }
        #endif
    }

    private func observe(
        _ names: [Notification.Name], _ report: @escaping @MainActor (PageKeyboard, TextInput) -> Void
    ) {
        observers += names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] in
                let control = $0.object as? TextInput
                MainActor.assumeIsolated {
                    if let self, let control { report(self, control) }
                }
            }
        }
    }

    #if !os(macOS)
    /// Lets SwiftUI update the views before the next tap or key comes.
    ///
    /// Only an update tells a view that it has got the focus, or has lost it. If the user moved the focus on before that, the
    /// view would hear of neither, and the page would believe that the focus is still where a script has put it.
    private func updateViews() {
        // Not right away, because it can be SwiftUI that moves the focus now.
        let activities: CFRunLoopActivity = [.beforeSources, .beforeWaiting, .exit]
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities.rawValue, false, 0) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.session?.window?.layoutIfNeeded() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
    #endif

    private func stopListening() {
        #if os(macOS)
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        #endif
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        pressedKeys = []
        composition = nil
    }

    #if os(macOS)
    // MARK: - Keyboard navigation

    /// What a test says about the keyboard navigation, in place of the system.
    static var navigationInTest: Bool?

    /// Whether the user has turned on "Keyboard navigation" in the settings of the Mac. Only then, buttons can have the focus.
    static var isNavigationOn: Bool {
        if let navigationInTest { return navigationInTest }
        // Without an app, as in a command line tool, there is none.
        let app: NSApplication? = NSApp
        return app?.isFullKeyboardAccessEnabled == true
    }

    /// Returns whether the user has turned it on or off since the last time. The system does not say when that happens. So the client asks
    /// at each key, and when the app comes to the front.
    private func checkNavigation() -> Bool {
        guard let session, session.buttonsTakeFocus != Self.isNavigationOn else { return false }
        session.buttonsTakeFocus.toggle()
        return true
    }
    #endif

    // MARK: - Keys

    /// `isHeard` says whether the page has the keyboard. It hears that a key goes up if it has heard that it went down,
    /// so the last letter of a password does not get out when the user already holds the Tab key.
    private func report(
        _ keyCode: Int, typing typed: String, isDown: Bool, modifiers: FyreKeyModifiers, isHeard: Bool
    ) {
        #if os(macOS)
        // The key can move the focus right after this.
        if checkNavigation() { _ = session?.layOut() }
        #endif
        let wasPressed = pressedKeys.remove(keyCode) != nil
        guard let session, isDown ? isHeard : wasPressed else { return }
        if isDown { pressedKeys.insert(keyCode) }
        let code = KeyNames.code(of: keyCode)
        session.dispatchKey(
            session.pendingFocusNodeID.flatMap(session.store.node(for:))?.id,
            key: KeyNames.key(typing: typed, code: code),
            code: code,
            isDown: isDown,
            modifiers: modifiers
        )
    }

    /// Whether the focus is in the page, or nowhere, and not in the app around the page. The page does not hear what goes
    /// into a secure field or into a website.
    private func hasKeyboard(in window: PlatformWindow?, focused: PlatformResponder?) -> Bool {
        let input = focused as? TextInput
        guard input?.isSecure != true, !WebsiteArea.contains(focused) else { return false }
        if let input, input.isSearchField {
            // It is in the toolbar, which has a window of its own in full screen.
            return anchors.allObjects.contains { $0.place.isSearching && !$0.place.isCovered }
                && KeyboardFocus.textInput(in: session) === input
        }
        let anchors = anchors(in: input.flatMap(self.window) ?? window)
        guard !anchors.isEmpty else { return false }
        let isNowhere = focused === window || (focused as? PlatformView).map { isAroundControls($0, of: anchors) } == true
        return isNowhere || anchors.contains(where: \.place.hasFocus)
            || input != nil && session?.focusedTextControlID != nil
    }

    /// Without a focus, a key goes to the view around everything, to the sheet at the top or, on iOS, to what a native stack
    /// shows. Unlike the others, that is in front of the page's anchor and not around it.
    private func isAroundControls(_ view: PlatformView, of anchors: [AnchorView]) -> Bool {
        if anchors.contains(where: { $0.isDescendant(of: view) }) { return true }
        #if os(macOS)
        return false
        #else
        let controller = sequence(first: view as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
        guard controller?.viewIfLoaded === view else { return false }
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        return anchors.contains { $0.bounds.contains($0.convert(center, from: view)) }
        #endif
    }

    /// What the user can use of the page in a window. That is nothing if the window belongs to the app around the page,
    /// as a sheet of the app above the page does.
    private func anchors(in window: PlatformWindow?) -> [AnchorView] {
        anchors.allObjects.filter { $0.window === window && !$0.place.isCovered }
    }

    // MARK: - Composed words

    /// Whether the user has changed or ended a word in this control, and the page has not heard of that yet.
    func hasUnsentWord(in nodeID: FyreNodeID) -> Bool {
        guard let composition, composition.nodeID == nodeID, let control = composition.control else { return false }
        return control.shownText != session?.store.node(for: nodeID)?.typedText
    }

    /// Before an edit reaches the page. It can have a word that is not finished yet, and SwiftUI writes the text of some
    /// controls before the system says that it has changed.
    func reportComposition() {
        if let control = KeyboardFocus.textInput(in: session) { reportComposition(in: control) }
    }

    private func reportComposition(in control: TextInput) {
        guard control.isComposing else {
            finishComposition(in: control)
            #if os(macOS)
            rememberCursor(in: control)
            #endif
            return
        }
        if composition?.control !== control {
            guard !control.isSecure, !control.isSearchField, !anchors(in: window(of: control)).isEmpty,
                  let nodeID = session?.focusedTextControlID, let node = session?.store.node(for: nodeID),
                  // The word does not stay in a text that the user can only read.
                  !FyreTextLimit(of: node).isReadOnly,
                  let surroundings = surroundingsOfNewWord(in: control) else { return }
            composition = Composition(nodeID: nodeID, control: control, surroundings: surroundings)
        }
        guard let known = composition, isOnPage(known) else { return }
        let word = text(in: control, between: known.surroundings)
        if word.isEmpty {
            // The user has canceled it, or the control writes it again as finished text. That is only known when the system is done,
            // and the page has to hear of it before SwiftUI updates the control. A `Task` would mostly come after that.
            let finish: @MainActor () -> Void = { if !control.isComposing { self.finishComposition(in: control) } }
            RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated(finish) }
        } else if word != known.word {
            if known.word.isEmpty { session?.dispatchIME(known.nodeID, phase: .start, text: "") }
            composition?.word = word
            session?.dispatchIME(known.nodeID, phase: .update, text: word)
            #if os(macOS)
            sendText(of: control, as: known.nodeID)
            #endif
        }
    }

    private func finishComposition(in control: TextInput) {
        guard let known = composition, known.control === control else { return }
        composition = nil
        guard isOnPage(known) else { return }
        let word = text(in: control, between: known.surroundings)
        if !known.word.isEmpty { session?.dispatchIME(known.nodeID, phase: word.isEmpty ? .cancel : .end, text: word) }
        #if os(macOS)
        if word.isEmpty { sendText(of: control, as: known.nodeID) }
        #endif
    }

    /// Whether the page can still hear of the word. It cannot if another page covers it, or if it has removed the control.
    private func isOnPage(_ composition: Composition) -> Bool { session?.store.node(for: composition.nodeID) != nil }

    private func text(in control: TextInput, between surroundings: Surroundings) -> String {
        let text = control.shownText.utf16
        return String(decoding: text.dropFirst(surroundings.before).dropLast(surroundings.after), as: UTF16.self)
    }
}
#endif

#if os(macOS)
/// An invisible view behind the page, or behind something above it, that tells the tab in which window that is.
struct PageAnchor: NSViewRepresentable {
    let session: FyreTabSession
    let place: PageKeyboard.Place
    var isPage = false

    func makeNSView(context: Context) -> PageKeyboard.AnchorView {
        PageKeyboard.AnchorView(keyboard: session.keyboard, place: place, isPage: isPage)
    }

    func updateNSView(_ view: PageKeyboard.AnchorView, context: Context) {}
}

extension PageKeyboard {
    final class AnchorView: NSView {
        let place: Place
        let isPage: Bool
        private weak var keyboard: PageKeyboard?

        init(keyboard: PageKeyboard, place: Place, isPage: Bool) {
            self.keyboard = keyboard
            self.place = place
            self.isPage = isPage
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { keyboard?.remove(self) } else { keyboard?.add(self) }
        }
    }
}

extension PageKeyboard {
    private static let flags: [(name: String, flag: NSEvent.ModifierFlags)] = [
        ("Shift", .shift), ("Control", .control), ("Alt", .option), ("Meta", .command), ("CapsLock", .capsLock),
        ("Fn", .function),
    ]

    private func report(_ event: NSEvent) {
        let keyCode = Int(event.keyCode)
        let isDown: Bool
        var typed = ""
        if event.type == .flagsChanged {
            let code = KeyNames.code(of: keyCode)
            guard let flag = Self.flags.first(where: { code.hasPrefix($0.name) })?.flag else { return }
            // While both Shift keys are down, one that goes up leaves the flag as it is.
            isDown = event.modifierFlags.contains(flag) && !pressedKeys.contains(keyCode)
        } else {
            isDown = event.type == .keyDown
            let modifiers = event.modifierFlags.intersection([.shift, .option, .capsLock])
            typed = event.modifierFlags.isDisjoint(with: [.control, .command])
                ? event.characters ?? ""
                : event.characters(byApplyingModifiers: modifiers) ?? ""
        }
        var modifiers = FyreKeyModifiers(event.modifierFlags)
        if event.type == .keyDown, event.isARepeat { modifiers.insert(.repeat) }
        let isHeard = hasKeyboard(in: event.window, focused: event.window?.firstResponder)
        let scrollKeys = ["Home", "End", "PageUp", "PageDown", "ArrowUp", "ArrowDown"]
        if isHeard, scrollKeys.contains(KeyNames.code(of: keyCode)) { lastScroll = .now }
        report(keyCode, typing: typed, isDown: isDown, modifiers: modifiers, isHeard: isHeard)
    }

    /// On a Mac, SwiftUI hands over a word only when it is finished. The page gets it with every change, as on other
    /// systems, because another page can cover this one at any time.
    private func sendText(of control: NSTextView, as nodeID: FyreNodeID) {
        // A rich text editor hands over its words before they are finished, and a field with a `format` hands over a value.
        guard let session, let node = session.store.node(for: nodeID), !TextEditor.isRichEditor(node),
              !TextField.hasFormat(node), control.string != node.typedText else { return }
        let selected = control.selectedRange()
        session.editControl(
            nodeID,
            state: .text(value: control.string, selectionStart: selected.lowerBound, selectionEnd: selected.upperBound)
        )
    }

    /// Ends the word in a `<TextEditor>` that the user leaves. The input method may finish it only later, or not at all.
    func finishWord(in node: FyreNode) {
        guard let known = composition, known.nodeID == node.id, let editor = known.control, !editor.isFieldEditor else { return }
        finishComposition(in: editor)
    }

    private func window(of control: NSTextView) -> NSWindow? { KeyboardFocus.window(of: control, in: session) }

    private func rememberCursor(in control: NSTextView) {
        cursor = (ObjectIdentifier(control), control.surroundingsOfSelection)
    }

    /// While a word begins, `markedRange` is not up to date yet.
    private func surroundingsOfNewWord(in control: NSTextView) -> Surroundings? {
        cursor.flatMap { $0.control == ObjectIdentifier(control) ? $0.surroundings : nil }
    }
}

private extension FyreKeyModifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.command) { insert(.command) }
    }
}

private extension NSTextView {
    /// An `NSTextField` borrows a text view, and is its delegate.
    var isSecure: Bool { delegate is NSSecureTextField }
    var isSearchField: Bool { delegate is NSSearchField }

    var isComposing: Bool { hasMarkedText() }
    var shownText: String { string }

    var surroundingsOfSelection: PageKeyboard.Surroundings {
        let selection = selectedRange()
        return .init(before: selection.location, after: string.utf16.count - NSMaxRange(selection))
    }
}
#elseif os(iOS) || os(visionOS)
/// An invisible view behind the page, or behind something above it, that tells the tab in which window that is.
struct PageAnchor: UIViewRepresentable {
    let session: FyreTabSession
    let place: PageKeyboard.Place
    var isPage = false

    func makeUIView(context: Context) -> PageKeyboard.AnchorView {
        PageKeyboard.AnchorView(keyboard: session.keyboard, place: place, isPage: isPage)
    }

    func updateUIView(_ view: PageKeyboard.AnchorView, context: Context) {}
}

extension PageKeyboard {
    final class AnchorView: UIView {
        let place: Place
        let isPage: Bool
        private weak var keyboard: PageKeyboard?
        private lazy var recognizer = KeyRecognizer { [weak self] press, isDown in
            if let self { keyboard?.report(press, isDown: isDown, seenBy: self) }
        } touched: { [weak self] in
            self?.keyboard?.websiteTouch = WebsiteTouch($0)
        }

        init(keyboard: PageKeyboard, place: Place, isPage: Bool) {
            self.keyboard = keyboard
            self.place = place
            self.isPage = isPage
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizer.view?.removeGestureRecognizer(recognizer)
            window?.addGestureRecognizer(recognizer)
            if window == nil { keyboard?.remove(self) } else { keyboard?.add(self) }
        }
    }

    /// Sees the keys of a hardware keyboard in its window before the view with the focus does. It recognizes nothing,
    /// so that view gets them, too. It also hears of each touch before all other recognizers do, and takes none.
    private final class KeyRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
        private let report: (UIPress, _ isDown: Bool) -> Void
        private let touched: (UITouch) -> Void

        init(report: @escaping (UIPress, _ isDown: Bool) -> Void, touched: @escaping (UITouch) -> Void) {
            (self.report, self.touched) = (report, touched)
            super.init(target: nil, action: nil)
            delegate = self
            cancelsTouchesInView = false
            delaysTouchesEnded = false
            // UIKit does not document these numbers. The type of a key is 2000 more than its `UIKeyboardHIDUsage`.
            allowedPressTypes = (2000...2231).map(NSNumber.init(value:))
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touched(touch)
            return false
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) {
            for press in presses { report(press, true) }
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent) {
            for press in presses { report(press, false) }
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent) {
            pressesEnded(presses, with: event)
        }
    }

    private func report(_ press: UIPress, isDown: Bool, seenBy anchor: AnchorView) {
        // Every anchor in the window sees the key.
        guard let key = press.key, anchors.allObjects.first(where: { $0.window === press.window }) === anchor else { return }
        var typed = key.characters
        if !key.modifierFlags.isDisjoint(with: [.control, .command]) {
            typed = key.modifierFlags.contains(.shift)
                ? key.charactersIgnoringModifiers.uppercased()
                : key.charactersIgnoringModifiers
        }
        report(
            key.keyCode.rawValue,
            typing: typed,
            isDown: isDown,
            modifiers: FyreKeyModifiers(key.modifierFlags),
            isHeard: hasKeyboard(in: press.window, focused: press.responder)
        )
    }

    private func window(of control: TextInput) -> UIWindow? { (control as? UIView)?.window }

    private func surroundingsOfNewWord(in control: TextInput) -> Surroundings? {
        guard let word = control.markedTextRange else { return nil }
        return Surroundings(
            before: control.offset(from: control.beginningOfDocument, to: word.start),
            after: control.offset(from: word.end, to: control.endOfDocument)
        )
    }
}

private extension FyreKeyModifiers {
    init(_ flags: UIKeyModifierFlags) {
        self = []
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.alternate) { insert(.option) }
        if flags.contains(.command) { insert(.command) }
    }
}

private extension UITextInput {
    var isSecure: Bool { isSecureTextEntry == true }
    var isSearchField: Bool { self is UISearchTextField }
    var isComposing: Bool { markedTextRange != nil }

    var shownText: String {
        textRange(from: beginningOfDocument, to: endOfDocument).flatMap(text(in:)) ?? ""
    }
}
#endif
