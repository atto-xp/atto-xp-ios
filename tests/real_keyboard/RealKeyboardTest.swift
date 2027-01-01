import XCTest

/// Types on the Simulator's own Japanese keyboard, which leaves a word unfinished while it
/// offers conversions. A smoke script can't show this, because it stands in for the keyboard.
@MainActor
final class RealKeyboardTest: XCTestCase {
    private let app = XCUIApplication()

    private func shows(_ typed: String, _ others: String...) {
        let field = app.textFields.firstMatch
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if field.value as? String == typed, others.allSatisfy({ app.staticTexts[$0].exists }) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        let texts = app.staticTexts.allElementsBoundByIndex.map(\.label)
        XCTFail("wanted \(typed) and \(others), got \(field.value ?? "nothing") and \(texts)")
    }

    private func tap(_ key: String) {
        let button = app.keyboards.keys[key]
        XCTAssertTrue(button.waitForExistence(timeout: 30), "no key \(key) in \(app.debugDescription)")
        button.tap()
    }

    /// A press ends the unfinished word. A keyboard that isn't told would send the whole
    /// word again with the next letter.
    func testPressInTheMiddleOfAWord() {
        continueAfterFailure = false
        app.launch()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 60))
        app.textFields.firstMatch.tap()
        for key in ["k", "a", "s", "a"] { tap(key) }
        shows("かさ", "Hi かさ!")
        // The keyboard offers conversions only for a word that isn't finished.
        XCTAssertTrue(app.cells["傘"].waitForExistence(timeout: 20), "the word is finished already")
        app.buttons["Count"].tap()
        shows("かさ", "pressed=1")
        XCTAssertTrue(app.cells["傘"].waitForNonExistence(timeout: 20), "the press didn't finish the word")
        for key in ["k", "a"] { tap(key) }
        shows("かさか", "Hi かさか!", "pressed=1")
    }
}
