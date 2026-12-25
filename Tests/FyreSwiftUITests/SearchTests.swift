#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// Types into the search field of a page, while an engine answers with new values of its attribute.
@MainActor
@Suite("Search", .oneAtATime)
struct SearchTests {
    @Test("Every key shows up at once and is sent, without an answer", arguments: SearchModifiers.allCases)
    func sendsEveryKey(modifier: SearchModifiers) async throws {
        let page = try await SearchPage(modifier)
        await page.press("a", "b", .delete, .delete)
        #expect(page.text == "")
        #expect(await page.sentTexts() == ["a", "ab", "a", ""])
        await page.close()
    }

    @Test("An answer to an older key leaves newer typing alone", arguments: SearchModifiers.allCases)
    func ignoresOlderAnswers(modifier: SearchModifiers) async throws {
        let page = try await SearchPage(modifier)
        await page.press("a", "b")
        await page.answer("a")
        #expect(page.text == "ab")

        await page.press("c")
        #expect(page.text == "abc")
        await page.answer("ab")
        await page.answer("abc")
        #expect(page.text == "abc")
        #expect(await page.sentTexts() == ["a", "ab", "abc"])
        await page.close()
    }

    @Test("A text that the user has not typed shows at once", arguments: SearchModifiers.allCases)
    func showsOtherTexts(modifier: SearchModifiers) async throws {
        let page = try await SearchPage(modifier)
        await page.answer("before")
        #expect(page.text == "before")

        await page.press("a", "b")
        await page.answer("AB")
        #expect(page.text == "AB")
        await page.answer("")
        #expect(page.text == "")
        await page.close()
    }

    @Test("After the user has left the field, it shows the attribute", arguments: SearchModifiers.allCases)
    func showsAttributeAfterLeaving(modifier: SearchModifiers) async throws {
        let page = try await SearchPage(modifier)
        await page.press("a", "b")
        await page.answer("a")
        #expect(page.text == "ab")

        page.leave()
        #expect(await waitUntil { page.text == "a" })
        await page.answer("ab")
        #expect(page.text == "ab")
        await page.close()
    }

    @Test("An answer to an older key leaves a composition alone", arguments: SearchModifiers.allCases)
    func keepsComposition(modifier: SearchModifiers) async throws {
        let page = try await SearchPage(modifier)
        await page.press("a", "b")
        await page.compose("か")
        await page.answer("a")
        #expect(page.text == "abか")
        #expect(page.isComposing)
        await page.compose("かな", thenApply: "ab")
        #expect(page.text == "abかな")
        #expect(page.isComposing)
        await page.close()
    }

    @Test("A new text waits until the user has finished a word", arguments: SearchModifiers.allCases, [true, false])
    func waitsForComposition(modifier: SearchModifiers, isFirstWord: Bool) async throws {
        let page = try await SearchPage(modifier)
        if !isFirstWord { await page.press("a", "b") }
        await page.compose("か")
        await page.answer("page")
        #expect(page.text == (isFirstWord ? "か" : "abか"))
        #expect(page.isComposing)

        // An empty text cancels the word.
        if isFirstWord { await page.compose("") } else { await page.insert("仮") }
        #expect(await waitUntil { page.text == "page" })
        #expect(await page.sentTexts() == (isFirstWord ? [] : ["a", "ab", "ab仮"]))

        await page.press("!")
        #expect(page.text == "page!")
        await page.close()
    }

    @Test("Return keeps what the user has typed", arguments: SearchModifiers.allCases)
    func staysAfterReturn(modifier: SearchModifiers) async throws {
        let page = try await SearchPage(modifier)
        await page.press("a", "b", .return)
        await page.answer("a")
        // Before macOS 26, Return leaves a search field in a sidebar. Then it shows what the page says.
        let staysInField = if #available(macOS 26, *) { true } else { modifier != .searchableInSidebar }
        #expect(page.text == (staysInField ? "ab" : "a"))
        await page.answer("AB")
        #expect(page.text == "AB")
        await page.close()
    }

