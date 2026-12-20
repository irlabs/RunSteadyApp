import Foundation
import Testing
@testable import RunSteadyKit

private let day: TimeInterval = 86_400
private let hour: TimeInterval = 3600
/// A Monday, 07:00 UTC.
private let monday = Date(timeIntervalSince1970: 1_799_996_400)

private func run(_ at: Date, stage: Int, slot: Int, checkIn: CheckIn? = CheckIn(feeling: .okay, comfortable: true, knee: .none),
                 completed: Bool = true, ranWhole: Bool? = nil) -> SessionOutcome {
    SessionOutcome(date: at, stageIndex: stage, sessionInStage: slot, completedPlannedRounds: completed, checkIn: checkIn,
                   schedule: ProgressionPlan.session(stage: stage, slot: slot).schedule, ranWhole: ranWhole)
}

private func complaint(_ score: Int) -> CheckIn { CheckIn(feeling: .okay, comfortable: true, complaint: score) }

/// T1: the table, and what must hold for it.
@Suite struct TenWeekPlanTests {
    @Test func tenWeeksOfThreeSessions() {
        #expect(ProgressionPlan.weeks.count == 10)
        #expect(ProgressionPlan.lastStage == 9)
        for (index, week) in ProgressionPlan.weeks.enumerated() {
            #expect(week.sessions.count == ProgressionPlan.sessionsPerStage)
            let roles = week.sessions.map(\.role)
            switch index {
            case 5: #expect(roles == [.settle, .test, .easy])
            case 9: #expect(roles == [.stretch, .easy, .goal])
            default: #expect(roles == [.settle, .stretch, .easy])
            }
        }
    }

    @Test func runningPartIsAtMostThirtyFiveMinutes() {
        for week in ProgressionPlan.weeks {
            for session in week.sessions { #expect(session.schedule.totalRunSeconds <= 35 * 60, "\(session.schedule.name)") }
        }
    }

    @Test func theStepsOfTheLongestRun() {
        let steps = ProgressionPlan.weeks.map { $0.step.schedule.longestRun / 60 }
        #expect(steps == [2, 3, 3, 5, 10, 15, 15, 18, 20, 25])
        #expect(ProgressionPlan.weeks[9].sessions.map(\.schedule.longestRun).max() == 30 * 60)
    }

    @Test func theLongestRunOfAWeekNeverDrops() {
        let longest = ProgressionPlan.weeks.map { $0.sessions.map(\.schedule.longestRun).max() ?? 0 }
        #expect(longest == longest.sorted())
    }

    @Test func theEasyIsNoHeavierThanTheSettle() {
        for week in ProgressionPlan.weeks {
            // Week 10 has no Settle: its Easy is lighter than its Stretch.
            let base = week.sessions[0].schedule
            let easy = week.session(week.easySlot).schedule
            #expect(easy.totalRunSeconds <= base.totalRunSeconds, "week \(week.week)")
            #expect(easy.longestRun <= base.longestRun, "week \(week.week)")
        }
    }

    @Test func testAndGoalAreNonStop() {
        #expect(ProgressionPlan.session(stage: 5, slot: 2).schedule.isNonStop)
        #expect(ProgressionPlan.session(stage: 5, slot: 2).schedule.longestRun == 15 * 60)
        #expect(ProgressionPlan.session(stage: 9, slot: 3).schedule.isNonStop)
        #expect(ProgressionPlan.session(stage: 9, slot: 3).schedule.summary == "30 min continuous run")
    }

    @Test func activePlanTitles() {
        #expect(ActivePlan(Suggestion(stageIndex: 2, sessionInStage: 2, decision: .proceed, reason: "")).title == "Week 3 · Stretch")
        #expect(ActivePlan(Suggestion(stageIndex: 9, sessionInStage: 3, decision: .proceed, reason: "")).role == .goal)
    }

    /// T7: halfway to next week's step, rounded down to 30 s; never one of the week's own sessions.
    @Test func halfSteps() {
        for stage in 0..<ProgressionPlan.lastStage {
            guard let half = ProgressionPlan.halfStep(after: stage) else { Issue.record("week \(stage + 1)"); continue }
            let from = ProgressionPlan.weeks[stage].step.schedule.longestRun
            let to = ProgressionPlan.weeks[stage + 1].step.schedule.longestRun
            #expect(half.longestRun >= from && half.longestRun <= to, "week \(stage + 1)")
            #expect(half.longestRun % 30 == 0)
            #expect(!ProgressionPlan.weeks[stage].sessions.contains { $0.schedule.blocks == half.blocks })
            #expect(ProgressionPlan.role(of: half, stage: stage, slot: ProgressionPlan.weeks[stage].easySlot) == .halfStep)
        }
        #expect(ProgressionPlan.halfStep(after: ProgressionPlan.lastStage) == nil)
    }
}

/// T3: the Easy after a Stretch is optional within 3 days (start to start, 4 h grace).
@Suite struct OptionalEasyTests {
    private let history = [run(monday.addingTimeInterval(-2 * day), stage: 2, slot: 1), run(monday, stage: 2, slot: 2)]

