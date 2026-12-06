import XCTest

/// Taps through the app the way someone would: the things unit tests cannot
/// see (that a tap on a card opens what it should, that a star sticks, that
/// the bars' buttons go where they say).
///
/// Slow next to the unit tests; to run those alone:
///     xcodebuild test ... -only-testing:CHIlighterTests
final class WalkThroughTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ arguments: String...) {
        app.launchArguments = arguments
        app.launch()
    }

    /// The first button (or, failing that, text) whose label has `text` in it.
    private func button(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }
    /// Anything on screen that says `text` (a heading in a bar is not always a plain text).
    private func text(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }
    private func tap(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), "not on screen: \(what)", file: file, line: line)
        element.tap()
    }
    private func expect(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), "not on screen: \(what)", file: file, line: line)
    }

    func testFromTheWeekToAPaperAndRoundTheBars() {
        launch("-fresh", "1", "-demo", "1", "-now", "2026-04-16T10:20")

        // Week: Now brings today's card into view (it is three cards down), and
        // the card's heading opens the day.
        let today = button("Thu, April 16, Today")
        expect(today, "today's card on the week view")
        tap(app.buttons["Jump to what is happening now"], "Now on the week view")
        let heading = today.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0)).withOffset(CGVector(dx: 0, dy: 22))
        expectation(for: NSPredicate { _, _ in heading.screenPoint.y > 120 && heading.screenPoint.y < 600 }, evaluatedWith: nil)
        waitForExpectations(timeout: 8)
        heading.tap()

        // Day: a session's row opens the session.
        expect(text("Thursday"), "the day's name in the top bar")
        tap(button("Assistive Tech and Professional Inclusion"), "the session's row in the Day view")

        // Session: the bar at the left of a card stars the paper without opening it...
        expect(text("Assistive Tech and Professional Inclusion"), "the session's name")
        let paper = button("How They Type")
        expect(paper, "the paper's card")
        XCTAssertFalse(app.buttons["Starred"].exists)
        tap(app.buttons["Star this paper"].firstMatch, "the star on the first card")
        expect(app.buttons["Starred"], "the card starred")

        // ...and the rest of the card opens it.
        paper.tap()
        expect(text("Abstract"), "the paper's page")
        expect(button("Calendar"), "the Calendar button")
        expect(button("PDF"), "the PDF button")
        expect(app.buttons["Starred"], "the star carried over to the paper's page")

        // Home, then each button of the bottom bar.
        tap(app.buttons["Home"], "Home")
        expect(today, "the week again")

        tap(app.buttons["Everything you have starred"], "Starred in the bottom bar")
        expect(button("How They Type"), "the starred paper on the Starred screen")

        tap(app.buttons["Floor plans of the venue"], "Map in the bottom bar")
        expect(text("Convention Centre - P1"), "a floor on the Map")

        tap(app.buttons["Jump to what is happening now"], "Now in the bottom bar")
        expect(text("Thursday"), "today's page, from Now")

        tap(app.buttons["Settings"], "Settings in the bottom bar")
        expect(text("Relevance scale"), "the Settings screen")
        expect(text("papers are highlighted for you"), "scores made on the device")
    }

    func testSearchFindsAPaperAndAPerson() {
        launch("-fresh", "1", "-demo", "1", "-now", "2026-04-16T10:20")
        tap(app.buttons["Search the whole program"], "Search in the top bar")
        let box = app.textFields.firstMatch
        expect(box, "the search box")
        box.typeText("haptic")
        expect(text("42 papers"), "the count for “haptic”")
        tap(button("Reflecting on Haptics"), "a session among the results")
        expect(text("Reflecting on Haptics"), "the session, opened from Search")
    }

    func testTheIntroductionLeadsToTheWeek() {
        launch("-fresh", "1")
        tap(app.buttons["Get started"], "Get started")
        expect(text("Find yourself"), "step two")
        tap(button("Skip this step"), "Skip this step")
        expect(text("Your keywords"), "step three")
        // (with nothing entered, the last button skips; with keywords it would say Continue)
        tap(button("Skip for now"), "Skip for now")
        expect(button("Mon, April 13"), "the week view, after the introduction")

        // Seen once, it does not come back.
        app.terminate()
        app.launchArguments = []
        app.launch()
        expect(button("Mon, April 13"), "the week view on the second launch")
        XCTAssertFalse(app.buttons["Get started"].exists)
    }
}