    @Test("The page selects text of the search field", arguments: SearchModifiers.searchableOnes)
    func selectsSearchText(modifier: SearchModifiers) async throws {
        guard #available(macOS 26, *) else { return }
        let page = try await SearchPage(modifier, style: "searchSelection(attr(picked))")
        await page.answer("hello 🔥 world")
        let sent = await page.sentSelections()
        // Positions count in UTF-16, as in a text field: the flame takes two.
        await page.pick("[6,8]")
        #expect(await waitUntil { page.selection == NSRange(location: 6, length: 2) }, "\(String(describing: page.selection))")
        await page.pick("[0,14]")
        #expect(await waitUntil { page.selection == NSRange(location: 0, length: 14) }, "\(String(describing: page.selection))")
        await page.pick("[3,3]")
        #expect(await waitUntil { page.selection == NSRange(location: 3, length: 0) }, "\(String(describing: page.selection))")
        // One patch with a new text and a selection in it.
        await page.answer("goodbye for now", picking: "[8,11]")
        #expect(await waitUntil { page.selection == NSRange(location: 8, length: 3) }, "\(String(describing: page.selection))")
        #expect(page.text == "goodbye for now")
        // What the page has selected is not news to it.
        #expect(await page.sentSelections() == sent)
        // Where a new text of the page leaves the cursor is not the doing of the user.
        #expect(page.selectionsOfUser == [])
        await page.close()
    }

    @Test("Without the attribute, the fallback says which text is selected")
    func selectsFallback() async throws {
        guard #available(macOS 26, *) else { return }
        let page = try await SearchPage(.searchable, style: "searchSelection(attr(picked, '[1,3]'))")
        await page.answer("hello", picking: "[0,2]")
        #expect(await waitUntil { page.selection == NSRange(location: 0, length: 2) }, "\(String(describing: page.selection))")
        await page.pick(nil)
        #expect(await waitUntil { page.selection == NSRange(location: 1, length: 2) }, "\(String(describing: page.selection))")
        await page.close()
    }

    @Test("The page hears what the user selects in the search field", arguments: SearchModifiers.searchableOnes)
    func reportsSearchSelection(modifier: SearchModifiers) async throws {
        guard #available(macOS 26, *) else { return }
        let page = try await SearchPage(modifier, style: "searchSelection(attr(picked))")
        await page.answer("hello 🔥 world")
        await page.select(NSRange(location: 6, length: 2))
        #expect(await page.sentSelections().last == [6, 8])
        await page.select(NSRange(location: 2, length: 0))
        #expect(await page.sentSelections().last == [2, 2])
        #expect(page.selectionsOfUser == [[6, 8], [2, 2]])

        // An answer to an older selection leaves the newer one alone.
        await page.pick("[6,8]")
        #expect(page.selection == NSRange(location: 2, length: 0))
        await page.pick("[0,1]")
        #expect(await waitUntil { page.selection == NSRange(location: 0, length: 1) }, "\(String(describing: page.selection))")
        await page.close()
    }

    @Test("The page selects text in its own window", arguments: SearchModifiers.searchableOnes)
    func selectsInItsOwnWindow(modifier: SearchModifiers) async throws {
        guard #available(macOS 26, *) else { return }
        var pages: [SearchPage] = []
        for _ in 1...2 { pages.append(try await SearchPage(modifier, style: "searchSelection(attr(picked))")) }
        for page in pages {
            await page.answer("shoes")
            await page.pick("[5,5]")
        }
        #expect(pages.map(\.selection) == [NSRange(location: 5, length: 0), NSRange(location: 5, length: 0)])

        await pages[1].pick("[0,5]")
        #expect(pages.map(\.selection) == [NSRange(location: 5, length: 0), NSRange(location: 0, length: 5)])
        await pages[0].pick("[1,3]")
        #expect(pages.map(\.selection) == [NSRange(location: 1, length: 2), NSRange(location: 0, length: 5)])
        for page in pages { await page.close() }
    }

    @Test("What the user does in the search field of another window does not count", arguments: SearchModifiers.allCases)
    func ignoresOtherWindows(modifier: SearchModifiers) async throws {
        let page = try await SearchPage(modifier)
        let other = try await SearchPage(modifier)
        await page.press("a", "b")
        await other.compose("か")
        await page.answer("page")
        #expect(page.text == "page")

        await page.press("!")
        await page.answer("page")
        #expect(page.text == "page!")
        page.leave()
        #expect(await waitUntil { page.text == "page" })
        #expect(other.isComposing)
        await other.close()
        await page.close()
    }