    @Test func mondayToThursdayIsTheEasy() {
        let s = ProgressionRules.suggestion(history: history, now: monday.addingTimeInterval(3 * day + 3 * hour + 59 * 60))
        #expect(s.stageIndex == 2)
        #expect(s.sessionInStage == 3)
        #expect(s.optionalEasy?.until == monday.addingTimeInterval(76 * hour))
        #expect(s.optionalEasy?.afterward == "on to week 4")
    }

    @Test func thursdayAfterElevenIsNextWeek() {
        let s = ProgressionRules.suggestion(history: history, now: monday.addingTimeInterval(3 * day + 4 * hour + 60))
        #expect(s.stageIndex == 3)
        #expect(s.sessionInStage == 1)
        #expect(s.decision == .easySkipped)
        #expect(s.optionalEasy == nil)
    }

    @Test func restedFromFortyFourHours() {
        // 07:00 → two days later 03:30.
        #expect(RestRule.isRested(previous: monday, next: monday.addingTimeInterval(2 * day - 3.5 * hour)))
        #expect(!RestRule.isRested(previous: monday, next: monday.addingTimeInterval(2 * day - 4.5 * hour)))
    }

    @Test func aSkippedEasyIsNoMissedSession() {
        // The watch ran next week's Settle without the Easy: no step-back, on to the Stretch.
        let h = history + [run(monday.addingTimeInterval(2 * day), stage: 3, slot: 1)]
        let s = ProgressionRules.suggestion(history: h, now: monday.addingTimeInterval(3 * day))
        #expect(s.stageIndex == 3)
        #expect(s.sessionInStage == 2)
        #expect(s.decision == .proceed)
    }

    @Test func afterAHardStretchTheWindowLeadsToTheStretchAgain() {
        let h = [history[0], run(monday, stage: 2, slot: 2, checkIn: CheckIn(feeling: .tough, comfortable: true, knee: .none))]
        let s = ProgressionRules.suggestion(history: h, now: monday.addingTimeInterval(day))
        #expect(s.optionalEasy?.afterward == "the Stretch again")
        let later = ProgressionRules.suggestion(history: h, now: monday.addingTimeInterval(4 * day))
        #expect(later.stageIndex == 2)
        #expect(later.sessionInStage == 2)
        #expect(later.decision == .easySkipped)
    }

    @Test func weekTenGoesOnToTheGoalRun() {
        let h = [run(monday, stage: 9, slot: 1)]
        let s = ProgressionRules.suggestion(history: h, now: monday.addingTimeInterval(day))
        #expect(s.sessionInStage == 2)
        #expect(s.optionalEasy?.afterward == "on to the goal run")
        #expect(s.optionalEasy?.next.role == .goal)
    }

