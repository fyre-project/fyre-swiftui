import XCTest

final class FormsUITests: ShowcaseUITestCase {
    func testTypingInTheTextField() {
        let app = open("/forms")
        let field = app.textFields.firstMatch
        expect(field, \.text, "Fyre SwiftUI")

        focusAtEnd(field)
        field.typeText(" 2030")
        expectField(field, and: "Display Name", toShow: "Fyre SwiftUI 2030", in: app)

        // One Backspace only: of two in a row, the second is sometimes lost.
        focusAtEnd(field)
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        expectField(field, and: "Display Name", toShow: "Fyre SwiftUI 203", in: app)

        // Eleven steps to the left of the end is just after "Fyre ".
        focusAtEnd(field)
        for _ in 1...11 {
            field.typeKey(.leftArrow, modifierFlags: [])
        }
        field.typeText("7")
        expectField(field, and: "Display Name", toShow: "Fyre 7SwiftUI 203", in: app)

        focusAtEnd(field)
        expect(field, \.hasKeyboardFocus, true)
        field.typeText("\n")
        expect(field, \.hasKeyboardFocus, false)
        expectField(field, and: "Display Name", toShow: "Fyre 7SwiftUI 203", in: app)
    }

    func testTypingInTheSecureField() {
        let app = open("/forms")
        let field = app.secureTextFields.firstMatch
        expectToExist(field)

        field.tap()
        field.typeText("abc123")
        expect(field, \.text, String(repeating: "•", count: 6))
        scroll(.down, to: value(nextTo: "Passphrase", in: app), in: app)
        expect(value(nextTo: "Passphrase", in: app), \.label, "6 chars")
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
            scroll(.up, to: stepper, in: app)
            stepper.buttons[button].tap()
            expect(stepper, \.label, "Batch Size: \(batchSize)")
            scroll(.down, to: value(nextTo: "Batch Size", in: app), in: app)
            expect(value(nextTo: "Batch Size", in: app), \.label, batchSize)
        }
    }

    /// A tap at the right edge puts the cursor after the last character.
    private func focusAtEnd(_ field: XCUIElement) {
        expectToExist(field)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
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