    @Test("Typing with a search selection keeps every letter in its place")
    func typesWithSearchSelection() async throws {
        guard #available(macOS 26, *) else { return }
        let page = try await SearchPage(.searchable, style: "searchSelection(attr(picked))")
        await page.press("a", "b", "c")
        #expect(page.text == "abc")
        #expect(page.selection == NSRange(location: 3, length: 0))
        #expect(await waitUntil { page.hasSent([3, 3]) })
        await page.pick("[0,3]")
        #expect(await waitUntil { page.selection == NSRange(location: 0, length: 3) })
        // The next letter replaces what the page has selected.
        await page.press("x")
        #expect(page.text == "x")
        await page.close()
    }

    @Test("The page hears the keys in its search field", arguments: SearchModifiers.allCases)
    func hearsKeys(modifier: SearchModifiers) async throws {
        let page = try await SearchPage(modifier)
        page.window.send(.keyDown, typing: "a")
        #expect(await page.sentTexts() == ["a"])
        #expect(page.pressedKeys == ["a"])
        await page.close()
    }

    @Test("A page can still listen for the focus of its search field")
    func leavesFocusToThePage() async throws {
        let page = try await SearchPage(.searchable, style: "searchFocused(attr(focused))")
        #expect(await page.sentTexts(event: "change") == ["true"])
        await page.press("a")
        await page.answer("")
        #expect(await page.sentTexts() == ["a"])

        page.leave()
        #expect(await waitUntil { page.text == "" })
        await page.close()
    }

    @Test("A token shows the element of the template that has its id as its tag, and else its label")
    func showsTokensByTag() async throws {
        let tab = try await TestTab(.stack("""
        <List query="" tokens='[{"id":"ann","label":"From Ann"},{"id":"file","label":"Has a file"},{"id":"bob","label":"From Bob"}]'
              style="searchable(text: attr(query), tokens: attr(tokens), token: :token)">
            <Label template="token" tag="ann" systemImage="person" title="Ann"/>
            <Text template="token" tag="file">Attachment</Text>
            <Text>0</Text>
        </List>
        """))
        // A narrow toolbar shows a button for the search, and no field.
        tab.window.window.setContentSize(NSSize(width: 700, height: 400))
        await withKnownIssue("A search token on a Mac does not show the element with its tag (#338)") {
            #expect(await waitUntil(timeout: .seconds(5)) {
                tokens(in: tab.window.window) == ["Ann", "Attachment", "From Bob"]
            })
        }
        await tab.close()
    }

    @Test("The page opens and closes the search, and hears when the user does, as with isPresented in SwiftUI")
    func presentsSearch() async throws {
        let model = PresentedSearch()
        let stock = HostedWindow(StockSearch(model: model), size: CGSize(width: 700, height: 200))
        let stockStates = await searchStates(of: stock) { model.isPresented = $0 }
        stock.close()
        let writes = model.writes.map { $0 ? "change true" : "dismiss false" }
        #expect(!writes.isEmpty)

        let page = try await SearchPage(.searchable, statement: "searchable(text: attr(query), isPresented: attr(searching))", entersField: false)
        let states = await searchStates(of: page.window) { await page.show($0) }
        #expect(states == stockStates)
        #expect(await page.presentationEvents() == writes)
        await page.close()
    }

    @Test("A search that the user opens or closes stays so until the page asks for something else")
    func keepsWhatTheUserDoes() async throws {
        let page = try await SearchPage(.searchable, statement: "searchable(text: attr(query), isPresented: attr(searching))", entersField: false)
        let window = page.window.window
        // The page never answers, so the attribute stays "false".
        #expect(window.makeFirstResponder(searchField(in: window)))
        page.window.press("a")
        #expect(await waitUntilStill { searchField(in: window)?.currentEditor() != nil } == true)
        await page.show(true)
        await page.show(false)
        #expect(await waitUntilStill { searchField(in: window)?.currentEditor() != nil } == false)
        #expect(await page.presentationEvents() == ["change true"])
        await page.close()
    }

    /// The app opens and closes the search, and then the user types into it and presses Escape twice. After each step,
    /// whether the field has the focus.
    private func searchStates<Content: View>(of host: HostedWindow<Content>, show: (Bool) async -> Void) async -> [Bool] {
        let window = host.window
        #expect(await waitUntil { searchField(in: window) != nil })
        let hasFocus: @MainActor () -> Bool = { searchField(in: window)?.currentEditor() != nil }
        var states: [Bool] = []
        for isShown in [true, false] {
            await show(isShown)
            states.append(await waitUntilStill(hasFocus) ?? false)
        }
        window.makeFirstResponder(searchField(in: window))
        host.press("a")
        states.append(await waitUntilStill(hasFocus) ?? false)
        for _ in 0..<2 {
            host.send(.keyDown, typing: "\u{1B}", keyCode: 53)
            host.send(.keyUp, typing: "\u{1B}", keyCode: 53)
            states.append(await waitUntilStill(hasFocus) ?? false)
        }
        return states
    }
}

