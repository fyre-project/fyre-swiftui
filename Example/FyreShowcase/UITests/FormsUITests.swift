import XCTest

final class FormsUITests: ShowcaseUITestCase {
    func testTypingInTheTextField() {
        let app = open("/forms")
        let field = app.textFields.firstMatch
        expect(field, \.text, "Fyre SwiftUI")

        focusAtEnd(field)
        type(" 2030", into: field)
        expectField(field, and: "Display Name", toShow: "Fyre SwiftUI 2030", in: app)

        focusAtEnd(field)
        type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2), into: field)
        expectField(field, and: "Display Name", toShow: "Fyre SwiftUI 20", in: app)

        // Ten steps to the left of the end is just after "Fyre ".
        focusAtEnd(field)
        for _ in 1...10 {
            field.typeKey(.leftArrow, modifierFlags: [])
        }
        type("77", into: field)
        var text = "Fyre 77SwiftUI 20"
        // In a busy app, iOS 18 ignores some arrow keys, also in a plain SwiftUI field. So the cursor stops further right.
        if #unavailable(iOS 26.0), let shown = field.text, shown.contains("77"), !shown.hasSuffix("77"),
           shown.replacing("77", with: "") == "Fyre SwiftUI 20" {
            text = shown
        }
        expectField(field, and: "Display Name", toShow: text, in: app)

        focusAtEnd(field)
        field.typeText("\n")
        expect(field, \.hasKeyboardFocus, false)
        expectField(field, and: "Display Name", toShow: text, in: app)
    }

    func testTwoBackspacesAtOnce() {
        let app = open("/forms")
        let field = app.textFields.firstMatch
        focusAtEnd(field)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2))
        expectField(field, and: "Display Name", toShow: "Fyre Swift", in: app)
    }

    /// iOS puts the cursor at the start or the end of a word. The next letter shows where that is.
    func testTapIntoAText() {
        let app = open("/forms")
        let field = app.textFields.firstMatch
        expectToExist(field)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
        expect(field, \.hasKeyboardFocus, true)

        let cursor = value(nextTo: "Cursor", in: app)
        scroll(.down, to: cursor, in: app)
        let isKnown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != 'none'"), object: cursor)
        wait(for: [isKnown], timeout: timeout)
        let place = Int(cursor.label)
        scroll(.up, to: field, in: app)
        type("7", into: field)
        XCTAssertEqual(field.text?.prefix { $0 != "7" }.count, place, "\(field.text ?? "no text")")
    }

    func testKeysOfAHardwareKeyboard() {
        let app = open("/forms")
        expectToExist(app.textFields.firstMatch)
        app.typeKey("a", modifierFlags: [])
        expectLastKey("a", in: app)

        let field = app.textFields["Enter display name"]
        scroll(.up, to: field, in: app)
        focusAtEnd(field)
        field.typeKey("b", modifierFlags: .shift)
        expectField(field, and: "Display Name", toShow: "Fyre SwiftUIB", in: app)
        expectLastKey("B", in: app)

        let secureField = app.secureTextFields.firstMatch
        scroll(.up, to: secureField, in: app)
        secureField.tap()
        expect(secureField, \.hasKeyboardFocus, true)
        secureField.typeKey("c", modifierFlags: [])
        expect(secureField, \.text, "•")
        expectLastKey("B", in: app)
    }

    private func expectLastKey(_ key: String, in app: XCUIApplication) {
        scroll(.down, to: value(nextTo: "Last Key", in: app), in: app)
        expect(value(nextTo: "Last Key", in: app), \.label, key)
    }

    func testTypingInTheSecureField() {
        let app = open("/forms")
        let field = app.secureTextFields.firstMatch
        expectToExist(field)

        field.tap()
        expect(field, \.hasKeyboardFocus, true)
        type("abc123", into: field)
        expect(field, \.text, String(repeating: "•", count: 6))
        scroll(.down, to: value(nextTo: "Passphrase", in: app), in: app)
        expect(value(nextTo: "Passphrase", in: app), \.label, "6 chars")
    }

    func testBackspacesAtOnceInTheSecureField() {
        let app = open("/forms")
        let field = app.secureTextFields.firstMatch
        focusAtEnd(field)
        type("abcdef", into: field)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5))
        expect(field, \.text, "•")
    }

    func testToggle() {
        let app = open("/forms")
        let toggle = app.switches["Live Sync Enabled"]
        expect(toggle, \.text, "1")

        for (isOn, mirrored) in [("0", "false"), ("1", "true")] {
            scroll(.up, to: toggle, in: app)
            // A tap on the row does nothing: only the switch inside it flips.
            toggle.switches.firstMatch.tap()
            expect(toggle, \.text, isOn)
            scroll(.down, to: value(nextTo: "Live Sync", in: app), in: app)
            expect(value(nextTo: "Live Sync", in: app), \.label, mirrored)
        }
    }

    func testStepper() {
        let app = open("/forms")
        let stepper = app.steppers.firstMatch
        expect(stepper, \.label, "Batch Size: 3")

        for (button, batchSize) in [("Increment", "4"), ("Decrement", "3")] {
            scroll(.up, to: stepper.buttons[button], in: app)
            stepper.buttons[button].tap()
            expect(stepper, \.label, "Batch Size: \(batchSize)")
            scroll(.down, to: value(nextTo: "Batch Size", in: app), in: app)
            expect(value(nextTo: "Batch Size", in: app), \.label, batchSize)
        }
    }

    /// The server counts who signs up. If the Return key sent the form twice, it would jump over a number.
    func testReturnSendsTheFormOnce() {
        let app = open("/forms")
        let field = app.textFields["Name"]
        scroll(.down, to: field, in: app)
        focusAtEnd(field)
        type("fyre", into: field)
        field.typeText("\n")
        // The answer has the form at its top.
        expectAnswer("Please choose another name.", in: app)

        focusAtEnd(field)
        type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "Ada", into: field)
        // This is the key of a hardware keyboard. It also stands for the button "Sign Up".
        field.typeKey("\n", modifierFlags: [])
        expectAnswer("Welcome, Ada! You are member number 1.", in: app)

        focusAtEnd(field)
        type("Grace", into: field)
        field.typeText("\n")
        expectAnswer("Welcome, Grace! You are member number 2.", in: app)
    }

    func testStartAgainBringsBackWhatThePageHasWritten() {
        let app = open("/forms")
        let field = app.textFields["Name"]
        scroll(.down, to: field, in: app)
        focusAtEnd(field)
        type("Ada", into: field)
        let button = app.buttons["Start Again"]
        scroll(.down, to: button, in: app)
        button.tap()
        // An empty field gives its prompt as its value.
        expect(field, \.text, "Name")
    }

    /// The message at a wrong field must not stand in the way: the user types at once, and a tap elsewhere works at
    /// the first try.
    func testTheMessageAtAnEmptyField() {
        let app = open("/forms")
        let field = app.textFields["Name"].firstMatch
        let news = app.switches["Newsletter"].firstMatch
        let send = app.buttons["Sign Up"].firstMatch
        let message = app.staticTexts["Fill out this field."]
        scroll(.down, to: send, in: app)
        // Off, so that the end of the test can see that the page has set it back.
        news.switches.firstMatch.tap()
        expect(news, \.text, "0")
        send.tap()
        expectToExist(message)
        expect(field, \.hasKeyboardFocus, true)
        // Right below or above its field, and not under the keyboard.
        let gap = max(message.frame.minY - field.frame.maxY, field.frame.minY - message.frame.maxY)
        // The frames add up with a tiny rounding error.
        XCTAssertTrue(gap > -1 && gap < 50, "\(field.frame) \(message.frame)")
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(!keyboard.exists || message.frame.maxY <= keyboard.frame.minY, "\(keyboard.frame) \(message.frame)")
        type("A", into: field)
        expectToBeGone(message)

        type(XCUIKeyboardKey.delete.rawValue, into: field)
        field.typeText("\n")
        expectToExist(message)
        // A button above the field is on the screen with the keyboard up. The switch below it is not.
        app.buttons["Reset All Controls"].firstMatch.tap()
        expectToBeGone(message)
        scroll(.down, to: news, in: app)
        expect(news, \.text, "1")
    }

    private func expectAnswer(_ text: String, in app: XCUIApplication) {
        expectToExist(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch)
    }

    /// Types one key and waits for the field to change before the next. Of keys that follow each
    /// other at once, one can be lost: see `testTwoBackspacesAtOnce`.
    private func type(_ keys: String, into field: XCUIElement) {
        for key in keys {
            let before = field.text ?? ""
            field.typeText(String(key))
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", before), object: field)
            wait(for: [changed], timeout: timeout)
        }
    }

    /// A tap on the right puts the cursor after the last character. On iOS 18, XCTest takes the whole row for the field,
    /// but at its very edge a tap does nothing.
    private func focusAtEnd(_ field: XCUIElement) {
        expectToExist(field)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        expect(field, \.hasKeyboardFocus, true)
    }

    /// Checks the field, then what the engine received, and scrolls back.
    private func expectField(_ field: XCUIElement, and label: String, toShow text: String, in app: XCUIApplication) {
        expect(field, \.text, text)
        let mirrored = value(nextTo: label, in: app)
        scroll(.down, to: mirrored, in: app)
        expect(mirrored, \.label, text)
        scroll(.up, to: field, in: app)
        expect(field, \.text, text)
    }
}

extension XCUIElement {
    var text: String? { value as? String }

    var hasKeyboardFocus: Bool { value(forKey: "hasKeyboardFocus") as? Bool ?? false }
}
