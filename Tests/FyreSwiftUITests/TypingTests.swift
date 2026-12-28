#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// Presses keys in the AppKit field behind a text control, while an engine answers.
@MainActor
@Suite("Typing", .oneAtATime)
struct TypingTests {
    @Test("Every key shows up and is sent as one edit", arguments: TextControl.allCases)
    func sendsOneEditPerKey(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("né👍🏽!")

        #expect(page.text == "né👍🏽!")
        #expect(await page.edits() == [
            Edit("n", revision: 1),
            Edit("né", revision: 2),
            Edit("né👍🏽", revision: 3),
            Edit("né👍🏽!", revision: 4),
        ])
        await page.close()
    }

    @Test("Keys without a pause between them all arrive", arguments: TextControl.allCases)
    func takesKeysAtOnce(control: TextControl) async throws {
        let page = try await Page(control)
        await page.press("a", "b", "c", "d", .delete, .delete)

        #expect(page.text == "ab")
        #expect(await page.edits() == [
            Edit("a", revision: 1),
            Edit("ab", revision: 2),
            Edit("abc", revision: 3),
            Edit("abcd", revision: 4),
            Edit("abc", revision: 5),
            Edit("ab", revision: 6),
        ])
        await page.close()
    }

    @Test("A letter lands at the cursor, and the cursor stays behind it", arguments: TextControl.allCases)
    func editsInTheMiddle(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("👍🏽bd")
        await page.press(.leftArrow)

        await page.type("c")
        #expect(page.text == "👍🏽bcd")
        #expect(page.selection == NSRange(location: 6, length: 0))
        await page.answer("👍🏽bcd", to: 4)
        #expect(page.text == "👍🏽bcd")
        #expect(page.selection == NSRange(location: 6, length: 0))

        await page.press(.delete)
        await page.press(.delete)
        #expect(page.text == "👍🏽d")
        #expect(page.selection == NSRange(location: 4, length: 0))
        await page.answer("👍🏽d", to: 6)
        #expect(page.text == "👍🏽d")
        #expect(page.selection == NSRange(location: 4, length: 0))
        #expect(await page.edits().suffix(3) == [
            Edit("👍🏽bcd", revision: 4),
            Edit("👍🏽bd", revision: 5),
            Edit("👍🏽d", revision: 6),
        ])
        await page.close()
    }

    @Test("Moving the cursor is no edit", arguments: TextControl.allCases)
    func movesTheCursorWithoutEdit(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("ab")
        await page.press(.leftArrow)
        await page.press(.leftArrow)
        await page.press(.rightArrow)
        #expect(page.selection == NSRange(location: 1, length: 0))

        await page.type("c")
        #expect(await page.edits() == [
            Edit("a", revision: 1),
            Edit("ab", revision: 2),
            Edit("acb", revision: 3),
        ])
        await page.close()
    }

    @Test("The page hears what the user selects, and where the cursor is after a key", arguments: TextControl.withSelection)
    func reportsSelection(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("a👍🏽c")
        #expect(await page.editSelections() == [0..<1, 0..<5, 0..<6].map { $0.upperBound..<$0.upperBound })
        #expect(await page.selectionEvents() == [])

        await page.select(1..<5)
        await page.press(.leftArrow)
        #expect(await page.selectionEvents() == [1..<5, 1..<1])
        #expect(await page.edits().count == 3)

        await page.type("b")
        #expect(page.text == "ab👍🏽c")
        #expect(await page.editSelections().last == 2..<2)
        #expect(await page.selectionEvents().count == 2)
        // The edit ends with the text and the selection that the page knows.
        page.leave()
        #expect(await waitUntil { page.isFocusGone })
        #expect(await page.edits().last == Edit("ab👍🏽c", revision: 5))
        #expect(await page.editSelections().last == 2..<2)
        #expect(await page.selectionEvents().count == 2)
        await page.close()
    }

    @Test("The page hears where the user has clicked into a text that did not have the focus", arguments: TextControl.withSelection)
    func clicksIntoText(control: TextControl) async throws {
        let page = try await Page(control, hasFocus: false)
        await page.answer("abcdefgh", to: 0)
        await page.click()
        let selection = try #require(page.selection)
        #expect(selection.length == 0 && 1..<8 ~= selection.location)
        #expect(await page.inputs().first == .focus(nodeID: Page.controlID))
        #expect(await page.selectionEvents() == [Range(selection)])
        await page.close()
    }

    @Test("The page selects everything, and the user types over it", arguments: TextControl.withSelection)
    func typesOverSelection(control: TextControl) async throws {
        let page = try await Page(control)
        await page.answer("12.50 €", to: 0)
        #expect(page.selection == NSRange(location: 7, length: 0))

        await page.answer("12.50 €", to: 0, selecting: 0..<7)
        #expect(page.selection == NSRange(location: 0, length: 7))
        await page.press("9", "9")
        #expect(page.text == "99")
        #expect(await page.edits() == [Edit("9", revision: 1), Edit("99", revision: 2)])
        // What the page has selected is not news to it.
        #expect(await page.selectionEvents() == [])
        await page.close()
    }

    @Test("The page puts the cursor in the middle, also together with a new text", arguments: TextControl.withSelection)
    func putsCursorInTheMiddle(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("ad")
        await page.answer("ad", to: 0, selecting: 1..<1)
        await page.type("b")
        #expect(page.text == "abd")

        await page.answer("Hi 👍🏽 all", to: 0, selecting: 3..<7)
        #expect(page.text == "Hi 👍🏽 all")
        #expect(page.selection == NSRange(location: 3, length: 4))
        // A correction can move it, too.
        await page.type("x")
        await page.answer("Hi y all", to: 4, selecting: 4..<4)
        #expect(page.selection == NSRange(location: 4, length: 0))
        await page.type("!")
        #expect(page.text == "Hi y! all")
        #expect(await page.selectionEvents() == [])
        await page.close()
    }

    @Test("The same selection again moves the cursor back", arguments: TextControl.withSelection)
    func selectsAgain(control: TextControl) async throws {
        let page = try await Page(control)
        await page.answer("abcd", to: 0, selecting: 0..<4)
        await page.select(2..<2)
        await page.answer("abcd", to: 0, selecting: 0..<4)
        #expect(page.selection == NSRange(location: 0, length: 4))
        await page.close()
    }

    @Test("The page focuses a control and selects its text at once", arguments: TextControl.withSelection)
    func selectsWithFocus(control: TextControl) async throws {
        let page = try await Page(control, hasFocus: false)
        await page.answer("abcd", to: 0, selecting: 1..<3, focuses: true)
        #expect(await waitUntil { page.selection == NSRange(location: 1, length: 2) })
        await page.type("x")
        #expect(page.text == "axd")
        #expect(await page.selectionEvents() == [])
        await page.close()
    }

    @Test("An answer to an edit does not move the cursor back", arguments: TextControl.withSelection)
    func keepsCursorAfterAnswer(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("abcd")
        await page.select(1..<2)

        await page.answer("abc", to: 3, selecting: 3..<3)
        await page.answer("abcd", to: 4, selecting: 4..<4)
        #expect(page.selection == NSRange(location: 1, length: 1))
        // The page has the cursor at the end, so it hears that the user moves there.
        await page.select(4..<4)
        #expect(await page.selectionEvents() == [1..<2, 4..<4])
        await page.copy(text: "abcd", selecting: 0..<1)
        #expect(page.selection == NSRange(location: 4, length: 0))
        await page.close()
    }

    @Test("The cursor is only ever where the user edits, also when the page answers late", arguments: TextControl.withSelection)
    func keepsCursorWhilePageIsLate(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("abcd")
        await page.select(1..<2)
        let trail = CursorTrail(try #require(page.editor))
        await page.press(.delete)
        await page.type("xy")

        for (text, revision) in [("a", 1), ("abcd", 4), ("acd", 5), ("axcd", 6), ("axycd", 7)] as [(String, UInt64)] {
            await page.answer(text, to: revision, selecting: text.utf16.count..<text.utf16.count)
        }
        await page.copy(text: "axycd", selecting: 0..<0)
        trail.stop()
        #expect(page.text == "axycd")
        #expect(trail.positions == [1, 2, 3].map { NSRange(location: $0, length: 0) }, "\(trail.story)")
        await page.close()
    }

    /// The page can write more than `maxlength` allows, and then the user can still take something away (#487).
    @Test("The cursor stays where the user deletes from a text that is too long", arguments: TextControl.withSelection)
    func keepsCursorInTooLongText(control: TextControl) async throws {
        let page = try await Page(control)
        page.change([.setAttribute(nodeID: Page.controlID, name: "maxlength", value: "5")])
        await page.answer("Ada Lovelace", to: 0)
        await page.select(0..<0)
        await page.type("x")
        #expect(page.text == "Ada Lovelace")

        await page.select(3..<4)
        let trail = CursorTrail(try #require(page.editor))
        await page.press(.delete)
        await page.answer("AdaLovelace", to: 1)
        await page.copy(text: "AdaLovelace")
        trail.stop()
        #expect(page.text == "AdaLovelace")
        #expect(trail.positions == [NSRange(location: 3, length: 0)], "\(trail.story)")
        await page.close()
    }

    /// What the control does not take from the user leaves the cursor where it was, as in a browser (#489). The second letter is
    /// also the one next to it, so the texts alone do not say where the user has typed it.
    @Test("A letter that is refused leaves the cursor where it was", arguments: TextControl.withSelection, [
        Refusal("maxlength", "5", "x", at: 1), Refusal("maxlength", "5", "l", at: 2),
        Refusal("readonly", "true", "x", at: 1), Refusal("readonly", "true", "l", at: 2),
    ])
    func keepsCursorWithRefusedLetter(control: TextControl, refusal: Refusal) async throws {
        let page = try await Page(control)
        await page.answer("Hello", to: 0)
        page.change([.setAttribute(nodeID: Page.controlID, name: refusal.name, value: refusal.value)])
        await page.settle()
        await page.select(refusal.position..<refusal.position)

        let trail = CursorTrail(try #require(page.editor))
        await page.type(refusal.letter)
        trail.stop()
        #expect(page.text == "Hello")
        #expect(page.selection == NSRange(location: refusal.position, length: 0), "\(trail.story)")
        await page.close()
    }

    /// The texts of both look the same: only where the cursor was says which key it was.
    @Test("With `readonly`, deleting in either direction leaves the cursor where it was", arguments: TextControl.withSelection, [
        KeyEquivalent.delete, .deleteForward,
    ])
    func keepsCursorWithRefusedDeletion(control: TextControl, key: KeyEquivalent) async throws {
        let page = try await Page(control)
        await page.answer("Hello", to: 0)
        page.change([.setAttribute(nodeID: Page.controlID, name: "readonly", value: "true")])
        await page.settle()
        await page.select(2..<2)

        let trail = CursorTrail(try #require(page.editor))
        await page.press(key)
        trail.stop()
        #expect(page.text == "Hello")
        #expect(page.selection == NSRange(location: 2, length: 0), "\(trail.story)")
        await page.close()
    }

    @Test("A text that is too long leaves the cursor behind what fits of it", arguments: TextControl.withSelection)
    func keepsCursorWithRefusedText(control: TextControl) async throws {
        let page = try await Page(control)
        page.change([.setAttribute(nodeID: Page.controlID, name: "maxlength", value: "5")])
        await page.answer("Hello", to: 0)
        await page.select(1..<3)

        let trail = CursorTrail(try #require(page.editor))
        await page.insert("abc")
        trail.stop()
        // A part of a Markdown text could mean something else, so a rich text takes all or nothing.
        #expect(page.text == (control == .richTextEditor ? "Hello" : "Hablo"))
        #expect(page.selection == NSRange(location: 3, length: 0), "\(trail.story)")
        await page.close()
    }

    /// As in a browser, where a script that writes the value puts the cursor at its end.
    @Test("A letter that the page takes back puts the cursor at the end", arguments: TextControl.withSelection)
    func movesCursorWhenPageTakesBack(control: TextControl) async throws {
        let page = try await Page(control)
        await page.answer("abcd", to: 0)
        await page.select(1..<1)

        let trail = CursorTrail(try #require(page.editor))
        await page.press("x", thenApply: "abcd", to: 1)
        trail.stop()
        #expect(page.text == "abcd")
        #expect(page.selection == NSRange(location: 4, length: 0), "\(trail.story)")
        await page.close()
    }

    @Test("A new color or font leaves the cursor where the user has moved it", arguments: TextControl.withSelection, [false, true])
    func keepsCursorWithNewLook(control: TextControl, hasSelectionOfPage: Bool) async throws {
        let page = try await Page(control)
        await page.type("abcd")
        if hasSelectionOfPage { await page.answer("abcd", to: 0, selecting: 0..<2) }
        // First around the control, and then on it.
        for (id, color, size) in [(Page.parentID, "red", 30), (Page.controlID, "blue", 40)] as [(FyreNodeID, String, CGFloat)] {
            for style in ["foregroundStyle(.\(color))", "foregroundStyle(.\(color)).font(.system(size: \(size)))"] {
                await page.select(1..<1)
                page.change([.setAttribute(nodeID: id, name: "style", value: style)])
                await page.settle()
                #expect(page.selection == NSRange(location: 1, length: 0), "\(style) on \(id)")
            }
            // SwiftUI alone is also one change late in a rich text editor.
            #expect(page.fontSize == size || control == .richTextEditor)
        }
        await page.select(1..<1)
        await page.type("x")
        #expect(page.text == "axbcd")
        await page.close()
    }

    @Test("A selection leaves a composition alone", arguments: TextControl.withSelection)
    func selectsAfterComposition(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("ab")
        await page.compose("か")
        await page.answer("ab", to: 0, selecting: 0..<1)
        #expect(page.composition == "か")
        #expect(page.selection == NSRange(location: 3, length: 0))
        #expect(await page.selectionEvents() == [])

        await page.compose("")
        #expect(await waitUntil { page.selection == NSRange(location: 0, length: 1) })
        await page.close()
    }

    @Test("In a rich text editor, the positions are those in the Markdown")
    func selectsInMarkdown() async throws {
        let page = try await Page(.richTextEditor)
        await page.answer("a **bold** 👍🏽", to: 0, selecting: 4..<8)
        #expect(page.text == "a bold 👍🏽")
        #expect(page.selection == NSRange(location: 2, length: 4))

        await page.select(3..<5)
        await page.select(7..<11)
        await page.select(0..<11)
        #expect(await page.selectionEvents() == [5..<7, 11..<15, 0..<15])
        await page.close()
    }

    @Test("What the user types in a rich text editor stays as it is, and the page gets Markdown")
    func typesStars() async throws {
        let page = try await Page(.richTextEditor)
        await page.type("5*3*2")
        #expect(page.text == "5*3*2")
        #expect(await page.edits().last == Edit(#"5\*3\*2"#, revision: 5))
        #expect(await page.editSelections().last == 7..<7)

        await page.answer(#"5\*3\*2"#, to: 5)
        await page.answer(#"5\*3\*2"#, to: 0, selecting: 1..<4)
        #expect(page.text == "5*3*2")
        #expect(page.selection == NSRange(location: 1, length: 2))
        await page.close()
    }

    @Test("A click into a rich text editor changes nothing, however the page writes its Markdown", arguments: [
        "__a__ _b_", "a ![b](c)", "* a\n* <b>b</b>",
    ])
    func keepsMarkdownOfThePage(markdown: String) async throws {
        let page = try await Page(.richTextEditor)
        await page.answer(markdown, to: 0)
        let text = page.text
        await page.select(1..<1)
        await page.select(0..<3)
        #expect(page.text == text)
        #expect(await page.edits() == [])
        await page.close()
    }

    @Test("A picture stays in a rich text for as long as its words", arguments: [
        (8..<8, "x", "Here is x![a map](/map.png)."), (13..<13, "x", "Here is ![a map](/map.png)x."), (11..<11, "x", "Here is ![a mxap](/map.png)."),
        (0..<0, "x", "xHere is ![a map](/map.png)."), (9..<13, "x", "Here is ![ax](/map.png)."), (8..<13, "x", "Here is x."),
    ])
    func keepsPictures(selection: Range<Int>, typed: String, markdown: String) async throws {
        let page = try await Page(.richTextEditor)
        await page.answer("Here is ![a map](/map.png).", to: 0)
        #expect(page.text == "Here is a map.")
        await page.select(selection)
        await page.type(typed)
        let edits = await page.edits()
        #expect(edits == [Edit(markdown, revision: 1)])
        await page.close()
    }

    @Test("A picture inside of a link stays in a rich text, too", arguments: [
        (0..<0, "xOur shop: [![a map](/map.png)](/shop)."), (13..<13, "Our shop: [![a mxap](/map.png)](/shop)."),
        (16..<16, "Our shop: [![a map](/map.png)](/shop).x"), (10..<15, "Our shop: [x](/shop)."),
    ])
    func keepsLinkedPictures(selection: Range<Int>, markdown: String) async throws {
        let page = try await Page(.richTextEditor)
        await page.answer("Our shop: [![a map](/map.png)](/shop).", to: 0)
        #expect(page.text == "Our shop: a map.")
        await page.select(selection)
        await page.type("x")
        let edits = await page.edits()
        #expect(edits == [Edit(markdown, revision: 1)])
        await page.close()
    }

    @Test("Links and pictures keep their titles in a rich text", arguments: [
        (0..<0, #"x[Terms](/terms "Valid from May") ![a map](/map.png 'Here')."#), (3..<3, #"[Terxms](/terms "Valid from May") ![a map](/map.png 'Here')."#),
        (8..<8, #"[Terms](/terms "Valid from May") ![a xmap](/map.png 'Here')."#),
    ])
    func keepsTitles(selection: Range<Int>, markdown: String) async throws {
        let page = try await Page(.richTextEditor)
        await page.answer(#"[Terms](/terms "Valid from May") ![a map](/map.png 'Here')."#, to: 0)
        #expect(page.text == "Terms a map.")
        await page.select(selection)
        await page.type("x")
        let edits = await page.edits()
        #expect(edits == [Edit(markdown, revision: 1)])
        await page.close()
    }

    @Test("The words of a link keep their formats in a rich text")
    func keepsFormatsInLink() async throws {
        let page = try await Page(.richTextEditor)
        await page.answer("Read [the **new** `terms`](/terms)", to: 0)
        #expect(page.text == "Read the new terms")
        await page.select(0..<0)
        await page.type("x")
        let edits = await page.edits()
        #expect(edits == [Edit("xRead [the **new** `terms`](/terms)", revision: 1)])
        await page.close()
    }

    @Test("Code in a link that the user pastes stays code")
    func pastesCodeInLink() async throws {
        let text = NSMutableAttributedString(string: "Call ", attributes: [.link: "/start"])
        text.append(NSAttributedString(string: "start", attributes: [.link: "/start", .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)]))
        let clipboard = Clipboard([text])
        defer { clipboard.close() }
        let page = try await Page(.richTextEditor)
        page.editor?.paste(nil)
        await page.settle()
        #expect(await page.edits().last?.text == "[Call `start`](/start)")
        await page.close()
    }

    @Test("Each of several equal pictures stays in a rich text")
    func keepsEqualPictures() async throws {
        let page = try await Page(.richTextEditor)
        await page.answer("![star](/star.png)![star](/star.png) of 5", to: 0)
        #expect(page.text == "starstar of 5")
        await page.select(13..<13)
        await page.type("x")
        let edits = await page.edits()
        #expect(edits == [Edit("![star](/star.png)![star](/star.png) of 5x", revision: 1)])
        await page.close()
    }

    @Test("A picture goes with its words to another place, and a copy of some letters is only a text")
    func movesPicture() async throws {
        let clipboard = Clipboard()
        defer { clipboard.close() }
        let page = try await Page(.richTextEditor)
        await page.answer("![a map](/map.png) here", to: 0)
        await page.select(2..<5)
        page.editor?.copy(nil)
        await page.select(10..<10)
        page.editor?.paste(nil)
        await page.settle()
        let copied = await page.edits().last?.text
        #expect(copied == "![a map](/map.png) heremap")

        await page.select(0..<5)
        page.editor?.cut(nil)
        await page.select(8..<8)
        page.editor?.paste(nil)
        await page.settle()
        let moved = await page.edits().last?.text
        #expect(moved == " heremap![a map](/map.png)")
        await page.close()
    }

    @Test("A pasted text looks at once as it does when the page opens again")
    func pastesOnlyMarkdown() async throws {
        let text = NSMutableAttributedString(string: "big ", attributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.red])
        text.append(NSAttributedString(string: "bold ", attributes: [.font: NSFont.boldSystemFont(ofSize: 9), .underlineStyle: 1]))
        text.append(NSAttributedString(string: "gone", attributes: [.strikethroughStyle: 1, .backgroundColor: NSColor.yellow]))
        let clipboard = Clipboard([text])
        defer { clipboard.close() }
        let style = [Page.controlID: "font(.system(size: 20))"]
        let page = try await Page(.richTextEditor, styles: style)
        page.editor?.paste(nil)
        await page.settle()
        #expect(page.text == "big bold gone")
        #expect(await page.edits().last?.text == "big **bold** ~~gone~~")
        let looks = page.looks
        await page.close()

        let opened = try await Page(.richTextEditor, styles: style)
        await opened.answer("big **bold** ~~gone~~", to: 0)
        #expect(opened.looks == looks)
        await opened.close()
    }

    @Test("The menus of the system only change what Markdown can hold")
    func choosesFormats() async throws {
        final class Red: NSObject { @objc let color = NSColor.red }
        // Here, every text is bold and has the font of code.
        let page = try await Page(.richTextEditor, styles: [Page.controlID: "font(.system(size: 20, weight: .bold, design: .monospaced))"])
        await page.answer("some words", to: 0)
        await page.select(0..<4)
        let looks = page.looks
        page.editor?.underline(nil)
        page.editor?.changeColor(Red())
        await page.settle()
        #expect(page.looks == looks)
        #expect(await page.edits() == [])

        page.add(.italicFontMask)
        await page.settle()
        #expect(await page.edits() == [Edit("*some* words", revision: 1)])
        await page.close()
    }

    @Test("A secure field says nothing about its selection")
    func keepsSelectionOfPassword() async throws {
        let page = try await Page(.secureField)
        await page.type("ab")
        await page.press(.leftArrow)
        #expect(await page.selectionEvents() == [])
        #expect(await page.editSelections() == [nil, nil])
        await page.close()
    }

    @Test("Return submits once", arguments: [TextControl.textField, .secureField])
    func submitsOnce(control: TextControl) async throws {
        let page = try await Page(control, styles: [Page.rootID: "onSubmit(action: submitted)"])
        await page.type("a")
        await page.press(.return)

        #expect(await page.customEvents() == [
            .customEvent(nodeID: Page.controlID, name: "submit", detailJSON: "{}", isFromUser: true),
            .customEvent(nodeID: Page.rootID, name: "submitted", detailJSON: "{}", isFromUser: true)
        ])
        // The second edit ends the first one.
        #expect(await page.edits() == [Edit("a", revision: 1), Edit("a", revision: 2)])
        await page.close()
    }

    @Test("Return starts one new line in a text editor")
    func startsNewLine() async throws {
        let page = try await Page(.textEditor, styles: [Page.rootID: "onSubmit(action: submitted)"])
        await page.type("a")
        await page.press(.return)

        #expect(page.text == "a\n")
        #expect(await page.edits() == [Edit("a", revision: 1), Edit("a\n", revision: 2)])
        #expect(await page.customEvents().isEmpty)
        await page.close()
    }

    @Test("Only one of the parents that listen for Return hears it", arguments: TextControl.allCases)
    func reportsKeyOnce(control: TextControl) async throws {
        let style = "onKeyPress(.return, action: pressed)"
        let page = try await Page(control, styles: [
            Page.rootID: style, Page.parentID: style, Page.controlID: style
        ])
        await page.type("a")
        await page.press(.return)

        #expect(await page.customEvents().count == 1)
        #expect(await page.edits() == [Edit("a", revision: 1)])
        await page.close()
    }

    @Test("Twenty answers and a change next to it leave the field alone", arguments: TextControl.allCases)
    func keepsTheField(control: TextControl) async throws {
        let page = try await Page(control)
        let field = try #require(page.field)
        page.change([.insertSubtree(
            parentID: Page.parentID,
            previousSiblingID: nil,
            node: FyreSubtreeNode(id: 30, kind: .element, tagName: "Divider")
        )])

        var text = ""
        for (index, letter) in "abcdefghijklmnopqrst".enumerated() {
            await page.type("\(letter)")
            text.append(letter)
            await page.answer(text, to: UInt64(index + 1))
        }
        #expect(page.text == text)
        #expect(page.field === field)
        #expect(page.editor != nil)
        await page.close()
    }

    @Test("An answer with the same text leaves the selection alone", arguments: TextControl.allCases)
    func acceptsTheSameText(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("abcd")
        page.editor?.setSelectedRange(NSRange(location: 1, length: 2))

        await page.answer("abcd", to: 4)
        #expect(page.text == "abcd")
        #expect(page.selection == NSRange(location: 1, length: 2))
        await page.close()
    }

    @Test("An answer to an older edit leaves newer typing alone", arguments: TextControl.allCases)
    func ignoresOlderAnswers(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("abc")

        await page.answer("a", to: 1)
        await page.answer("corrected", to: 2)
        #expect(page.text == "abc")
        #expect(page.selection == NSRange(location: 3, length: 0))

        await page.type("d")
        #expect(page.text == "abcd")
        await page.close()
    }

    @Test("A text the engine sets by itself shows, also during typing", arguments: TextControl.allCases)
    func showsWhatTheEngineSets(control: TextControl) async throws {
        let page = try await Page(control, hasFocus: false)
        await page.answer("before", to: 0)
        #expect(page.text == "before")

        await page.focus()
        await page.press(.delete)
        await page.type("abc")
        await page.answer("during", to: 0)
        #expect(page.text == "during")

        await page.type("!")
        #expect(page.text == "during!")
        await page.close()
    }

    @Test("A prompt that changes shows, although the text stays", arguments: [TextControl.textField, .secureField])
    func showsNewPrompt(control: TextControl) async throws {
        let page = try await Page(control)
        page.change([.setAttribute(nodeID: Page.controlID, name: "prompt", value: "Name")])
        #expect(await waitUntil { page.prompt == "Name" })
        await page.close()
    }

    @Test("A correction shows", arguments: TextControl.allCases)
    func showsCorrections(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("abcd")
        await page.answer("ABCD", to: 4)
        #expect(page.text == "ABCD")

        await page.type("!")
        #expect(page.text == "ABCD!")
        #expect(await page.edits().last == Edit("ABCD!", revision: 5))
        await page.close()
    }

    @Test("A correction to a text that was typed before shows", arguments: TextControl.allCases, [4, 0] as [UInt64])
    func showsCorrectionsToEarlierText(control: TextControl, revision: UInt64) async throws {
        let page = try await Page(control)
        await page.type("abcd")
        await page.answer("abc", to: revision)
        #expect(page.text == "abc")
        await page.close()
    }

    @Test("A value attribute says nothing about the text", arguments: TextControl.allCases)
    func ignoresTheAttribute(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("ab")
        page.change([.setAttribute(nodeID: Page.controlID, name: "value", value: "page")])
        await page.settle()
        #expect(page.text == "ab")
        await page.close()
    }

    @Test("A full copy of the page keeps the field, the focus and the numbers", arguments: TextControl.allCases)
    func survivesCopy(control: TextControl) async throws {
        let page = try await Page(control)
        let field = try #require(page.field)
        await page.type("abc")
        await page.press(.leftArrow)
        await page.answer("abc", to: 3)

        await page.copy(text: "abc")
        #expect(page.field === field)
        #expect(page.text == "abc")
        #expect(page.selection == NSRange(location: 2, length: 0))

        await page.type("d")
        await page.answer("late", to: 1)
        #expect(page.text == "abdc")
        #expect(await page.edits().last == Edit("abdc", revision: 4))

        page.leave()
        #expect(await waitUntil { page.isFocusGone })
        await page.close()
    }

    @Test("A full copy of the page changes the text once the engine has answered", arguments: TextControl.allCases)
    func takesTextFromCopy(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("abc")
        await page.answer("abc", to: 2)
        await page.copy(text: "ab")
        #expect(page.text == "abc")

        await page.answer("abc", to: 3)
        await page.copy(text: "ab")
        #expect(page.text == "ab")
        await page.close()
    }

    @Test("A full copy of the page brings an answer that got lost", arguments: TextControl.allCases)
    func takesLostAnswerFromCopy(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("abc")
        await page.copy(text: "ABC", answering: 3)
        #expect(page.text == "ABC")

        await page.type("d")
        await page.copy(text: "ABC", answering: 3)
        #expect(page.text == "ABCd")
        #expect(await page.edits().last == Edit("ABCd", revision: 4))
        await page.close()
    }

    @Test("A letter that the engine takes back at once goes away", arguments: TextControl.allCases)
    func takesBackAtOnce(control: TextControl) async throws {
        let page = try await Page(control)
        await page.answer("abc", to: 0)
        await page.press("d", thenApply: "abc", to: 1)
        #expect(page.text == "abc")
        #expect(await page.edits().count == 1)
        await page.close()
    }

    // An input method cannot compose in a secure field.
    @Test("The page gets every change of a word, and its answers leave the word alone", arguments: TextControl.withSelection, [true, false])
    func sendsComposition(control: TextControl, isNewest: Bool) async throws {
        let page = try await Page(control)
        await page.type("ab")

        await page.compose("か")
        await page.answer(isNewest ? "abか" : "ab", to: isNewest ? 3 : 2)
        #expect(page.text == "abか")
        #expect(page.composition == "か")
        await page.insert("仮")
        #expect(page.text == "ab仮")

        await page.compose("か")
        await page.answer(isNewest ? "ab仮か" : "ab仮", to: isNewest ? 5 : 4)
        #expect(page.text == "ab仮か")
        #expect(page.composition == "か")
        await page.compose("")
        #expect(page.text == "ab仮")

        let texts = ["a", "ab", "abか", "ab仮", "ab仮か", "ab仮"]
        #expect(await page.edits() == zip(texts, 1...).map { Edit($0, revision: $1) })
        await page.close()
    }

    @Test("The page hears which word the user composes", arguments: TextControl.withSelection)
    func reportsComposition(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("👍🏽b")
        await page.press(.leftArrow)
        await page.compose("か")
        await page.compose("かな")
        await page.compose("仮名")
        await page.insert("仮の")
        #expect(page.text == "👍🏽仮のb")
        #expect(page.selection == NSRange(location: 6, length: 0))
        await page.compose("に")
        await page.compose("")
        #expect(page.selection == NSRange(location: 6, length: 0))

        let compositions = await page.compositions()
        #expect(compositions == [
            .ime(nodeID: Page.controlID, phase: .start, text: ""),
            .ime(nodeID: Page.controlID, phase: .update, text: "か"),
            .ime(nodeID: Page.controlID, phase: .update, text: "かな"),
            .ime(nodeID: Page.controlID, phase: .update, text: "仮名"),
            .ime(nodeID: Page.controlID, phase: .end, text: "仮の"),
            .ime(nodeID: Page.controlID, phase: .start, text: ""),
            .ime(nodeID: Page.controlID, phase: .update, text: "に"),
            .ime(nodeID: Page.controlID, phase: .cancel, text: ""),
        ])
        await page.close()
    }

    @Test("A composition starts before the first edit with its word, and ends before the last", arguments: TextControl.withSelection)
    func ordersCompositionAndEdits(control: TextControl) async throws {
        let page = try await Page(control)
        await page.compose("か")
        await page.insert("仮")

        func edit(_ text: String, _ revision: UInt64) -> FyreInputEvent {
            .editControl(
                nodeID: Page.controlID, state: .text(value: text, selectionStart: 1, selectionEnd: 1), editRevision: revision
            )
        }
        let inputs = await page.inputs().filter { $0 != .focus(nodeID: Page.controlID) }
        #expect(inputs == [
            .ime(nodeID: Page.controlID, phase: .start, text: ""),
            .ime(nodeID: Page.controlID, phase: .update, text: "か"),
            edit("か", 1),
            .ime(nodeID: Page.controlID, phase: .end, text: "仮"),
            edit("仮", 2),
        ])
        await page.close()
    }

    // No test can have a real input method. It may finish the word while the focus moves, or later, or not at all.
    @Test("When the user leaves in the middle of a word, the page gets what the user sees", arguments: [
        (.textField, .never), (.verticalTextField, .never),
        (.textEditor, .never), (.textEditor, .atOnce), (.textEditor, .later),
        (.richTextEditor, .never), (.richTextEditor, .atOnce), (.richTextEditor, .later),
    ] as [(TextControl, EndOfWord)])
    func leavesInTheMiddleOfAWord(control: TextControl, end: EndOfWord) async throws {
        let page = try await Page(control)
        await page.type("a")
        await page.compose("に")
        let editor = try #require(page.editor)
        page.leave()
        if end == .atOnce { editor.insertText("に", replacementRange: Page.atTheCursor) }
        #expect(await waitUntil { page.isFocusGone })
        if end == .later { editor.insertText("に", replacementRange: Page.atTheCursor) }
        await page.settle()
        #expect(page.text == "aに")

        let heard = await page.inputs().compactMap { input -> String? in
            switch input {
            case .ime(_, let phase, let text): "\(phase) \(text)"
            case .editControl(_, .text(let text, _, _), _, let isFinal, _): "\(isFinal ? "last edit" : "edit") \(text)"
            case .focus(let nodeID): nodeID == nil ? "blur" : "focus"
            default: nil
            }
        }
        #expect(heard == ["focus", "edit a", "start ", "update に", "edit aに", "end に", "last edit aに", "blur"])
        await page.close()
    }

    @Test("The page hears no word from a secure field")
    func keepsWordOfPassword() async throws {
        let page = try await Page(.secureField)
        await page.compose("か")
        await page.insert("仮")
        #expect(await page.compositions() == [])
        await page.close()
    }

    @Test("A correction waits for a composition, and shows if the word ends as the page knows it", arguments: TextControl.withSelection)
    func showsCorrectionAfterComposition(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("ab")
        await page.compose("か")
        await page.answer("ABか", to: 3)
        #expect(page.text == "abか")
        #expect(page.composition == "か")

        await page.insert("か")
        #expect(await waitUntil { page.text == "ABか" })
        #expect(await page.edits().last == Edit("abか", revision: 3))
        await page.close()
    }

    @Test("Another word, or none, replaces a correction that waits for the composition", arguments: TextControl.withSelection, ["仮", ""])
    func dropsCorrectionAfterComposition(control: TextControl, word: String) async throws {
        let page = try await Page(control)
        await page.type("ab")
        await page.compose("か")
        await page.answer("ABか", to: 3)
        await page.endWord(with: word)
        #expect(await waitUntil { !page.hasWaitingValue })
        await page.settle()
        #expect(page.text == "ab\(word)")
        #expect(await page.edits().last == Edit("ab\(word)", revision: 4))

        await page.answer("AB\(word)", to: 4)
        #expect(await waitUntil { page.text == "AB\(word)" })
        await page.close()
    }

    @Test("The page gets no unfinished word from a field that has a format")
    func sendsNoWordOfFormattedField() async throws {
        let page = try await Page(.numberField)
        await page.compose("１")
        #expect(await page.edits() == [])
        await page.insert("1")
        #expect(await page.edits() == [Edit("1", revision: 1)])
        await page.close()
    }

    @Test("The page can change the control in the middle of a word", arguments: TextControl.withSelection)
    func changesControlWhileComposing(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("ab")
        await page.compose("か")
        // As a page does that checks the text after each edit.
        for (name, value) in [("prompt", "x"), ("style", "foregroundStyle(.red)"), ("style", "foregroundStyle(.blue)")] {
            page.change([.setAttribute(nodeID: Page.controlID, name: name, value: value)])
            await page.settle()
        }
        #expect(page.composition == "か")
        await page.insert("か")
        await page.type("c")
        #expect(page.text == "abかc")
        #expect(await page.edits().map(\.text) == ["a", "ab", "abか", "abかc"])
        await page.close()
    }

    @Test("The page can change the control in the same moment as the user changes a word", arguments: TextControl.withSelection)
    func changesControlTogetherWithAWord(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("ab")
        for (word, color) in [("か", "red"), ("かな", "blue"), ("仮名", "red")] {
            await page.compose(word, with: "foregroundStyle(.\(color))", isFirst: word == "かな")
            #expect(page.composition == word)
            #expect(page.selection == NSRange(location: 2 + word.utf16.count, length: 0))
        }
        // The user cancels it.
        await page.compose("", with: "foregroundStyle(.blue)")
        #expect(page.text == "ab")
        #expect(await page.edits().map(\.text) == ["a", "ab", "abか", "abかな", "ab仮名", "ab"])
        await page.close()
    }

    @Test("When the page disables the control in the middle of a word, it shows what the page knows", arguments: TextControl.withSelection)
    func disablesControlWhileComposing(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("ab")
        await page.compose("か")
        page.change([.setAttribute(nodeID: Page.controlID, name: "disabled", value: "true")])
        #expect(await waitUntil { page.isFocusGone })
        for style in ["foregroundStyle(.red)", "foregroundStyle(.blue)"] {
            page.change([.setAttribute(nodeID: Page.controlID, name: "style", value: style)])
            await page.settle()
        }
        #expect(page.text == "abか")
        #expect(await page.edits().last?.text == "abか")
        await page.close()
    }

    @Test("A text that the page sets during a word shows, also if the user cancels the word", arguments: TextControl.withSelection)
    func setsTextAfterCanceledWord(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("ab")
        await page.compose("か")
        // The control has already shown this text.
        await page.answer("abか", to: 0)
        await page.endWord(with: "")
        #expect(await waitUntil { page.text == "abか" }, "\(page.text ?? "")")
        #expect(page.selection == NSRange(location: 3, length: 0))
        await page.close()
    }

    @Test("A text the engine sets by itself waits for a composition", arguments: TextControl.withSelection)
    func setsTextAfterComposition(control: TextControl) async throws {
        let page = try await Page(control)
        await page.type("ab")
        await page.compose("か")
        await page.answer("set", to: 0)
        #expect(page.text == "abか")
        #expect(page.composition == "か")

        await page.insert("仮")
        #expect(await waitUntil { page.text == "set" })
        #expect(await page.edits().last == Edit("ab仮", revision: 4))
        await page.close()
    }

    /// A `TextField` loses its focus when one in another window gets it.
    @Test("What the user does in another window does not count")
    func ignoresOtherWindows() async throws {
        var pages: [Page] = []
        for _ in 1...2 { pages.append(try await Page(.textEditor)) }
        for page in pages { await page.answer("hello", to: 0) }

        // Both windows show the same text, and each says what is selected in it.
        await pages[0].select(1..<3)
        await pages[1].select(2..<5)
        #expect(await pages[0].selectionEvents() == [1..<3])
        #expect(await pages[1].selectionEvents() == [2..<5])

        for (page, other) in [(pages[0], pages[1]), (pages[1], pages[0])] {
            await other.compose("か")
            await page.answer("set", to: 0)
            #expect(page.text == "set")
            #expect(other.composition == "か")
            await other.compose("")
        }
        for page in pages { await page.close() }
    }
}

/// An attribute that lets a text control refuse a letter.
struct Refusal: CustomTestStringConvertible {
    let name: String
    let value: String
    let letter: String
    let position: Int

    init(_ name: String, _ value: String, _ letter: String, at position: Int) {
        (self.name, self.value, self.letter, self.position) = (name, value, letter, position)
    }

    var testDescription: String { "\(letter) at \(position) with \(name)" }
}

/// When an input method finishes a word after the user has left the control.
enum EndOfWord {
    case never, atOnce, later
}

enum TextControl: String, CaseIterable {
    case textField = "TextField"
    case verticalTextField = "TextField axis=vertical"
    case secureField = "SecureField"
    case textEditor = "TextEditor"
    case richTextEditor = "TextEditor rich"

    /// SwiftUI hands over its value, and not its text.
    case numberField = "TextField format=number"

    static let allCases: [TextControl] = withSelection + [.secureField]
    static let withSelection: [TextControl] = [.textField, .verticalTextField, .textEditor, .richTextEditor]
}

private struct Edit: Equatable {
    let text: String
    let revision: UInt64

    init(_ text: String, revision: UInt64) {
        self.text = text
        self.revision = revision
    }
}

/// A page with a text control and a text next to it, in a window. The test plays the engine.
@MainActor
private final class Page {
    static let rootID: FyreNodeID = 2
    static let parentID: FyreNodeID = 3
    static let controlID: FyreNodeID = 10
    private static let neighborID: FyreNodeID = 20
    static let atTheCursor = NSRange(location: NSNotFound, length: 0)

    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let window: HostedWindow<FyreView>
    private let control: TextControl
    private let styles: [FyreNodeID: String]
    private var changes = 0

    init(_ control: TextControl, styles: [FyreNodeID: String] = [:], hasFocus: Bool = true) async throws {
        engine = FyreEngine(host: host)
        session = try await engine.openTab()
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        self.control = control
        self.styles = styles
        host.emitOps(tabID: session.id, ops: [Self.document(control, styles: styles)])
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
        #expect(await waitUntil { self.field != nil })
        if hasFocus { await focus() }
    }

    private static func document(
        _ control: TextControl,
        styles: [FyreNodeID: String],
        controlState: FyreControlState = .none
    ) -> RenderOp {
        func element(
            _ id: FyreNodeID,
            _ name: String,
            _ children: [FyreSubtreeNode] = [],
            controlState: FyreControlState = .none
        ) -> FyreSubtreeNode {
            let words = name.split(separator: " ").map(String.init)
            var attributes = Dictionary(uniqueKeysWithValues: words.dropFirst().map { word in
                let parts = word.split(separator: "=").map(String.init)
                return (parts[0], parts.count > 1 ? parts[1] : "true")
            })
            attributes["style"] = styles[id] ?? ""
            return FyreSubtreeNode(
                id: id,
                kind: .element,
                tagName: words[0],
                attributes: attributes,
                controlState: controlState,
                children: children
            )
        }
        let neighbor = element(Self.neighborID, "Text", [
            FyreSubtreeNode(id: Self.neighborID + 1, kind: .text, textValue: "0")
        ])
        let field = element(Self.controlID, control.rawValue, controlState: controlState)
        let root = element(Self.rootID, "VStack", [element(Self.parentID, "VStack", [field, neighbor])])
        return .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [root]))
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    // MARK: What the page shows

    /// The `NSTextField` or `NSTextView` of the control.
    var field: NSView? {
        var views = [window.hosting as NSView]
        while let view = views.popLast() {
            if view is NSTextField || view is NSTextView { return view }
            views += view.subviews
        }
        return nil
    }

    /// Where the keys go while the control has the focus. An `NSTextField` borrows a text view for that.
    var editor: NSTextView? {
        let editor = (field as? NSTextField)?.currentEditor() ?? field
        return editor === window.window.firstResponder ? editor as? NSTextView : nil
    }

    var text: String? {
        (editor ?? field as? NSTextView)?.string ?? (field as? NSTextField)?.stringValue
    }

    var prompt: String? {
        let field = field as? NSTextField
        return field?.placeholderAttributedString?.string ?? field?.placeholderString
    }

    var selection: NSRange? { editor?.selectedRange() }
    var fontSize: CGFloat? { ((field as? NSTextField)?.font ?? (field as? NSTextView)?.font)?.pointSize }

    /// How each character of a rich text looks. Nobody sees what a space looks like.
    var looks: [String] {
        guard let text = (editor ?? field as? NSTextView)?.textStorage else { return [] }
        return (0..<text.length).compactMap { index in
            let character = (text.string as NSString).substring(with: NSRange(location: index, length: 1))
            guard character != " " else { return nil }
            let attributes = text.attributes(at: index, effectiveRange: nil), font = attributes[.font] as? NSFont
            let colors = [attributes[.foregroundColor], attributes[.backgroundColor]].map { "\($0 ?? "no color")" }
            let lines = [attributes[.underlineStyle], attributes[.strikethroughStyle]].map { $0 as? Int ?? 0 }
            return "\(character) \(font?.fontName ?? "") \(font?.pointSize ?? 0) \(colors) \(lines)"
        }
    }

    /// What an input method is still composing.
    var composition: String? {
        guard let editor, editor.hasMarkedText() else { return nil }
        return (editor.string as NSString).substring(with: editor.markedRange())
    }

    // MARK: What the user does

    func focus() async {
        window.window.makeFirstResponder(field)
        #expect(await waitUntil { self.host.recordedInputs.contains { $0.event == .focus(nodeID: Self.controlID) } })
    }

    /// Clicks into the text of the control, a few letters after its start.
    func click() async {
        guard let field else { return }
        let place = field.convert(NSPoint(x: 30, y: field.isFlipped ? 8 : field.bounds.height - 8), to: nil)
        if field is NSTextView {
            // The app of a test is never in front, and there AppKit keeps the first click from an editor. In front, the window gives
            // the editor the focus and then the mouse.
            window.window.makeFirstResponder(field)
            mouseEvent(.leftMouseUp, at: place).map { NSApplication.shared.postEvent($0, atStart: false) }
            mouseEvent(.leftMouseDown, at: place).map(field.mouseDown)
        } else {
            window.drag(from: place, along: [])
        }
        #expect(await waitUntil { self.editor != nil })
        await settle()
    }

    private func mouseEvent(_ type: NSEvent.EventType, at place: NSPoint) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
        )
    }

    /// Leaves the control.
    func leave() {
        window.window.makeFirstResponder(nil)
    }

    /// Whether the engine has heard that no control has the focus.
    var isFocusGone: Bool {
        host.recordedInputs.contains { $0.event == .focus(nodeID: nil) }
    }

    /// Presses keys, one right after the other.
    func press(_ keys: KeyEquivalent...) async {
        for key in keys { window.press(key) }
        await settle()
    }

    /// Presses a key, and the engine answers before anything shows.
    func press(_ key: KeyEquivalent, thenApply text: String, to revision: UInt64) async {
        window.press(key)
        session.store.apply(change([setText(text, revision)]))
        await settle()
    }

    func type(_ text: String) async {
        for character in text { await press(KeyEquivalent(character)) }
    }

    /// The user selects a part of the text.
    func select(_ positions: Range<Int>) async {
        editor?.setSelectedRange(NSRange(positions))
        await settle()
    }

    /// An input method shows what it is composing. An empty text cancels that.
    func compose(_ text: String) async {
        let end = NSRange(location: text.utf16.count, length: 0)
        editor?.setMarkedText(text, selectedRange: end, replacementRange: Self.atTheCursor)
        await settle()
    }

    /// The same, and the page gives the control another style right after that, or right before it, before anything shows.
    func compose(_ text: String, with style: String, isFirst: Bool = false) async {
        let change = change([.setAttribute(nodeID: Self.controlID, name: "style", value: style)])
        if isFirst { session.store.apply(change) }
        let end = NSRange(location: text.utf16.count, length: 0)
        editor?.setMarkedText(text, selectedRange: end, replacementRange: Self.atTheCursor)
        if !isFirst { session.store.apply(change) }
        await settle()
    }

    /// An input method inserts what it has composed.
    func insert(_ text: String) async {
        editor?.insertText(text, replacementRange: Self.atTheCursor)
        await settle()
    }

    /// An input method inserts what it has composed, or nothing. The client looks right after that whether the user still
    /// composes a word, because it can do that at any moment.
    func endWord(with text: String) async {
        if text.isEmpty {
            editor?.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.atTheCursor)
        } else {
            editor?.insertText(text, replacementRange: Self.atTheCursor)
        }
        session.store.showWaitingValues()
        await settle()
    }

    /// Chooses bold or italics in the Font menu.
    func add(_ trait: NSFontTraitMask) {
        let item = NSMenuItem()
        item.tag = Int(trait.rawValue)
        NSFontManager.shared.target = editor
        NSFontManager.shared.addFontTrait(item)
    }

    // MARK: What the engine does

    /// The engine answers an edit. With revision 0 it sets the text by itself.
    func answer(
        _ text: String, to revision: UInt64, selecting positions: Range<Int>? = nil, focuses: Bool = false
    ) async {
        change([setText(text, revision, positions)] + (focuses ? [.setFocus(nodeID: Self.controlID)] : []))
        await settle()
    }

    /// The engine sends the whole page again, and with it the answer to the newest edit that it knows.
    func copy(text: String, selecting positions: Range<Int>? = nil, answering revision: UInt64? = nil) async {
        let state = FyreControlState.text(
            value: text, selectionStart: positions?.lowerBound, selectionEnd: positions?.upperBound
        )
        let document = Self.document(control, styles: styles, controlState: state)
        change([document] + (revision.map { [setText(text, $0)] } ?? []))
        await settle()
    }

    /// Whether a new value waits until the user has composed a word.
    var hasWaitingValue: Bool { !session.store.waitingValues.isEmpty }

    private func setText(_ text: String, _ revision: UInt64, _ positions: Range<Int>? = nil) -> RenderOp {
        .setControlState(
            nodeID: Self.controlID,
            state: .text(value: text, selectionStart: positions?.lowerBound, selectionEnd: positions?.upperBound),
            acknowledgedEditRevision: revision
        )
    }

    @discardableResult
    func change(_ ops: [RenderOp]) -> RenderCommit {
        host.emitOps(tabID: session.id, ops: ops)
    }

    /// Waits until everything that has happened so far shows.
    func settle() async {
        // What the first change sets off on screen is done before the second one shows.
        for _ in 0..<2 {
            changes += 1
            let text = "\(changes)"
            change([.setText(nodeID: Self.neighborID + 1, text: text)])
            #expect(await waitUntil { self.session.geometry.renderedText(for: Self.neighborID) == text })
        }
    }

    // MARK: What the client has sent

    func edits() async -> [Edit] {
        await inputs().compactMap { input in
            guard case let .editControl(Self.controlID, .text(text, _, _), revision, _, _) = input else { return nil }
            return Edit(text, revision: revision)
        }
    }

    /// The selection that came with each edit.
    func editSelections() async -> [Range<Int>?] {
        await inputs().compactMap { input in
            guard case let .editControl(Self.controlID, .text(_, start, end), _, _, _) = input else { return nil }
            return .some(start.flatMap { start in end.map { start..<$0 } })
        }
    }

    func customEvents() async -> [FyreInputEvent] {
        await inputs().filter {
            if case .customEvent(_, let name, _, _) = $0 { name != "selectionchange" } else { false }
        }
    }

    /// What the page has heard about composed words.
    func compositions() async -> [FyreInputEvent] {
        await inputs().filter { if case .ime = $0 { true } else { false } }
    }

    /// What the page has heard about the selection.
    func selectionEvents() async -> [Range<Int>] {
        await inputs().compactMap { input in
            guard case .customEvent(Self.controlID, "selectionchange", let detail?, true) = input,
                  let positions = try? JSONDecoder().decode([String: Int].self, from: Data(detail.utf8)),
                  let start = positions["selectionStart"], let end = positions["selectionEnd"] else { return nil }
            return start..<end
        }
    }

    func inputs() async -> [FyreInputEvent] {
        await settle()
        let last = FyreInputEvent.customEvent(nodeID: Self.controlID, name: "last", detailJSON: nil)
        session.dispatchCustomEvent(Self.controlID, name: "last")
        #expect(await waitUntil { self.host.recordedInputs.last?.event == last })
        return host.recordedInputs.map(\.event).filter { $0 != last }
    }
}
#endif