@MainActor @Observable
private final class PresentedSearch {
    var isPresented = false
    /// What SwiftUI has changed.
    private(set) var writes: [Bool] = []

    var binding: Binding<Bool> {
        Binding(
            get: { self.isPresented },
            set: { value in
                guard value != self.isPresented else { return }
                self.writes.append(value)
                self.isPresented = value
            }
        )
    }
}

private struct StockSearch: View {
    let model: PresentedSearch
    @State var text = ""

    var body: some View {
        VStack { Text("0") }.searchable(text: $text, isPresented: model.binding)
    }
}

/// The search field of a window, which is in its toolbar.
@MainActor
private func searchField(in window: NSWindow) -> NSSearchField? {
    var views = [window.contentView?.superview].compactMap(\.self)
    while let view = views.popLast() {
        if let field = view as? NSSearchField { return field }
        views += view.subviews
    }
    return nil
}

/// What the tokens of the search field show.
@MainActor
private func tokens(in window: NSWindow) -> [String] {
    let text = searchField(in: window)?.attributedStringValue ?? NSAttributedString()
    var tokens: [String] = []
    text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
        if let cell = (value as? NSTextAttachment)?.attachmentCell as? NSCell { tokens.append(cell.stringValue) }
    }
    return tokens
}

enum SearchModifiers: String, CaseIterable {
    case searchable = "searchable(text: attr(query))"
    case searchableWithTokens = "searchable(text: attr(query), tokens: attr(tokens), token: :token)"
    case searchableInSidebar = "searchable(text: attr(query), placement: .sidebar)"
    case search = "search(text: attr(query))"

    static let searchableOnes: [SearchModifiers] = [.searchable, .searchableWithTokens, .searchableInSidebar]
}

/// A page with a search field, in a window. The test plays the engine.
@MainActor
private final class SearchPage {
    private static let listID: FyreNodeID = 2
    private static let textID: FyreNodeID = 3
    private static let atTheCursor = NSRange(location: NSNotFound, length: 0)

    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    let window: HostedWindow<FyreView>
    private var changes = 0