    @Test func theWatchDropsTheWindowLikeThePhone() {
        let noGap = ProgressionRules.suggestion(history: history, now: monday.addingTimeInterval(day))
        for hours in [70.0, 75.9, 76.1, 100, 150, 300] {
            let now = monday.addingTimeInterval(hours * hour)
            let phone = ActivePlan(ProgressionRules.suggestion(history: history, now: now))
            let watch = GapRule.adjust(ActivePlan(noGap), decision: noGap.decision, optionalEasy: noGap.optionalEasy,
                                       since: monday, now: now)?.plan ?? ActivePlan(noGap)
            #expect(watch == phone, "\(hours) h")
        }
    }
}

/// T6: complaints 1–10 ("None" = 1).
@Suite struct ComplaintTests {
    @Test func theTable() {
        // Settle of week 4.
        #expect(ProgressionPlan.afterComplaint(3, role: .settle, stage: 3) == nil)
        #expect(ProgressionPlan.afterComplaint(4, role: .settle, stage: 3) == Position(stage: 2, slot: 3))
        #expect(ProgressionPlan.afterComplaint(5, role: .settle, stage: 3) == Position(stage: 1, slot: 3))
        #expect(ProgressionPlan.afterComplaint(6, role: .settle, stage: 3) == Position(stage: 1, slot: 3))
        // Stretch (and test, Easy) of week 4.
        #expect(ProgressionPlan.afterComplaint(4, role: .stretch, stage: 3) == Position(stage: 3, slot: 3))
        #expect(ProgressionPlan.afterComplaint(5, role: .stretch, stage: 3) == Position(stage: 2, slot: 3))
        #expect(ProgressionPlan.afterComplaint(6, role: .test, stage: 5) == Position(stage: 4, slot: 3))
        // 7+: week 1.
        for score in 7...10 {
            #expect(ProgressionPlan.afterComplaint(score, role: .easy, stage: 8) == Position(stage: 0, slot: 1))
        }
        // Clamped at week 1.
        #expect(ProgressionPlan.afterComplaint(6, role: .settle, stage: 0) == Position(stage: 0, slot: 3))
        // Week 10's Easy is its second session.
        #expect(ProgressionPlan.afterComplaint(4, role: .goal, stage: 9) == Position(stage: 9, slot: 2))
    }

    @Test func theRecoveryEasyLeadsToTheSettleOfTheWeekAfter() {
        let h = [run(monday, stage: 3, slot: 1), run(monday.addingTimeInterval(2 * day), stage: 3, slot: 2, checkIn: complaint(5))]
        let s = ProgressionRules.suggestion(history: h, now: monday.addingTimeInterval(3 * day))
        #expect(s.stageIndex == 2)
        #expect(s.sessionInStage == 3)
        #expect(s.decision == .stepBack)
        // Not optional: no window, it stays after 3 days too.
        #expect(s.optionalEasy == nil)
        let later = ProgressionRules.suggestion(history: h, now: monday.addingTimeInterval(5 * day))
        #expect(later.sessionInStage == 3)
        let after = ProgressionRules.suggestion(history: h + [run(monday.addingTimeInterval(4 * day), stage: 2, slot: 3)],
                                                now: monday.addingTimeInterval(5 * day))
        #expect(after.stageIndex == 3)
        #expect(after.sessionInStage == 1)
    }

    @Test func sevenOrMoreIsBackToWeekOne() {
        let h = [run(monday, stage: 6, slot: 1, checkIn: complaint(8))]
        let s = ProgressionRules.suggestion(history: h, now: monday.addingTimeInterval(day))
        #expect(s.stageIndex == 0)
        #expect(s.sessionInStage == 1)
        #expect(s.decision == .stepBack)
    }

    @Test func threeOnAnEasyMakesTheNextEasyCompulsory() {
        let h = [run(monday, stage: 2, slot: 1), run(monday.addingTimeInterval(2 * day), stage: 2, slot: 2),
                 run(monday.addingTimeInterval(3 * day), stage: 2, slot: 3, checkIn: complaint(3))]
        let s = ProgressionRules.suggestion(history: h, now: monday.addingTimeInterval(4 * day))
        #expect(s.sessionInStage == 3)
        #expect(s.decision == .repeatSession)
        #expect(s.optionalEasy == nil)
    }

    @Test func oldKneeValuesMapBothWays() {
        #expect(PainLevel(complaint: 1) == PainLevel.none)
        #expect(PainLevel(complaint: 2) == PainLevel.none)
        #expect(PainLevel(complaint: 3) == .mild)
        #expect(PainLevel(complaint: 4) == .painful)
        #expect(PainLevel(complaint: 10) == .painful)
        #expect(CheckIn(feeling: .okay, comfortable: true, knee: .mild).complaintScore == 3)
        #expect(CheckIn(feeling: .okay, comfortable: true, knee: .painful).complaintScore >= 4)
        #expect(CheckIn(feeling: .okay, comfortable: true, knee: .none).complaintScore == 1)
        let check = complaint(6)
        #expect(check.knee == .painful)
        #expect(check.complaintScore == 6)
    }
}

/// T13: the week-6 test and the goal run.
@Suite struct TestCheckInTests {
    private let settle = run(monday, stage: 5, slot: 1)

