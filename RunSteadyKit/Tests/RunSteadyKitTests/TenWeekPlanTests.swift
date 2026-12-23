import Foundation
import Testing
@testable import RunSteadyKit

/// A Monday, 07:00 UTC.
private let monday = Date(timeIntervalSince1970: 1_799_996_400)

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
}

/// T6: complaints 1–10 ("None" = 1).
@Suite struct ComplaintTests {
    @Test func oldKneeValuesMapBothWays() {
        #expect(PainLevel(complaint: 1) == PainLevel.none)
        #expect(PainLevel(complaint: 2) == PainLevel.none)
        #expect(PainLevel(complaint: 3) == .mild)
        #expect(PainLevel(complaint: 4) == .painful)
        #expect(PainLevel(complaint: 10) == .painful)
        #expect(CheckIn(feeling: .okay, comfortable: true, knee: .mild).complaintScore == 3)
        #expect(CheckIn(feeling: .okay, comfortable: true, knee: .painful).complaintScore >= 4)
        #expect(CheckIn(feeling: .okay, comfortable: true, knee: .none).complaintScore == 1)
        let check = CheckIn(feeling: .okay, comfortable: true, complaint: 6)
        #expect(check.knee == .painful)
        #expect(check.complaintScore == 6)
    }
}

/// T13: the week-6 test and the goal run.
@Suite struct TestCheckInTests {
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
        // 90 % without a pause is enough for the test, also when the runner says "not quite"; a pause needs their yes.
        #expect(TestResult(record(), checkIn: no)?.passed == true)
        #expect(TestResult(record(paused: true), checkIn: no)?.passed == false)
        #expect(TestResult(record(paused: true), checkIn: nil)?.passed == false)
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

    /// RF1: what was stored with a decision the rules no longer make.
    @Test(arguments: ["stepBackStructural", "advanceEarly", "advanceFromManual", "halfStep", "taste"])
    func retiredDecisionsStillDecode(_ name: String) throws {
        let json = #"{"stageIndex":2,"sessionInStage":3,"decision":"\#(name)","reason":"Then"}"#
        let suggestion = try JSONDecoder().decode(Suggestion.self, from: Data(json.utf8.dropLast() + #","fallback":[]}"#.utf8))
        #expect(suggestion.decision.rawValue == name && !suggestion.decision.title.isEmpty)
        #expect(suggestion.schedule == ProgressionPlan.session(stage: 2, slot: 3).schedule)
        #expect(try JSONDecoder().decode(SessionRole.self, from: Data(#""halfStep""#.utf8)) == .halfStep)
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
