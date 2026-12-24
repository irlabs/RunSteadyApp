import XCTest

/// Phase DR on seeded history, with a stand-in for the server that refuses the second report.
final class ReportsUITests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ extra: [String] = []) {
        continueAfterFailure = false
        app.launchArguments = ["-demoSeed", "YES", "-demoReports", "YES"] + extra
        app.launch()
    }

    private func text(_ id: String) -> String {
        let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
        for _ in 0..<4 where !element.exists { app.swipeUp() }
        XCTAssertTrue(element.waitForExistence(timeout: 5), id)
        return element.label
    }

    /// Waits until the element's text satisfies `condition`.
    private func wait(_ id: String, _ what: String, _ condition: @escaping (String) -> Bool) {
        let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
        let done = expectation(for: NSPredicate { _, _ in element.exists && condition(element.label) }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 15), .completed,
                       "\(what): \(element.exists ? element.label : "not there")")
    }

    private func openDiagnostics() {
        let title = app.staticTexts["appTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        title.press(forDuration: 1.2)
        // Below the coach's section (PX1).
        XCTAssertTrue(app.staticTexts["Coach allowed"].waitForExistence(timeout: 5))
        let status = app.descendants(matching: .any).matching(identifier: "reportsStatus").firstMatch
        for _ in 0..<3 where !status.waitForExistence(timeout: 1) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(status.exists)
    }

    private var toggle: XCUIElement { app.switches["reportsSwitch"].switches.firstMatch }

    private func flip() {
        (toggle.exists ? toggle : app.switches["reportsSwitch"]).tap()
    }

    /// The backlog goes oldest first, one refused report doesn't hold up the rest, off deletes, on again resends.
    func testBacklogConsentAndOptOut() {
        launch(["-demoReportsReject", "2"])
        openDiagnostics()
        // 7 seeded check-ins with a report, the oldest past three weeks and gone.
        XCTAssertEqual(text("reportsStatus"), "6 reports, 6 unsent, 0 rejected")
        XCTAssertEqual(text("reportsDemoLog"), "nothing sent")

        flip()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@",
            "Turning this on also sends your reports from the last 3 weeks.")).firstMatch.waitForExistence(timeout: 5))
        app.buttons["reportsCancel"].tap()
        XCTAssertEqual(text("reportsDemoLog"), "nothing sent")

        flip()
        app.buttons["reportsAgree"].tap()
        wait("reportsStatus", "backlog") { $0 == "6 reports, 0 unsent, 1 rejected" }
        let sent = text("reportsDemoLog").split(separator: "\n").map { $0.split(separator: " ") }
        XCTAssertEqual(sent.map { $0[2] }, ["200", "422", "200", "200", "200", "200"])
        XCTAssertEqual(sent.map { $0[1] }, sent.map { $0[1] }.sorted()) // by day, oldest first

        flip()
        wait("reportsDemoLog", "opt-out") { $0.hasSuffix("delete 200") }
        XCTAssertEqual(text("reportsStatus"), "6 reports, 5 unsent, 1 rejected")
    }

    /// One report per check-in, at the choice; nothing for a check-in that is closed without one.
    func testACheckInMakesOneReportAtTheChoice() {
        launch()
        app.buttons["checkInButton"].tap()
        answerQuestions()
        let use = app.buttons["useSuggestionButton"]
        XCTAssertTrue(use.waitForExistence(timeout: 20))
        app.buttons["checkInClose"].tap()
        openDiagnostics()
        XCTAssertEqual(text("reportsStatus"), "6 reports, 6 unsent, 0 rejected")
        app.buttons["Done"].tap()

        app.buttons["chooseNextButton"].tap()
        XCTAssertTrue(use.waitForExistence(timeout: 20))
        use.tap()
        XCTAssertTrue(app.staticTexts["Week 3 · Settle"].waitForExistence(timeout: 5))
        openDiagnostics()
        XCTAssertEqual(text("reportsStatus"), "7 reports, 7 unsent, 0 rejected")
    }

    /// From History, with the switch off: consent first, then the reports and the feedback go.
    func testReportAProblemFromHistory() {
        launch()
        XCTAssertTrue(app.buttons["checkInButton"].waitForExistence(timeout: 15))
        app.tabBars.buttons["History"].tap()
        // The newest run has no check-in, so no report and no way to report a problem with it.
        app.buttons["sessionRow"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Check in with Steady"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["reportProblem"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons.matching(identifier: "sessionRow").element(boundBy: 1).tap()
        let report = app.buttons["reportProblem"]
        for _ in 0..<4 where !report.isHittable { app.swipeUp() }
        report.tap()
        let field = app.descendants(matching: .any).matching(identifier: "problemField").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["This doesn't change your plan or the coach. It helps us fix the app."].exists)
        XCTAssertFalse(app.buttons["problemSend"].isEnabled)
        field.tap()
        field.typeText("Expected week 3 already")

        app.buttons["problemSend"].tap()
        XCTAssertTrue(app.staticTexts["A diagnostics report is sent with this run's feedback. Turn on coach feedback?"]
            .waitForExistence(timeout: 5))
        app.buttons["reportsCancel"].tap() // keeps the text
        XCTAssertTrue(app.buttons["problemSend"].waitForExistence(timeout: 5))
        app.buttons["problemSend"].tap()
        app.buttons["reportsAgree"].tap()
        wait("reportProblemStatus", "sent") { $0 == "Reported. Thank you!" }

        app.tabBars.buttons["Today"].tap()
        openDiagnostics()
        wait("reportsStatus", "all sent") { $0 == "6 reports, 0 unsent, 0 rejected · 1 feedback, 0 unsent" }
        let log = text("reportsDemoLog").split(separator: "\n")
        XCTAssertEqual(log.count, 7)
        XCTAssertTrue(log.last?.hasPrefix("feedback ") == true) // after the reports
    }

    private func answerQuestions() {
        let slider = app.descendants(matching: .any).matching(identifier: "effortSlider").firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.4)
        app.buttons["effortDone"].tap()
        app.buttons["comfort-yes"].tap()
        let none = app.buttons["complaint-none"]
        XCTAssertTrue(none.waitForExistence(timeout: 5))
        none.tap()
        for _ in 0..<2 {
            Thread.sleep(forTimeInterval: 1)
            let skip = app.buttons["reason-skip"]
            guard skip.exists else { break }
            skip.tap()
        }
    }
}