    /// With `statement`, the list has that instead of what `modifier` says.
    init(_ modifier: SearchModifiers, statement: String? = nil, style: String? = nil, entersField: Bool = true) async throws {
        engine = FyreEngine(host: host)
        session = try await engine.openTab()
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        let text = FyreSubtreeNode(id: Self.textID, kind: .element, tagName: "Text", children: [
            FyreSubtreeNode(id: Self.textID + 1, kind: .text, textValue: "0")
        ])
        let isInSidebar = modifier == .searchableInSidebar
        let list = FyreSubtreeNode(
            id: Self.listID,
            kind: .element,
            tagName: isInSidebar ? "List" : "VStack",
            attributes: ["query": "", "tokens": "[]", "searching": "false"].merging(isInSidebar ? ["template": "sidebar"] : [:]) { $1 },
            resolvedStyleStatements: [statement ?? modifier.rawValue] + (style.map { [$0] } ?? []),
            children: [text]
        )
        let splitView = FyreSubtreeNode(id: 5, kind: .element, tagName: "NavigationSplitView", children: [list])
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [isInSidebar ? splitView : list]))
        ])
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 700, height: 200))
        #expect(await waitUntil { self.field != nil })
        if entersField { window.window.makeFirstResponder(field) }
        await settle()
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    private var field: NSSearchField? { searchField(in: window.window) }

    var text: String? { field?.currentEditor()?.string ?? field?.stringValue }

    /// Presses keys, one right after the other.
    func press(_ keys: KeyEquivalent...) async {
        for key in keys { window.press(key) }
        await settle()
    }

    /// An input method shows what it is composing.
    func compose(_ text: String) async {
        let end = NSRange(location: text.utf16.count, length: 0)
        editor?.setMarkedText(text, selectedRange: end, replacementRange: Self.atTheCursor)
        await settle()
    }

    /// The same, and the page changes its attribute before anything shows.
    func compose(_ text: String, thenApply answer: String) async {
        let end = NSRange(location: text.utf16.count, length: 0)
        editor?.setMarkedText(text, selectedRange: end, replacementRange: Self.atTheCursor)
        let change = host.emitOps(
            tabID: session.id, ops: [.setAttribute(nodeID: Self.listID, name: "query", value: answer)]
        )
        session.store.apply(change)
        await settle()
    }

    /// An input method inserts what it has composed.
    func insert(_ text: String) async {
        editor?.insertText(text, replacementRange: Self.atTheCursor)
        await settle()
    }

    var isComposing: Bool { editor?.hasMarkedText() == true }

    private var editor: NSTextView? { field?.currentEditor() as? NSTextView }

    func leave() {
        window.window.makeFirstResponder(nil)
    }

    /// The page changes its attribute.
    func answer(_ text: String) async {
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: Self.listID, name: "query", value: text)])
        await settle()
    }

    func answer(_ text: String, picking positions: String) async {
        host.emitOps(tabID: session.id, ops: [
            .setAttribute(nodeID: Self.listID, name: "query", value: text),
            .setAttribute(nodeID: Self.listID, name: "picked", value: positions),
        ])
        await settle()
    }

    /// Waits until everything that has happened so far shows.
    private func settle() async {
        for _ in 0..<2 {
            changes += 1
            let text = "\(changes)"
            host.emitOps(tabID: session.id, ops: [.setText(nodeID: Self.textID + 1, text: text)])
            #expect(await waitUntil { self.session.geometry.renderedText(for: Self.textID) == text })
        }
    }

    /// The page says whether the search shows.
    func show(_ isShown: Bool) async {
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: Self.listID, name: "searching", value: "\(isShown)")])
        await settle()
    }

    /// Every `change` and `dismiss` that the page has heard, such as "change true".
    func presentationEvents() async -> [String] {
        _ = await sentTexts()
        return host.recordedInputs.compactMap { input in
            guard case .customEvent(Self.listID, let name, let detail, _) = input.event, name == "change" || name == "dismiss" else {
                return nil
            }
            let object = detail.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            guard object?["attribute"] as? String == "searching", let value = object?["value"] as? Bool else {
                return "\(name) \(detail ?? "")"
            }
            return "\(name) \(value)"
        }
    }

    /// The keys that the page has heard going down.
    var pressedKeys: [String] {
        host.recordedInputs.compactMap { if case .key(_, let key, _, true, _) = $0.event { key } else { nil } }
    }

    var selection: NSRange? { editor?.selectedRange() }

    /// The page says which part of the text is selected.
    func pick(_ positions: String?) async {
        host.emitOps(tabID: session.id, ops: [
            positions.map { .setAttribute(nodeID: Self.listID, name: "picked", value: $0) }
                ?? .removeAttribute(nodeID: Self.listID, name: "picked"),
        ])
        await settle()
    }

    /// The user selects a part of the text.
    func select(_ range: NSRange) async {
        editor?.setSelectedRange(range)
        await settle()
    }

    private var sentPositions: [[Int]] { positions { _ in true } }

    var selectionsOfUser: [[Int]] { positions { $0 } }

    private func positions(where isWanted: (_ isFromUser: Bool) -> Bool) -> [[Int]] {
        host.recordedInputs.compactMap { input in
            guard case .customEvent(Self.listID, "change", let detail?, let isFromUser) = input.event,
                  isWanted(isFromUser) else { return nil }
            let object = try? JSONSerialization.jsonObject(with: Data(detail.utf8)) as? [String: Any]
            return object?["value"] as? [Int]
        }
    }

    func hasSent(_ positions: [Int]) -> Bool { sentPositions.last == positions }

    /// The selections that the client has sent.
    func sentSelections() async -> [[Int]] {
        _ = await sentTexts()
        return sentPositions
    }

    /// The values of the events that the client has sent.
    func sentTexts(event name: String = "input") async -> [String] {
        session.dispatchCustomEvent(Self.listID, name: "last")
        let last = FyreInputEvent.customEvent(nodeID: Self.listID, name: "last", detailJSON: nil)
        #expect(await waitUntil { self.host.recordedInputs.last?.event == last })
        return host.recordedInputs.compactMap { input in
            guard case .customEvent(Self.listID, name, let detail?, _) = input.event else { return nil }
            let object = try? JSONSerialization.jsonObject(with: Data(detail.utf8)) as? [String: Any]
            return (object?["value"]).map { $0 as? String ?? ($0 as? Bool == true ? "true" : "false") }
        }
    }
}
#endif