    private func test(_ passed: Bool?, ranWhole: Bool? = nil) -> SessionOutcome {
        var check = CheckIn(feeling: .okay, comfortable: true, knee: .none)
        check.testPassed = passed
        return run(monday.addingTimeInterval(2 * day), stage: 5, slot: 2, checkIn: check, ranWhole: ranWhole)
    }

    @Test func passedLeadsToTheEasyThenWeekSeven() {
        let s = ProgressionRules.suggestion(history: [settle, test(true)], now: monday.addingTimeInterval(3 * day))
        #expect(s.sessionInStage == 3)
        #expect(s.optionalEasy?.next.stageIndex == 6)
        let after = ProgressionRules.suggestion(history: [settle, test(true), run(monday.addingTimeInterval(4 * day), stage: 5, slot: 3)],
                                                now: monday.addingTimeInterval(5 * day))
        #expect(after.stageIndex == 6)
        #expect(after.sessionInStage == 1)
    }

    @Test func notYetLeadsToTheEasyThenTheTestAgain() {
        let s = ProgressionRules.suggestion(history: [settle, test(false)], now: monday.addingTimeInterval(3 * day))
        #expect(s.sessionInStage == 3)
        #expect(s.decision == .repeatSession)
        let after = ProgressionRules.suggestion(history: [settle, test(false), run(monday.addingTimeInterval(4 * day), stage: 5, slot: 3)],
                                                now: monday.addingTimeInterval(5 * day))
        #expect(after.stageIndex == 5)
        #expect(after.sessionInStage == 2)
        #expect(after.role == .test)
    }

    @Test func withoutAnAnswerTheWatchDecides() {
        let paused = ProgressionRules.suggestion(history: [settle, test(nil, ranWhole: false)], now: monday.addingTimeInterval(3 * day))
        #expect(paused.decision == .repeatSession)
        let whole = ProgressionRules.suggestion(history: [settle, test(nil, ranWhole: true)], now: monday.addingTimeInterval(3 * day))
        #expect(whole.decision == .proceed)
    }

    private func record(paused: Bool = false, meters: Double? = 1920) -> SessionRecord {
        SessionRecord(startedAt: monday, schedule: ProgressionPlan.session(stage: 5, slot: 2).schedule, stageIndex: 5, sessionInStage: 2,
                      segments: [SegmentRecord(kind: .warmUp, round: 0, target: 300, actual: 300),
                                 SegmentRecord(kind: .run, round: 1, target: 900, actual: 900),
                                 SegmentRecord(kind: .coolDown, round: 0, target: 300, actual: 300)],
                      distanceMeters: 3000, averageHeartRate: nil, pausedInRun: paused, runDistanceMeters: meters)
    }

    @Test func theRecordKnowsWhetherTheBlockRanWhole() {
        #expect(record().ranWhole)
        #expect(!record(paused: true).ranWhole)
    }

    @Test func theBenchmark() throws {
        let result = try #require(TestResult(record(), checkIn: nil))
        #expect(result.role == .test)
        #expect(result.passed)
        #expect(result.summary == "15 min, 1.92 km")
        // Older watches: the run's share of the distance by time.
        #expect(TestResult(record(meters: nil), checkIn: nil)?.meters == 1800)
        var no = CheckIn(feeling: .okay, comfortable: true, knee: .none)
        no.testPassed = false
        #expect(TestResult(record(), checkIn: no)?.passed == false)
        // Not a test.
        let settle = SessionRecord(startedAt: monday, schedule: ProgressionPlan.session(stage: 5, slot: 1).schedule, stageIndex: 5,
                                   sessionInStage: 1, segments: [], distanceMeters: 0, averageHeartRate: nil)
        #expect(TestResult(settle, checkIn: nil) == nil)
    }

    @Test func talkTestEfforts() {
        #expect(TalkTest.sentences.effort < TalkTest.fewWords.effort)
        #expect(TalkTest.fewWords.effort < TalkTest.outOfBreath.effort)
    }
}

/// T5: stored v0.8.8 data on the 10-week plan.
@Suite struct PlanMigrationTests {
    /// An 8-week plan week: `rounds` × `run` / 2 min (1 min in weeks 6–7).
    private func old(run: Int, walk: Int = 120, rounds: Int) -> Schedule {
        Schedule(name: "Week", warmUp: 300, run: run, walk: walk, rounds: rounds, coolDown: 300)
    }

