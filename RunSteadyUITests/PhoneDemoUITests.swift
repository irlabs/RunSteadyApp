import XCTest

/// Walks through the phone experience with seeded history: check-in, suggestion,
/// manual schedule, plan and history.
final class PhoneDemoUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-demoSeed", "YES"]
        app.launch()
    }

    private func pause(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    func testFullExperience() {
        // Today
        XCTAssertTrue(app.buttons["checkInButton"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Week 2"].exists)
        XCTAssertTrue(app.staticTexts["of 10"].exists)
        XCTAssertTrue(app.staticTexts["heroRoleLine"].label.hasPrefix("Easy · "))
        XCTAssertTrue(app.staticTexts["checkInToMoveOn"].exists) // no check-in, no move
        pause(2.5)
        app.swipeUp()
        pause(1.5)
        app.swipeDown()
        pause(1)

        // Check-in chat
        app.buttons["checkInButton"].tap()
        pause(2)
        // Effort slider (G5): starts empty, a tap does nothing, a drag to an easy 3 ("Great") sets it.
        let slider = app.descendants(matching: .any).matching(identifier: "effortSlider").firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        // H2: "Next" keeps its room from the start, but can't be used before a drag.
        let done = app.buttons["effortDone"]
        XCTAssertFalse(done.exists && done.isEnabled)
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        pause(0.8)
        XCTAssertFalse(done.exists && done.isEnabled)
        let sliderFrame = slider.frame
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.4)
        XCTAssertTrue(done.waitForExistence(timeout: 3))
        XCTAssertTrue(done.isEnabled)
        // H2: "Next" appeared in room kept for it; the slider stayed under the finger.
        XCTAssertEqual(slider.frame.minY, sliderFrame.minY, accuracy: 0.5)
        pause(1.2)
        app.buttons["effortDone"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '3 · '")).firstMatch.waitForExistence(timeout: 3))
        pause(1.5)
        // A typed answer instead of a button (F12): counts as no tap, goes to the coach. Nothing sore in it: an
        // injury note the coach extracts would hold the step-up this walkthrough takes (J3).
        let typed = app.textFields["typedAnswerField"]
        XCTAssertTrue(typed.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["comfort-yes"].exists)
        typed.tap()
        typed.typeText("Yes, could chat all the way")
        app.buttons["typedAnswerSend"].tap()
        // T6: complaints, 1–10 with faces. A slide shows the scale; "None" answers.
        let complaints = app.descendants(matching: .any).matching(identifier: "complaintSlider").firstMatch
        XCTAssertTrue(complaints.waitForExistence(timeout: 5))
        pause(1)
        complaints.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: complaints.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.6)
        XCTAssertTrue(app.buttons["complaintDone"].isEnabled)
        pause(1.2)
        app.buttons["complaint-none"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == 'None'")).firstMatch.waitForExistence(timeout: 3))
        // Up to two "what happened?" questions about how the run differed from the plan.
        for _ in 0..<2 {
            pause(1.5)
            let skip = app.buttons["reason-skip"]
            guard skip.exists else { break }
            let feltGood = app.buttons["reason-feltGood"]
            (feltGood.exists ? feltGood : skip).tap()
        }
        // H10: closed while Steady is still writing the wrap-up. The answers are saved, so Today
        // keeps the card and the reopened check-in gets the wrap-up when it arrives.
        pause(0.6)
        app.buttons["checkInClose"].tap()
        let choose = app.buttons["chooseNextButton"]
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Week 2 · Easy"].exists) // next session not changed yet
        pause(2)
        choose.tap()
        // H4: the next session is pinned at the bottom with its buttons; the conversation ends above it.
        // The typed answer's note extraction comes before the wrap-up.
        let use = app.buttons["useSuggestionButton"]
        XCTAssertTrue(use.waitForExistence(timeout: 45))
        let pinned = app.otherElements["pinnedSuggestion"]
        XCTAssertTrue(pinned.exists)
        XCTAssertGreaterThan(pinned.frame.minY, app.frame.midY - 120) // at the bottom of the screen
        pause(3)
        let field = app.textFields["chatField"]
        field.tap()
        field.typeText("Felt easy, so I did an extra round.")
        app.buttons["chatSend"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == 'Felt easy, so I did an extra round.'"))
            .firstMatch.exists)
        pause(4)
        use.tap() // applies it and closes the check-in

        // Today now shows the accepted next step: next week's Settle. J4: the last run was minutes ago, so the rest line stands
        // where the watch line ("On your watch", G9) would be.
        XCTAssertTrue(app.staticTexts["Week 3"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Week 3 · Settle"].exists)
        XCTAssertFalse(app.buttons["chooseNextButton"].exists)
        let rest = app.staticTexts["restLine"]
        XCTAssertTrue(rest.waitForExistence(timeout: 5))
        XCTAssertTrue(rest.label.hasPrefix("Rest day • wait until "))
        XCTAssertFalse(app.staticTexts["watchPlanLine"].exists)
        pause(2.5)

        // Manual schedule overrides the plan
        app.buttons["editScheduleButton"].tap()
        pause(1.5)
        app.buttons["runPlus"].tap(); pause(0.5)
        app.buttons["runPlus"].tap(); pause(0.5)
        app.buttons["walkMinus"].tap(); pause(0.5)
        app.buttons["roundsMinus"].tap(); pause(1.2)
        // M6: blocks. An exercise block, then another run-walk block after it.
        app.buttons["addExerciseBlock"].tap(); pause(1)
        app.buttons["addRunWalkBlock"].tap(); pause(1)
        XCTAssertTrue(app.buttons["exercise-1Plus"].exists)
        XCTAssertTrue(app.buttons["run-2Plus"].exists)
        app.swipeUp(); pause(1)
        app.buttons["saveScheduleButton"].tap()
        XCTAssertTrue(app.staticTexts["Manual"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS ', then 5 min exercise, then '"))
            .firstMatch.waitForExistence(timeout: 3))
        pause(2)
        // H1: the plan's suggestion sits collapsed *above* the manual schedule: reason on tap, then ignore.
        let why = app.staticTexts["Why?"]
        XCTAssertTrue(why.waitForExistence(timeout: 5))
        XCTAssertLessThan(app.otherElements["compactSuggestion"].frame.minY, app.buttons["editScheduleButton"].frame.minY)
        XCTAssertFalse(app.staticTexts["suggestionReason"].exists)
        why.tap()
        XCTAssertTrue(app.staticTexts["suggestionReason"].waitForExistence(timeout: 3))
        pause(2)
        XCTAssertEqual(app.buttons["keepMineButton"].label, "Ignore")
        app.buttons["keepMineButton"].tap()
        pause(1)
        XCTAssertFalse(app.buttons["keepMineButton"].exists)
        // Editing the manual schedule again doesn't bring it back.
        app.buttons["editScheduleButton"].tap()
        pause(1)
        app.buttons["runPlus"].tap()
        app.swipeUp(); pause(0.8)
        app.buttons["saveScheduleButton"].tap()
        pause(1.5)
        XCTAssertFalse(app.buttons["keepMineButton"].exists)
        pause(1)

        // Plan: ten weeks, each with its Settle, Stretch and optional Easy.
        app.tabBars.buttons["Plan"].tap()
        // Role and detail share one line: "Easy · optional  4 × 2 min run / 2 min walk".
        XCTAssertTrue(planRow("Easy · optional").waitForExistence(timeout: 5))
        pause(2)
        app.swipeUp()
        pause(1.5)
        app.swipeUp()
        pause(1.5)
        app.swipeUp()
        XCTAssertTrue(planRow("Test  15 min continuous run").exists)
        pause(1.5)
        app.swipeUp()
        app.swipeUp()
        XCTAssertTrue(planRow("Goal  30 min continuous run").exists)
        pause(2)

        // History and detail. M10: the seeded playground run, a mix with an exercise block.
        app.tabBars.buttons["History"].tap()
        pause(2)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'min exercise'")).firstMatch
            .waitForExistence(timeout: 5))
        app.buttons.matching(identifier: "sessionRow").firstMatch.tap()
        pause(2)
        app.swipeUp()
        pause(2.5)
        app.swipeUp()
        pause(2)

        // Coach notes: the sore-knee note from the seeded history (resolved)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["coachNotesButton"].waitForExistence(timeout: 5))
        app.buttons["coachNotesButton"].tap()
        XCTAssertTrue(app.staticTexts["Left knee a bit stiff afterwards."].waitForExistence(timeout: 5))
        pause(2.5)
    }

    /// J2: after a long typed answer, the next question comes into view (it stayed below the bottom bar).
    func testLongTypedAnswerKeepsTheNextQuestionInView() {
        XCTAssertTrue(app.buttons["checkInButton"].waitForExistence(timeout: 15))
        app.buttons["checkInButton"].tap()
        let slider = app.descendants(matching: .any).matching(identifier: "effortSlider").firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["effortDone"].waitForExistence(timeout: 3))
        app.buttons["effortDone"].tap()
        XCTAssertTrue(app.buttons["comfort-yes"].waitForExistence(timeout: 3))
        app.buttons["comfort-yes"].tap()
        let typed = app.textFields["typedAnswerField"]
        XCTAssertTrue(typed.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["complaint-none"].waitForExistence(timeout: 3))
        typed.tap()
        typed.typeText("Both shins feel tight on the outside, a bit like yesterday, and my left knee was stiff on the "
            + "stairs this morning. Nothing sharp, but I notice it when I walk down. The calves are fine though.")
        app.buttons["typedAnswerSend"].tap()
        // The next question (T16): how bad, on the slider that wasn't moved.
        let slide = app.descendants(matching: .any).matching(identifier: "complaintSlider").firstMatch
        XCTAssertTrue(howBad.waitForExistence(timeout: 5))
        XCTAssertTrue(slide.exists)
        pause(1.5)
        let questions = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH '?'")).allElementsBoundByIndex
        let latest = questions.max { $0.frame.minY < $1.frame.minY }
        XCTAssertNotNil(latest)
        guard let latest else { return }
        // Fully above the answer buttons, below the navigation bar.
        XCTAssertLessThanOrEqual(latest.frame.maxY, slide.frame.minY)
        XCTAssertGreaterThanOrEqual(latest.frame.minY, app.navigationBars.firstMatch.frame.maxY)
        pause(1.5)
    }

    /// H9: a run cut short: the same session comes around again, so the check-in ends with a confirm: "OK".
    func testCheckInEndsWithOK() {
        app.terminate()
        app.launchArguments = ["-demoSeed", "YES", "-demoSameNext", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["checkInButton"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Week 2 · Settle"].exists)
        pause(1.5)
        app.buttons["checkInButton"].tap()
        let slider = app.descendants(matching: .any).matching(identifier: "effortSlider").firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["effortDone"].waitForExistence(timeout: 3))
        pause(0.8)
        app.buttons["effortDone"].tap()
        pause(1)
        app.buttons["comfort-yes"].tap()
        pause(1)
        XCTAssertTrue(app.buttons["complaint-none"].waitForExistence(timeout: 3))
        app.buttons["complaint-none"].tap()
        for _ in 0..<2 {
            pause(1.2)
            let skip = app.buttons["reason-skip"]
            guard skip.exists else { break }
            skip.tap()
        }
        let ok = app.buttons["confirmNextButton"]
        XCTAssertTrue(ok.waitForExistence(timeout: 45))
        XCTAssertFalse(app.buttons["useSuggestionButton"].exists)
        XCTAssertTrue(app.otherElements["confirmNextCard"].staticTexts["Week 2 · Settle"].exists)
        pause(3)
        ok.tap()
        // Back on Today: the session is locked in, nothing left to choose.
        XCTAssertTrue(app.staticTexts["Week 2 · Settle"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["chooseNextButton"].exists)
        XCTAssertFalse(app.buttons["checkInButton"].exists)
        XCTAssertFalse(app.staticTexts["checkInToMoveOn"].exists)
        pause(3)
    }

    /// T3: week 2's Stretch was yesterday: the Easy after it is optional.
    func testOptionalEasy() {
        launch("-demoOptionalEasy")
        XCTAssertTrue(app.staticTexts["Week 2 · Easy"].waitForExistence(timeout: 15))
        // T3: the Easy after the Stretch is optional: it counts within 3 days, after that the plan moves on by
        // itself. No skip button.
        XCTAssertTrue(app.staticTexts["optionalEasyChip"].exists || app.staticTexts["Easy · optional"].exists)
        let line = app.staticTexts["optionalEasyLine"]
        XCTAssertTrue(line.exists)
        XCTAssertTrue(line.label.hasSuffix("after that it's on to week 3."), line.label)
        XCTAssertFalse(app.buttons["skipEasyButton"].exists)
        pause(3)
    }

    /// T13: the week-6 test: ran it whole (filled in from the watch), the talk test, complaints; then the
    /// benchmark on Today.
    func testTestCheckIn() {
        app.terminate()
        app.launchArguments = ["-demoSeed", "YES", "-demoTest", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["checkInButton"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Week 6 · Test"].exists)
        pause(2)
        app.buttons["checkInButton"].tap()
        let whole = app.buttons["whole-yes"]
        XCTAssertTrue(whole.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Your watch counted 14:10, without a pause.'"))
            .firstMatch.exists)
        pause(2)
        whole.tap()
        let talk = app.buttons["talk-fewWords"]
        XCTAssertTrue(talk.waitForExistence(timeout: 3))
        pause(1.5)
        talk.tap()
        XCTAssertTrue(app.buttons["complaint-none"].waitForExistence(timeout: 3))
        pause(1.5)
        app.buttons["complaint-none"].tap()
        for _ in 0..<2 {
            pause(1.2)
            let skip = app.buttons["reason-skip"]
            guard skip.exists else { break }
            skip.tap()
        }
        let use = app.buttons["useSuggestionButton"]
        let ok = app.buttons["confirmNextButton"]
        XCTAssertTrue(use.waitForExistence(timeout: 45) || ok.exists)
        pause(3)
        (use.exists ? use : ok).tap()
        let benchmark = app.otherElements["benchmarkCard"].exists ? app.otherElements["benchmarkCard"]
            : app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Week 6 test · 14 min'")).firstMatch
        XCTAssertTrue(benchmark.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Week 6 · Easy"].exists)
        pause(1)
        app.swipeUp()
        pause(2.5)
    }

    /// T12: the week-6 test "not yet" (stopped after 10 minutes): an Easy first, then the test again.
    func testTestNotYet() {
        app.terminate()
        app.launchArguments = ["-demoSeed", "YES", "-demoTest", "YES", "-demoTestShort", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["checkInButton"].waitForExistence(timeout: 15))
        app.buttons["checkInButton"].tap()
        let notYet = app.buttons["whole-no"]
        XCTAssertTrue(notYet.waitForExistence(timeout: 5))
        pause(1.5)
        notYet.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == 'Not quite'")).firstMatch.waitForExistence(timeout: 3))
        let talk = app.buttons["talk-outOfBreath"]
        XCTAssertTrue(talk.waitForExistence(timeout: 3))
        pause(1)
        talk.tap()
        XCTAssertTrue(app.buttons["complaint-none"].waitForExistence(timeout: 3))
        app.buttons["complaint-none"].tap()
        skipReasons()
        let use = app.buttons["useSuggestionButton"]
        XCTAssertTrue(use.waitForExistence(timeout: 45))
        XCTAssertTrue(app.otherElements["pinnedSuggestion"].staticTexts["Week 6 · Easy"].exists)
        pause(2.5)
        use.tap()
        // Today: the Easy, optional, then the test again; no benchmark for a test not passed.
        XCTAssertTrue(app.staticTexts["Week 6 · Easy"].waitForExistence(timeout: 5))
        let line = app.staticTexts["optionalEasyLine"]
        XCTAssertTrue(line.exists)
        XCTAssertTrue(line.label.hasSuffix("after that it's the Test again."), line.label)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Week 6 test · '")).firstMatch.exists)
        pause(2)
    }

    /// T12 / T6: complaints of 4 after an Easy: that Easy again, not optional (the demo's latest run is week 2's Easy).
    func testComplaintFourRepeatsTheEasy() {
        checkIn(complaint: 4, value: "4, Noticeable", answer: "😐 4 · Noticeable")
        // The Easy is already the plan: an OK.
        let ok = app.buttons["confirmNextButton"]
        XCTAssertTrue(ok.waitForExistence(timeout: 45))
        XCTAssertTrue(app.otherElements["confirmNextCard"].staticTexts["Week 2 · Easy"].exists)
        pause(2.5)
        ok.tap()
        XCTAssertTrue(app.staticTexts["Week 2 · Easy"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["optionalEasyLine"].exists)
        pause(2)
    }

    /// T12 / T6: complaints of 5–6 after an Easy: the Easy of one week earlier.
    func testComplaintFiveIsTheEasyOfTheWeekBefore() {
        checkIn(complaint: 5, value: "5, Holds me back", answer: "😕 5 · Holds me back")
        acceptPinned("Week 1 · Easy")
        XCTAssertTrue(app.staticTexts["Week 1"].exists)
        XCTAssertFalse(app.staticTexts["optionalEasyLine"].exists)
        pause(2)
    }

    /// T12 / T6: complaints of 7 or more: back to week 1. Week 1's Settle has week 2's Easy's intervals (8 × 1 / 2),
    /// so it is applied without asking and the check-in ends with an OK.
    func testComplaintSevenIsBackToWeekOne() {
        checkIn(complaint: 7, value: "7, A lot", answer: "😣 7 · A lot")
        let ok = app.buttons["confirmNextButton"]
        XCTAssertTrue(ok.waitForExistence(timeout: 45))
        XCTAssertTrue(app.otherElements["confirmNextCard"].staticTexts["Week 1 · Settle"].exists)
        XCTAssertFalse(app.buttons["useSuggestionButton"].exists)
        pause(2.5)
        ok.tap()
        XCTAssertTrue(app.staticTexts["Week 1 · Settle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Week 1"].exists)
        pause(2)
    }

    /// T16: the slider moved, then text typed and sent: the slider's score counts (4 repeats the Easy; "none"
    /// would go on to week 3).
    func testTypedComplaintKeepsTheSlider() {
        openComplaintQuestion()
        slideComplaint(to: 4, value: "4, Noticeable")
        typeAnswer("Tendons better, not pain-free yet")
        XCTAssertTrue(app.staticTexts["😐 4 · Noticeable"].waitForExistence(timeout: 3))
        XCTAssertFalse(howBad.exists)
        skipReasons()
        XCTAssertTrue(app.buttons["confirmNextButton"].waitForExistence(timeout: 45))
        XCTAssertTrue(app.otherElements["confirmNextCard"].staticTexts["Week 2 · Easy"].exists)
        pause(1.5)
    }

    /// T16: only text, the slider not moved: the check-in asks how bad it is and waits for the score.
    func testTypedComplaintAsksForTheScore() {
        openComplaintQuestion()
        typeAnswer("Tendons better, not pain-free yet")
        XCTAssertTrue(howBad.waitForExistence(timeout: 3))
        pause(1)
        XCTAssertFalse(app.buttons["reason-skip"].exists)
        XCTAssertTrue(app.buttons["complaint-none"].exists)
        slideComplaint(to: 4, value: "4, Noticeable")
        app.buttons["complaintDone"].tap()
        XCTAssertTrue(app.staticTexts["😐 4 · Noticeable"].waitForExistence(timeout: 3))
        skipReasons()
        XCTAssertTrue(app.buttons["confirmNextButton"].waitForExistence(timeout: 45))
        XCTAssertTrue(app.otherElements["confirmNextCard"].staticTexts["Week 2 · Easy"].exists)
        pause(1.5)
    }

    /// T17: the complaint question names the open injury note, Steady doesn't ask about it again, and no complaints
    /// close it at once.
    func testComplaintQuestionAnswersTheInjuryNote() {
        app.terminate()
        app.launchArguments = ["-demoSeed", "YES", "-demoInjury", "YES"]
        app.launch()
        openComplaintQuestion()
        let named = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Last time'"))
        XCTAssertTrue(app.staticTexts["Any complaints? Last time: Tendons sore. How is that now?"].exists)
        XCTAssertEqual(named.count, 1)
        pause(1.5)
        app.buttons["complaint-none"].tap()
        skipReasons()
        // The note is closed, so it no longer holds the step up to week 3.
        let use = app.buttons["useSuggestionButton"]
        XCTAssertTrue(use.waitForExistence(timeout: 45))
        XCTAssertTrue(app.otherElements["pinnedSuggestion"].staticTexts["Week 3 · Settle"].exists)
        XCTAssertLessThanOrEqual(named.count, 1)
        pause(1.5)
        use.tap()
        XCTAssertTrue(use.waitForNonExistence(timeout: 5)) // the sheet is gone, so the tab bar takes the tap
        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.buttons["coachNotesButton"].waitForExistence(timeout: 5))
        app.buttons["coachNotesButton"].tap()
        XCTAssertTrue(app.staticTexts["Tendons sore"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Resolved'")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Steady remembers'")).firstMatch.exists)
        pause(1.5)
    }

    /// An open injury note and a 2: the session comes once more, and the note stays open.
    func testComplaintTwoRepeatsWithAnInjuryNote() {
        launch("-demoInjury")
        openComplaintQuestion()
        slideComplaint(to: 2, value: "2, Barely")
        app.buttons["complaintDone"].tap()
        skipReasons()
        XCTAssertTrue(app.buttons["confirmNextButton"].waitForExistence(timeout: 45))
        XCTAssertTrue(app.otherElements["confirmNextCard"].staticTexts["Week 2 · Easy"].exists)
        pause(1.5)
    }

    // MARK: Phase PX (`DemoCoach` stands in for the server)

    /// PX7: a note in a chat message counts before Steady answers: the card holds the step up, and the reply names the
    /// session the card shows.
    func testChatNoteChangesTheCardBeforeTheReply() {
        launch("-demoCoach", "on")
        openComplaintQuestion()
        XCTAssertTrue(app.textFields["typedAnswerField"].exists)
        app.buttons["complaint-none"].tap()
        skipReasons()
        XCTAssertTrue(app.buttons["useSuggestionButton"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.otherElements["pinnedSuggestion"].staticTexts["Week 3 · Settle"].exists)
        pause(2)
        chat("My knee hurts a bit now I sit down")
        XCTAssertTrue(app.buttons["confirmNextButton"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.otherElements["confirmNextCard"].staticTexts["Week 2 · Easy"].exists)
        XCTAssertTrue(text(containing: "Next is week 2's Easy.").waitForExistence(timeout: 10))
        pause(3)
    }

    /// PX8: without the coach there are no text fields. "Something hurts" reopens the slider, and the card follows.
    func testWithoutCoachSomethingHurts() {
        launch("-demoCoach", "notAllowed")
        openComplaintQuestion()
        XCTAssertFalse(app.textFields["typedAnswerField"].exists)
        app.buttons["complaint-none"].tap()
        skipReasons()
        XCTAssertTrue(app.buttons["useSuggestionButton"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.otherElements["pinnedSuggestion"].staticTexts["Week 3 · Settle"].exists)
        XCTAssertTrue(app.staticTexts["noCoachLine"].exists)
        XCTAssertFalse(app.textFields["chatField"].exists)
        XCTAssertFalse(app.buttons["tryAgain"].exists)
        XCTAssertFalse(app.buttons["itsOver"].exists) // no open note
        pause(2)
        app.buttons["moreAboutCoach"].tap()
        XCTAssertTrue(app.staticTexts["The AI coach"].waitForExistence(timeout: 3))
        pause(4)
        app.buttons["coachInfoClose"].tap()
        XCTAssertTrue(app.buttons["somethingHurts"].waitForExistence(timeout: 3))
        pause(1)
        // None after all: nothing changes.
        app.buttons["somethingHurts"].tap()
        pause(1)
        app.buttons["complaint-none"].tap()
        XCTAssertTrue(app.staticTexts["OK, nothing changes."].waitForExistence(timeout: 3))
        XCTAssertTrue(app.otherElements["pinnedSuggestion"].staticTexts["Week 3 · Settle"].waitForExistence(timeout: 3))
        pause(1)
        app.buttons["somethingHurts"].tap()
        slideComplaint(to: 5, value: "5, Holds me back")
        app.buttons["complaintDone"].tap()
        XCTAssertTrue(app.staticTexts["😕 5 · Holds me back"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.otherElements["pinnedSuggestion"].staticTexts["Week 1 · Easy"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["itsOver"].exists) // it was just said to hurt
        pause(3)
        app.buttons["useSuggestionButton"].tap()
        XCTAssertTrue(app.staticTexts["Week 1 · Easy"].waitForExistence(timeout: 5))
        pause(1.5)
    }

    /// PX8: "It's over" closes the open injury note after a question, and the step up it held is back.
    func testWithoutCoachItsOver() {
        launch("-demoInjury", "YES", "-demoCoach", "notAllowed")
        openComplaintQuestion()
        slideComplaint(to: 2, value: "2, Barely")
        app.buttons["complaintDone"].tap()
        skipReasons()
        XCTAssertTrue(app.buttons["confirmNextButton"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.otherElements["confirmNextCard"].staticTexts["Week 2 · Easy"].exists)
        pause(2)
        app.buttons["itsOver"].tap()
        let alert = app.alerts["Close the note?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        XCTAssertTrue(alert.staticTexts["“Tendons sore”"].exists)
        pause(2)
        alert.buttons["Close it"].tap()
        XCTAssertTrue(text(containing: "I've closed the note. Next up: Week 3 · Settle").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["useSuggestionButton"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["itsOver"].exists)
        pause(2.5)
    }

    /// PX8: a chat message that gets no answer stays, with "Try again".
    func testChatTriesAgain() {
        launch("-demoCoach", "failsOnce")
        openComplaintQuestion()
        app.buttons["complaint-none"].tap()
        skipReasons()
        XCTAssertTrue(app.buttons["useSuggestionButton"].waitForExistence(timeout: 20))
        chat("That went well")
        let again = app.buttons["tryAgain"]
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["That went well"].exists)
        XCTAssertTrue(app.staticTexts["noCoachLine"].label.hasPrefix("Steady can't chat right now."))
        XCTAssertFalse(app.textFields["chatField"].exists)
        pause(2)
        // Also after closing and opening the check-in.
        app.buttons["checkInClose"].tap()
        XCTAssertTrue(app.buttons["chooseNextButton"].waitForExistence(timeout: 5))
        app.buttons["chooseNextButton"].tap()
        XCTAssertTrue(again.waitForExistence(timeout: 5))
        pause(1)
        again.tap()
        XCTAssertTrue(text(containing: "Good to hear.").waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["chatField"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'That went well'")).count, 1)
        pause(1.5)
    }

    /// PX8: offline, and a limit reached in the middle of a chat.
    func testCoachUnavailable() {
        launch("-demoCoach", "offline")
        openComplaintQuestion()
        XCTAssertFalse(app.textFields["typedAnswerField"].exists)
        app.buttons["complaint-none"].tap()
        skipReasons()
        XCTAssertTrue(app.buttons["useSuggestionButton"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["noCoachLine"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tryAgain"].exists)
        XCTAssertFalse(app.buttons["moreAboutCoach"].exists) // offline: nothing to explain
        pause(2)

        launch("-demoCoach", "limit")
        openComplaintQuestion()
        app.buttons["complaint-none"].tap()
        skipReasons()
        XCTAssertTrue(app.buttons["useSuggestionButton"].waitForExistence(timeout: 20))
        chat("One more question")
        XCTAssertTrue(app.staticTexts["noCoachLine"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["noCoachLine"].label.hasPrefix("That's all the chat for today."))
        XCTAssertFalse(app.buttons["tryAgain"].exists)
        XCTAssertTrue(app.buttons["somethingHurts"].exists)
        pause(1.5)
    }

    /// PX1, PX5–PX7: the real `ProxyCoach` against `server/scripts/serve.py` on this Mac (CLAUDE.md, "Coach end to end").
    /// Skipped without `TEST_RUNNER_COACH_E2E`: `notAllowed` or `allowed`, as the server has this Simulator's coach id.
    func testCoachEndToEnd() throws {
        guard let mode = ProcessInfo.processInfo.environment["COACH_E2E"] else { throw XCTSkip("needs a local server") }
        launch("-demoCoach", "server")
        let id = coachID(allowed: mode == "allowed" ? "Yes" : "No")
        XCTAssertNotNil(UUID(uuidString: id), id)
        print("COACH_ID=\(id)")
        // Kept: the same one after a relaunch.
        launch("-demoCoach", "server")
        XCTAssertEqual(coachID(allowed: mode == "allowed" ? "Yes" : "No"), id)

        openComplaintQuestion()
        XCTAssertEqual(app.textFields["typedAnswerField"].exists, mode == "allowed")
        app.buttons["complaint-none"].tap()
        skipReasons()
        XCTAssertTrue(app.buttons["useSuggestionButton"].waitForExistence(timeout: 30))
        guard mode == "allowed" else {
            XCTAssertTrue(app.staticTexts["noCoachLine"].label.contains("part of the AI coach"))
            XCTAssertTrue(app.buttons["moreAboutCoach"].exists)
            return
        }
        XCTAssertTrue(text(containing: "[scripted by the server]").exists)
        pause(2)
        // Away and back: the app asks the status again (a line in the server's log).
        XCUIDevice.shared.press(.home)
        pause(2)
        app.activate()
        chat("My knee hurts a bit now I sit down")
        XCTAssertTrue(app.buttons["confirmNextButton"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.otherElements["confirmNextCard"].staticTexts["Week 2 · Easy"].exists)
        // The facts that went with the reply named the session on the card.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS 'My knee hurts' AND label CONTAINS 'week 2 of 10, the Easy'")).firstMatch.waitForExistence(timeout: 15))
        pause(3)
    }

    /// The id on the diagnostics screen, once the server has answered.
    private func coachID(allowed: String) -> String {
        let title = app.staticTexts["appTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        title.press(forDuration: 1.2)
        let id = app.staticTexts["coachID"]
        XCTAssertTrue(id.waitForExistence(timeout: 5))
        let row = app.descendants(matching: .any).matching(identifier: "coachAllowed")
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", allowed, allowed)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "coach allowed: \(allowed)")
        pause(2)
        let label = id.label
        app.buttons["Done"].tap()
        return label
    }

    private func chat(_ message: String) {
        let field = app.textFields["chatField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(message)
        app.buttons["chatSend"].tap()
        XCTAssertTrue(app.staticTexts[message].waitForExistence(timeout: 3))
    }

    private func text(containing part: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    // MARK: Phase RF

    private func launch(_ demo: String, _ value: String = "YES", _ extra: String...) {
        app.terminate()
        app.launchArguments = ["-demoSeed", "YES", demo, value] + extra
        app.launch()
    }

    /// Two runs in a row as much as next week's Stretch: the card offers to skip ahead. Keep mine is the normal plan,
    /// not the session just run.
    func testSkipAheadOffer() {
        launch("-demoAhead")
        answerOnToday()
        let card = app.otherElements["pinnedSuggestion"]
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        XCTAssertTrue(card.staticTexts["Skip ahead"].exists)
        XCTAssertTrue(card.staticTexts["Week 4 · Settle"].exists)
        XCTAssertTrue(card.staticTexts["suggestionAlternative"].label.hasPrefix("Keep mine: Week 3 · Settle"))
        pause(2)
        card.staticTexts["Why?"].tap()
        XCTAssertTrue(app.staticTexts["suggestionReason"].waitForExistence(timeout: 3))
        pause(3.5)
        app.buttons["useSuggestionButton"].tap()
        XCTAssertTrue(app.staticTexts["Week 4 · Settle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Week 4"].exists)
        pause(2.5)
    }

    /// Two runs in a row far too short: a week back is offered; Keep mine stays.
    func testWeekBackOffer() {
        launch("-demoBack")
        answerOnToday()
        let card = app.otherElements["pinnedSuggestion"]
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        XCTAssertTrue(card.staticTexts["A week back"].exists)
        XCTAssertTrue(card.staticTexts["Week 1 · Settle"].exists)
        card.staticTexts["Why?"].tap()
        pause(3.5)
        app.buttons["keepMineButton"].tap()
        XCTAssertTrue(app.staticTexts["Week 2 · Settle"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["chooseNextButton"].exists)
        pause(2)
    }

    /// Keep mine on the step up: the runner stays on the session they had.
    func testKeepMine() {
        launch("-demoOpenRun", "NO")
        answerOnToday()
        let keep = app.buttons["keepMineButton"]
        XCTAssertTrue(keep.waitForExistence(timeout: 20))
        keep.tap()
        XCTAssertTrue(app.staticTexts["Week 2 · Easy"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["checkInButton"].exists)
        XCTAssertFalse(app.otherElements["compactSuggestion"].exists)
        pause(1.5)
    }

    /// Two runs without a check-in. The latest first; the older one's, after it, is saved and changes nothing.
    func testLateCheckInOnAnOlderRun() {
        launch("-demoLate")
        answerOnToday()
        let use = app.buttons["useSuggestionButton"]
        XCTAssertTrue(use.waitForExistence(timeout: 20))
        pause(1.5)
        use.tap()
        XCTAssertTrue(app.staticTexts["Week 2 · Easy"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["checkInButton"].exists)
        pause(1.5)
        app.tabBars.buttons["History"].tap()
        app.buttons.matching(identifier: "sessionRow").element(boundBy: 1).tap()
        let checkIn = app.buttons["Check in with Steady"]
        for _ in 0..<4 where !checkIn.isHittable { app.swipeUp() }
        pause(1.5)
        checkIn.tap()
        answerQuestions(complaint: 5, value: "5, Holds me back")
        let ok = app.buttons["confirmNextButton"]
        XCTAssertTrue(ok.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'already checked in on a newer run'")).firstMatch.exists)
        XCTAssertTrue(app.otherElements["confirmNextCard"].staticTexts["Week 2 · Easy"].exists)
        pause(3)
        ok.tap()
        XCTAssertTrue(ok.waitForNonExistence(timeout: 5))
        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.staticTexts["Week 2 · Easy"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["optionalEasyLine"].exists)
        pause(2)
    }

    /// Two weeks off: the plan stepped back by itself, and says so. Nothing to tap.
    func testWelcomeBack() {
        launch("-demoGapDays", "14")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS \"It's been 2 weeks\""))
            .firstMatch.waitForExistence(timeout: 15) || app.otherElements["welcomeBackCard"].exists)
        XCTAssertTrue(app.staticTexts["Week 2 · Settle"].exists)
        XCTAssertFalse(app.buttons["useSuggestionButton"].exists)
        pause(3.5)
    }

    func testWelcomeBackAfterMonths() {
        launch("-demoGapDays", "100")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Nice to see you back after such a long time!'"))
            .firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Week 1 · Settle"].exists)
        pause(3.5)
    }

    private func answerOnToday() {
        XCTAssertTrue(app.buttons["checkInButton"].waitForExistence(timeout: 15))
        pause(1.5)
        app.buttons["checkInButton"].tap()
        answerQuestions()
    }

    /// An easy effort, comfortable, and complaints ("None" without a score).
    private func answerQuestions(complaint: Int = 1, value: String = "") {
        let effort = app.descendants(matching: .any).matching(identifier: "effortSlider").firstMatch
        XCTAssertTrue(effort.waitForExistence(timeout: 5))
        effort.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: effort.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["effortDone"].waitForExistence(timeout: 3))
        app.buttons["effortDone"].tap()
        XCTAssertTrue(app.buttons["comfort-yes"].waitForExistence(timeout: 3))
        pause(0.8)
        app.buttons["comfort-yes"].tap()
        XCTAssertTrue(app.buttons["complaint-none"].waitForExistence(timeout: 5))
        pause(0.8)
        if complaint > 1 {
            slideComplaint(to: complaint, value: value)
            app.buttons["complaintDone"].tap()
        } else {
            app.buttons["complaint-none"].tap()
        }
        skipReasons()
    }

    /// The check-in of the demo's latest run with complaints of `score`, set on the slider, up to the next session.
    private func checkIn(complaint score: Int, value: String, answer: String) {
        openComplaintQuestion()
        slideComplaint(to: score, value: value)
        app.buttons["complaintDone"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", answer)).firstMatch.waitForExistence(timeout: 3))
        skipReasons()
    }

    /// T16: asked when complaints are typed and the slider wasn't moved.
    private var howBad: XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'How bad is it?'")).firstMatch
    }

    private func typeAnswer(_ text: String) {
        let typed = app.textFields["typedAnswerField"]
        XCTAssertTrue(typed.waitForExistence(timeout: 3))
        typed.tap()
        typed.typeText(text)
        app.buttons["typedAnswerSend"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", text)).firstMatch.waitForExistence(timeout: 3))
    }

    /// The check-in of the demo's latest run, up to the complaint question.
    private func openComplaintQuestion() {
        XCTAssertTrue(app.buttons["checkInButton"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Week 2 · Easy"].exists)
        app.buttons["checkInButton"].tap()
        let effort = app.descendants(matching: .any).matching(identifier: "effortSlider").firstMatch
        XCTAssertTrue(effort.waitForExistence(timeout: 5))
        effort.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: effort.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["effortDone"].waitForExistence(timeout: 3))
        app.buttons["effortDone"].tap()
        XCTAssertTrue(app.buttons["comfort-yes"].waitForExistence(timeout: 3))
        app.buttons["comfort-yes"].tap()
        XCTAssertTrue(app.buttons["complaint-none"].waitForExistence(timeout: 5))
    }

    private func slideComplaint(to score: Int, value: String) {
        let complaints = app.descendants(matching: .any).matching(identifier: "complaintSlider").firstMatch
        XCTAssertTrue(complaints.waitForExistence(timeout: 5))
        pause(1)
        // The track maps x − thumb/2 over width − thumb (thumb 28 pt) onto 1–10.
        let width = complaints.frame.width
        let dx = (14 + CGFloat(score - 1) / 9 * (width - 28)) / width
        complaints.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: complaints.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertEqual(complaints.value as? String, value)
        pause(1.2)
    }

    /// Up to two "what happened?" questions, skipped.
    private func skipReasons() {
        for _ in 0..<2 {
            pause(1.2)
            let skip = app.buttons["reason-skip"]
            guard skip.exists else { break }
            skip.tap()
        }
    }

    /// The check-in proposes `title` (Use this / Keep mine); using it makes it the next session on Today.
    private func acceptPinned(_ title: String) {
        let use = app.buttons["useSuggestionButton"]
        XCTAssertTrue(use.waitForExistence(timeout: 45))
        XCTAssertTrue(app.otherElements["pinnedSuggestion"].staticTexts[title].exists)
        pause(2.5)
        use.tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5))
    }

    /// G4: tapping the check-in notification opens the run's summary full screen (here via -demoOpenRun).
    func testRunSummaryFromNotification() {
        app.terminate()
        app.launchArguments = ["-demoSeed", "YES", "-demoOpenRun", "YES"]
        app.launch()
        let start = app.buttons["startCheckInButton"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Steady does it!"].exists)
        pause(2.5)
        start.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "effortSlider").firstMatch
            .waitForExistence(timeout: 5))
        pause(1.5)
        // Closing before the answers are in keeps the run waiting for its check-in on Today.
        app.buttons["checkInClose"].tap()
        XCTAssertTrue(app.buttons["checkInButton"].waitForExistence(timeout: 5))
        pause(1.5)
    }

    /// Hidden diagnostics: long-press the title on Today, then show the log.
    func testDiagnostics() {
        let title = app.staticTexts["appTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        title.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["requestHealth"].waitForExistence(timeout: 5))
        // Down to the log.
        app.swipeUp()
        let launch = NSPredicate(format: "label BEGINSWITH 'Now:' OR label BEGINSWITH 'Share '")
        XCTAssertTrue(app.staticTexts.matching(launch).firstMatch.waitForExistence(timeout: 5))
        pause(2)
        app.segmentedControls.buttons.element(boundBy: 1).tap()
        pause(1.5)
        app.buttons["Done"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
    }

    /// A Plan tab session row whose one-line text contains `text`.
    private func planRow(_ text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
}
