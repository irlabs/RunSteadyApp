import XCTest

/// Walks through a complete (fast-forwarded) session on the watch.
final class WatchDemoUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    /// Week 2's Settle, fast-forwarded, welcome already done, zones for a 50-year-old.
    private func launch(_ overrides: [String: String] = [:]) {
        let defaults = ["inMemory": "YES", "demoStage": "1", "demoSession": "1", "timeScale": "40",
                        "welcomeDone": "YES", "demoAge": "50"]
        app.launchArguments = defaults.merging(overrides) { $1 }.sorted { $0.key < $1.key }
            .flatMap { ["-\($0.key)", $0.value] }
        app.launch()
    }

    private func waitForTarget(extra: TimeInterval = 0.4, timeout: TimeInterval = 20) {
        let over = NSPredicate(format: "label BEGINSWITH 'Over'")
        let reached = expectation(for: over, evaluatedWith: app.staticTexts["statusLabel"])
        wait(for: [reached], timeout: timeout)
        Thread.sleep(forTimeInterval: extra)
    }

    func testFullSession() {
        launch()
        let next = app.buttons["nextButton"]
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Week 2 · Settle"].exists)
        XCTAssertTrue(app.staticTexts["roleLine"].label.hasPrefix("Settle · "))
        // G7: no walk after the last run, so week 2 is 2 min shorter.
        XCTAssertEqual(app.staticTexts["startDuration"].label, "≈ 32 min")
        XCTAssertFalse(app.staticTexts["welcomeBack"].exists)
        Thread.sleep(forTimeInterval: 2.5)
        app.buttons["startButton"].tap()

        // Warm-up: start the run early, before the target is reached. The big time counts down.
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        let clock = app.staticTexts["segmentClock"]
        XCTAssertFalse(clock.label.hasPrefix("+"))
        Thread.sleep(forTimeInterval: 4)
        next.tap()

        for round in 1...6 {
            waitForTarget(extra: round == 2 ? 1.6 : 0.4) // round 2: linger past the target
            if round == 2 {
                // Past the target the big time counts up with a plus. G3: the zone is a dot, no "Z3" label.
                XCTAssertTrue(clock.label.hasPrefix("+"), clock.label)
                XCTAssertTrue(app.staticTexts["bpm"].exists)
                XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'bpm · Z'")).firstMatch.exists)
            }
            next.tap() // -> walk
            if round == 3 {
                // Pause and resume from the controls page.
                app.swipeRight()
                app.buttons["pauseButton"].tap()
                Thread.sleep(forTimeInterval: 2)
                app.swipeRight()
                app.buttons["pauseButton"].tap()
            }
            waitForTarget()
            next.tap() // -> next run (after round 6 this is an extra round)
        }

        XCTAssertTrue(app.staticTexts["roundLabel"].label.contains("extra"))
        Thread.sleep(forTimeInterval: 2.5)
        app.buttons["coolDownButton"].tap()
        waitForTarget(extra: 1)
        next.tap() // Finish

        XCTAssertTrue(app.buttons["doneButton"].waitForExistence(timeout: 5) || app.staticTexts["Steady does it!"].exists)
        Thread.sleep(forTimeInterval: 2.5)
        app.swipeUp()
        Thread.sleep(forTimeInterval: 2.5)
        app.swipeUp()
        Thread.sleep(forTimeInterval: 1.5)
        app.buttons["doneButton"].tap()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 5))
        // T4: without the phone, the watch moves on by itself: the Settle went well, so the Stretch is next.
        XCTAssertTrue(app.staticTexts["Week 2 · Stretch"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2.5)

        // The diagnostics log shows what the run did with the music (H7: a dip per cue, restored right
        // after) and the trace of the first 2 km (H8).
        let tortoise = app.otherElements["tortoise"].exists ? app.otherElements["tortoise"] : app.buttons["tortoise"]
        tortoise.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["checkPermissions"].waitForExistence(timeout: 10))
        reveal(app.buttons["logLink"]).tap()
        // Newest first: past the sync lines of the finished run to the audio and trace lines.
        let audio = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Restore' OR label BEGINSWITH 'Duck'")).firstMatch
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Now:'")).firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.5)
        for _ in 0..<8 where !(audio.exists && audio.isHittable) {
            let list = app.collectionViews.firstMatch
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(audio.exists)
        Thread.sleep(forTimeInterval: 2.5)
    }

    /// Scrolls the list until `element` sits fully below the navigation bar (the watch screen shows
    /// only a few rows). Short drags that hold before release, so the list does not fling past it.
    private func reveal(_ element: XCUIElement) -> XCUIElement {
        let list = app.collectionViews.firstMatch
        let screen = app.windows.firstMatch.frame
        func visible() -> Bool {
            element.exists && element.frame.minY >= 62 && element.frame.maxY <= screen.maxY
        }
        for _ in 0..<30 where !visible() {
            let down = element.exists && element.frame.minY < 62
            let a = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: down ? 0.45 : 0.7))
            let b = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: down ? 0.7 : 0.45))
            a.press(forDuration: 0.05, thenDragTo: b, withVelocity: .slow, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 0.6)
        }
        return element
    }

    /// Hidden diagnostics: long-press the tortoise, check permissions, try a voice, send a fake run.
    func testDiagnostics() {
        launch()
        let tortoise = app.otherElements["tortoise"].exists ? app.otherElements["tortoise"] : app.buttons["tortoise"]
        XCTAssertTrue(tortoise.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 2)
        tortoise.press(forDuration: 1.2)

        let check = app.buttons["checkPermissions"]
        XCTAssertTrue(check.waitForExistence(timeout: 10))
        check.tap()
        Thread.sleep(forTimeInterval: 1.5)

        // G2: haptic and chime checks.
        reveal(app.buttons["haptic-hapticThenChime"]).tap()
        Thread.sleep(forTimeInterval: 1)

        reveal(app.buttons["voiceLab"]).tap()
        XCTAssertTrue(app.buttons["rateToggle"].waitForExistence(timeout: 5))
        let before = app.buttons["rateToggle"].label
        app.buttons["rateToggle"].tap()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertNotEqual(app.buttons["rateToggle"].label, before)
        Thread.sleep(forTimeInterval: 1.5)
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(app.buttons["voiceLab"].waitForExistence(timeout: 5))
        reveal(app.buttons["fakeRun"]).tap()
        Thread.sleep(forTimeInterval: 1)
        reveal(app.buttons["logLink"]).tap()
        let logged = NSPredicate(format: "label CONTAINS 'Fake run' OR label CONTAINS 'Test workout' OR label CONTAINS 'Haptic'")
        XCTAssertTrue(app.staticTexts.matching(logged).firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
    }

    /// M7: a mixed session with an exercise block: block progress, the walk before the exercise drops,
    /// "+1 min" on the exercise and in the cool-down.
    func testMixWithExercise() {
        launch(["demoMix": "YES"])
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["startSummary"].label, "1 min, then 2 min exercise, then 1:30 min")
        Thread.sleep(forTimeInterval: 2)
        app.buttons["startButton"].tap()
        let next = app.buttons["nextButton"]
        let round = app.staticTexts["roundLabel"]
        let status = app.staticTexts["statusLabel"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap() // warm-up → run 1
        XCTAssertEqual(round.label, "Block 1/3 · 1/2")
        // Next up across blocks: the exercise, not a walk.
        XCTAssertEqual(status.label, "then exercise 2 min")
        XCTAssertTrue(next.label.hasPrefix("Exercise"), next.label)
        waitForTarget()
        next.tap() // → exercise
        XCTAssertEqual(round.label, "Block 2 of 3")
        XCTAssertTrue(app.buttons["plusOneMinuteButton"].exists)
        XCTAssertFalse(app.buttons["coolDownButton"].exists)
        Thread.sleep(forTimeInterval: 1.5)
        app.buttons["plusOneMinuteButton"].tap() // 2 min → 3 min
        let timeUp = expectation(for: NSPredicate(format: "label BEGINSWITH 'Time'"), evaluatedWith: status)
        wait(for: [timeUp], timeout: 20)
        Thread.sleep(forTimeInterval: 1)
        next.tap() // → run 2
        XCTAssertEqual(round.label, "Block 3/3 · 2/2")
        waitForTarget()
        app.buttons["coolDownButton"].tap()
        // The cool-down gets +1 min next to Finish.
        XCTAssertTrue(app.buttons["plusOneMinuteButton"].waitForExistence(timeout: 3))
        app.buttons["plusOneMinuteButton"].tap()
        Thread.sleep(forTimeInterval: 1.5)
        next.tap() // Finish
        XCTAssertTrue(app.buttons["doneButton"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
    }

    /// T3 / T9: the Easy after a Stretch is shown as optional; no skip button (running or not decides it).
    func testOptionalEasy() {
        launch(["demoStage": "1", "demoSession": "3", "demoOptional": "YES"])
        XCTAssertTrue(app.staticTexts["Week 2 · Easy"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["roleLine"].label, "Easy · optional")
        XCTAssertTrue(app.buttons["startButton"].exists)
        XCTAssertFalse(app.buttons["skipEasyButton"].exists)
        Thread.sleep(forTimeInterval: 3)
    }

    /// T12: the Stretch 4 days ago and no run since: the optional Easy dropped, next week's Settle is next (the watch
    /// on its own, no welcome back for this short gap).
    func testOptionalEasyDropsAfterThreeDays() {
        launch(["demoStage": "2", "demoSession": "3", "demoOptional": "YES", "demoGapDays": "4"])
        XCTAssertTrue(app.staticTexts["Week 4 · Settle"].waitForExistence(timeout: 15))
        XCTAssertNotEqual(app.staticTexts["roleLine"].label, "Easy · optional")
        XCTAssertFalse(app.staticTexts["welcomeBack"].exists)
        XCTAssertTrue(app.buttons["startButton"].exists)
        Thread.sleep(forTimeInterval: 2.5)
    }

    /// T13: week 6's test, 15 minutes non-stop: no walk prompts, straight to the cool-down; run whole, the
    /// watch moves on to the optional Easy by itself.
    func testWeekSixTest() {
        launch(["demoStage": "5", "demoSession": "2"])
        XCTAssertTrue(app.staticTexts["Week 6 · Test"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["roleLine"].label, "Test · 15 min")
        XCTAssertEqual(app.staticTexts["startSummary"].label, "15 min continuous run")
        Thread.sleep(forTimeInterval: 2.5)
        app.buttons["startButton"].tap()
        let next = app.buttons["nextButton"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap() // warm-up → the run
        XCTAssertEqual(app.staticTexts["roundLabel"].label, "Round 1 of 1")
        XCTAssertTrue(next.label.hasPrefix("Cool"), next.label)
        waitForTarget(extra: 1, timeout: 40)
        next.tap() // → cool-down, no walk
        XCTAssertTrue(app.staticTexts["roundLabel"].label == "Almost done")
        Thread.sleep(forTimeInterval: 1.5)
        next.tap() // Finish
        XCTAssertTrue(app.buttons["doneButton"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        app.buttons["doneButton"].tap()
        XCTAssertTrue(app.staticTexts["Week 6 · Easy"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["roleLine"].label, "Easy · optional")
        Thread.sleep(forTimeInterval: 2.5)
    }

    /// F15: after two weeks without a run the watch steps back a week by itself.
    func testWelcomeBackAfterAGap() {
        launch(["demoStage": "3", "demoSession": "2", "demoGapDays": "14"])
        let line = app.staticTexts["welcomeBack"]
        XCTAssertTrue(line.waitForExistence(timeout: 15))
        XCTAssertEqual(line.label, "Welcome back, it's been 2 weeks → Week 3 · Settle")
        XCTAssertTrue(app.staticTexts["Week 3 · Settle"].exists)
        Thread.sleep(forTimeInterval: 2.5)
    }

    /// F1: the first launch shows the welcome screen (Continue asks for Health and location).
    func testWelcomeScreenOnFirstLaunch() {
        launch(["welcomeDone": "NO"])
        XCTAssertTrue(app.buttons["welcomeContinue"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["startButton"].exists)
        Thread.sleep(forTimeInterval: 2)
    }
}