    private func oldJSON<T: Encodable>(_ value: T, stage: Int, session: Int?) throws -> Data {
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! [String: Any]
        json.removeValue(forKey: "planVersion")
        json["stageIndex"] = stage
        json["sessionInStage"] = session
        return try JSONSerialization.data(withJSONObject: json)
    }

    @Test func recordsAreReplacedOnTheNewPlan() throws {
        // Old week 1 (8 × 1 / 2) is week 1's Settle; old week 3 (5 × 3 / 2) is week 4's Easy, but never an Easy:
        // the furthest session it covers (T14).
        for (schedule, stage, expected) in [(old(run: 60, rounds: 8), 0, Position(stage: 0, slot: 1)),
                                            (old(run: 120, rounds: 6), 1, Position(stage: 1, slot: 1)),
                                            (old(run: 180, rounds: 5), 2, Position(stage: 2, slot: 1)), // 15 min of 3s: week 3's Settle
                                            (old(run: 480, walk: 90, rounds: 3), 5, Position(stage: 4, slot: 1)), // T14: not week 4
                                            (old(run: 1800, walk: 0, rounds: 1), 7, Position(stage: 9, slot: 3))] {
            let record = SessionRecord(startedAt: monday, schedule: schedule, stageIndex: 0, sessionInStage: 1,
                                       segments: [], distanceMeters: 0, averageHeartRate: nil)
            let decoded = try JSONDecoder().decode(SessionRecord.self, from: oldJSON(record, stage: stage, session: 3))
            #expect(decoded.stageIndex == expected.stage, "\(schedule.summary)")
            #expect(decoded.sessionInStage == expected.slot, "\(schedule.summary)")
            #expect(decoded.schedule == schedule) // what was run stays
            #expect(decoded.planVersion == ProgressionPlan.version)
        }
    }

    @Test func manualRecordsStayManual() throws {
        let record = SessionRecord(startedAt: monday, schedule: old(run: 300, rounds: 4), stageIndex: nil, sessionInStage: nil,
                                   segments: [], distanceMeters: 0, averageHeartRate: nil)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as! [String: Any]
        json.removeValue(forKey: "planVersion")
        let decoded = try JSONDecoder().decode(SessionRecord.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.stageIndex == nil)
    }

    @Test func newRecordsKeepTheirPlace() throws {
        let record = SessionRecord(startedAt: monday, schedule: ProgressionPlan.session(stage: 4, slot: 2).schedule,
                                   stageIndex: 4, sessionInStage: 2, segments: [], distanceMeters: 0, averageHeartRate: nil)
        let decoded = try JSONDecoder().decode(SessionRecord.self, from: JSONEncoder().encode(record))
        #expect(decoded.stageIndex == 4)
        #expect(decoded.sessionInStage == 2)
        #expect(decoded.planVersion == ProgressionPlan.version)
    }

    @Test func theActivePlanGetsTheNewSchedule() throws {
        let plan = ActivePlan(schedule: old(run: 900, walk: 60, rounds: 2), stageIndex: 0, sessionInStage: 1)
        let decoded = try JSONDecoder().decode(ActivePlan.self, from: oldJSON(plan, stage: 6, session: 2))
        let place = ProgressionPlan.migrate(schedule: old(run: 900, walk: 60, rounds: 2), stage: 6)
        #expect(decoded.stageIndex == place.stage)
        #expect(decoded.sessionInStage == place.slot)
        #expect(decoded.schedule == ProgressionPlan.session(place).schedule)
        #expect(decoded.planVersion == ProgressionPlan.version)
        // A manual plan stays as it is.
        let manual = ActivePlan(schedule: old(run: 900, walk: 60, rounds: 2))
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(manual)) as! [String: Any]
        json.removeValue(forKey: "planVersion")
        let kept = try JSONDecoder().decode(ActivePlan.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(kept.schedule == manual.schedule)
        #expect(kept.stageIndex == nil)
    }

    @Test func oldCheckInsAndTheRetiredTasteDecode() throws {
        let check = try JSONDecoder().decode(CheckIn.self, from: Data("""
            {"feeling":"okay","comfortable":true,"knee":"mild","date":0}
            """.utf8))
        #expect(check.complaint == nil)
        #expect(check.complaintScore == 3)
        let decision = try JSONDecoder().decode(Decision.self, from: Data("\"taste\"".utf8))
        #expect(decision == .taste)
    }
}
