import XCTest

final class CounterUITests: ShowcaseUITestCase {
    func testButtonsChangeTheNumberAndTheStatus() {
        let app = open(testArgument: "--controls-test")
        // The number has no name of its own: it is the text below the title and the subtitle.
        let texts = app.scrollViews.firstMatch.staticTexts
        let number = texts.element(boundBy: 2)
        let status = texts.element(boundBy: 3)
        expect(number, \.label, "0")
        expect(status, \.label, "Ready - 0 interactions")

        let steps = [
            ("+1", "1", "1 interaction"),
            ("+10", "11", "2 interactions"),
            ("-1", "10", "3 interactions"),
            ("-10", "0", "4 interactions"),
            ("+1", "1", "5 interactions")
        ]
        for (button, value, count) in steps {
            app.buttons[button].tap()
            expect(number, \.label, value)
            expect(status, \.label, "Synced via RenderCommit - \(count)")
        }

        app.buttons["Reset"].tap()
        expect(number, \.label, "0")
        expect(status, \.label, "Ready - 0 interactions")
    }
}
