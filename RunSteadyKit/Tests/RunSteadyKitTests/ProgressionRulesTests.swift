import Foundation
import Testing
@testable import RunSteadyKit

private let day: TimeInterval = 86_400
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func outcome(
    daysAfterStart: Double, stage: Int?, session: Int? = nil, completed: Bool = true,
    feeling: Feeling = .okay, comfortable: Bool = true, knee: PainLevel = .none,
    checkedIn: Bool = true
) -> SessionOutcome {
    SessionOutcome(
        date: t0.addingTimeInterval(daysAfterStart * day),
        stageIndex: stage,
        sessionInStage: session,
        completedPlannedRounds: completed,
        checkIn: checkedIn ? CheckIn(feeling: feeling, comfortable: comfortable, knee: knee) : nil
    )
}

/// Week `stage`'s sessions 1…`upTo`, two days apart from day `from`, all fine.
private func week(_ stage: Int, upTo: Int = 3, from: Double = 0) -> [SessionOutcome] {
    (1...upTo).map { outcome(daysAfterStart: from + Double($0 - 1) * 2, stage: stage, session: $0) }
}

@Suite struct ProgressionRulesTests {
    @Test func noHistoryStartsWithWeekOnesSettle() {
        let s = ProgressionRules.suggestion(history: [], now: t0)
        #expect(s.stageIndex == 0)
        #expect(s.sessionInStage == 1)
        #expect(s.decision == .start)
        #expect(s.role == .settle)
        #expect(s.schedule == ProgressionPlan.session(stage: 0, slot: 1).schedule)
    }

    @Test func goodSettleLeadsToTheStretch() {
        let s = ProgressionRules.suggestion(history: week(0, upTo: 1), now: t0.addingTimeInterval(2 * day))
        #expect(s.stageIndex == 0)
        #expect(s.sessionInStage == 2)
        #expect(s.role == .stretch)
        #expect(s.decision == .proceed)
        #expect(s.optionalEasy == nil)
    }

    @Test func goodStretchLeadsToTheOptionalEasy() {
        let s = ProgressionRules.suggestion(history: week(0, upTo: 2), now: t0.addingTimeInterval(3 * day))
        #expect(s.sessionInStage == 3)
        #expect(s.role == .easy)
        #expect(s.decision == .proceed)
        #expect(s.optionalEasy?.next.stageIndex == 1)
        #expect(s.optionalEasy?.next.sessionInStage == 1)
        #expect(s.whenIgnored == s)
    }

    @Test func theEasyLeadsToNextWeek() {
        let s = ProgressionRules.suggestion(history: week(0), now: t0.addingTimeInterval(6 * day))
        #expect(s.stageIndex == 1)
        #expect(s.sessionInStage == 1)
        #expect(s.decision == .advance)
    }

    @Test func aToughEasyStillLeadsToNextWeek() {
        let h = week(2, upTo: 2) + [outcome(daysAfterStart: 4, stage: 2, session: 3, feeling: .tough, comfortable: false)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(6 * day))
        #expect(s.stageIndex == 3)
        #expect(s.sessionInStage == 1)
    }

    @Test func mildComplaintsRepeatTheSession() {
        let h = [outcome(daysAfterStart: 0, stage: 0, session: 1), outcome(daysAfterStart: 2, stage: 0, session: 2, knee: .mild)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(4 * day))
        #expect(s.stageIndex == 0)
        #expect(s.sessionInStage == 2)
        #expect(s.decision == .repeatSession)
    }

    @Test func aHardSettleComesAgain() {
        for o in [
            outcome(daysAfterStart: 0, stage: 2, session: 1, feeling: .tough),
            outcome(daysAfterStart: 0, stage: 2, session: 1, comfortable: false),
            outcome(daysAfterStart: 0, stage: 2, session: 1, completed: false),
        ] {
            let s = ProgressionRules.suggestion(history: [o], now: t0.addingTimeInterval(2 * day))
            #expect(s.decision == .repeatSession)
            #expect(s.stageIndex == 2)
            #expect(s.sessionInStage == 1)
        }
    }

    @Test func aHardStretchGoesToTheEasyThenTheStretchAgain() {
        let h = [outcome(daysAfterStart: 0, stage: 2, session: 1), outcome(daysAfterStart: 2, stage: 2, session: 2, feeling: .tough)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(3 * day))
        #expect(s.decision == .repeatSession)
        #expect(s.sessionInStage == 3)
        #expect(s.optionalEasy?.next.sessionInStage == 2)
        let after = ProgressionRules.suggestion(history: h + [outcome(daysAfterStart: 4, stage: 2, session: 3)],
                                                now: t0.addingTimeInterval(5 * day))
        #expect(after.stageIndex == 2)
        #expect(after.sessionInStage == 2)
        #expect(after.decision == .proceed)
    }

    @Test func painOnTheStretchGoesToLastWeeksEasy() {
        let h = [outcome(daysAfterStart: 0, stage: 3, session: 1), outcome(daysAfterStart: 2, stage: 3, session: 2, knee: .painful)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(4 * day))
        #expect(s.stageIndex == 2)
        #expect(s.sessionInStage == 3)
        #expect(s.decision == .stepBack)
        #expect(s.optionalEasy == nil)
    }

    @Test func painAtWeekOneStaysInWeekOne() {
        let s = ProgressionRules.suggestion(history: [outcome(daysAfterStart: 0, stage: 0, session: 1, knee: .painful)],
                                            now: t0.addingTimeInterval(day))
        #expect(s.stageIndex == 0)
        #expect(s.sessionInStage == 3)
        #expect(s.decision == .stepBack)
    }

    /// H13 (12-08): week 4 done, step-up to week 5 offered, "Keep mine", then week 4's Easy again.
    /// That rerun is no step-back, and the Easy leads on to week 5 again.
    @Test func rerunAfterDecliningAStepUpIsNoStepBack() {
        let h = week(3) + [outcome(daysAfterStart: 6, stage: 3, session: 3)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(7 * day))
        #expect(s.stageIndex == 4)
        #expect(s.sessionInStage == 1)
        #expect(s.decision == .advance)
    }

    /// A gap after a step-up repeats the step of the week before; running it well leads to the optional Easy.
    @Test func repeatAfterGapThenGoodRunMovesOn() {
        let gap = ProgressionRules.suggestion(history: week(3), now: t0.addingTimeInterval(12 * day))
        #expect(gap.decision == .repeatAfterGap)
        #expect(gap.stageIndex == 3)
        #expect(gap.sessionInStage == 2)
        let h = week(3) + [outcome(daysAfterStart: 12, stage: 3, session: 2)] // the watch's gap repeat
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(12.5 * day))
        #expect(s.stageIndex == 3)
        #expect(s.sessionInStage == 3)
        #expect(s.optionalEasy?.next.stageIndex == 4)
    }

    /// A real step-back (session 1 of a lower week) restarts that week.
    @Test func stepBackToSessionOneRestartsTheWeek() {
        let h = [
            outcome(daysAfterStart: 0, stage: 4, session: 1),
            outcome(daysAfterStart: 2, stage: 3, session: 1),
        ]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(3 * day))
        #expect(s.stageIndex == 3)
        #expect(s.sessionInStage == 2)
        #expect(s.decision == .proceed)
    }

    @Test func weekGapRepeatsTheStretch() {
        // Due for the Easy: it dropped after its window, and the gap repeats the Stretch before next week.
        let s = ProgressionRules.suggestion(history: week(2, upTo: 2), now: t0.addingTimeInterval(9 * day))
        #expect(s.stageIndex == 2)
        #expect(s.sessionInStage == 2)
        #expect(s.decision == .repeatAfterGap)
    }

    @Test func twoWeekGapStepsBackOneWeek() {
        let s = ProgressionRules.suggestion(history: [outcome(daysAfterStart: 0, stage: 4, session: 1)],
                                            now: t0.addingTimeInterval(14 * day))
        #expect(s.stageIndex == 3)
        #expect(s.sessionInStage == 1)
        #expect(s.decision == .stepBackAfterGap)
    }

    @Test func monthGapStepsBackTwoWeeks() {
        let s = ProgressionRules.suggestion(history: [outcome(daysAfterStart: 0, stage: 4, session: 1)],
                                            now: t0.addingTimeInterval(30 * day))
        #expect(s.stageIndex == 2)
        #expect(s.sessionInStage == 1)
        #expect(s.decision == .stepBackAfterGap)
    }

    @Test func manualSessionsDoNotMoveTheProgression() {
        let h = [outcome(daysAfterStart: 0, stage: 1, session: 1), outcome(daysAfterStart: 2, stage: nil)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(3 * day))
        #expect(s.stageIndex == 1)
        #expect(s.sessionInStage == 2)
        #expect(s.decision == .proceed)
    }

    @Test func manualSessionsWithoutAScheduleDoNotCountTowardAStepUp() {
        let h = week(1, upTo: 2) + [outcome(daysAfterStart: 4, stage: nil), outcome(daysAfterStart: 6, stage: nil)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(7 * day))
        #expect(s.stageIndex == 1)
        #expect(s.sessionInStage == 3)
    }

    @Test func toughOrIncompleteManualSessionIsIgnored() {
        for manual in [
            outcome(daysAfterStart: 2, stage: nil, feeling: .tough),
            outcome(daysAfterStart: 2, stage: nil, comfortable: false),
            outcome(daysAfterStart: 2, stage: nil, completed: false),
        ] {
            let s = ProgressionRules.suggestion(history: [outcome(daysAfterStart: 0, stage: 1, session: 1), manual],
                                                now: t0.addingTimeInterval(3 * day))
            #expect(s.stageIndex == 1)
            #expect(s.sessionInStage == 2)
            #expect(s.decision == .proceed)
        }
    }

    @Test func painOnAManualSessionCountsAsOnTheSettle() {
        let h = [outcome(daysAfterStart: 0, stage: 3, session: 1), outcome(daysAfterStart: 2, stage: nil, knee: .painful)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(3 * day))
        #expect(s.stageIndex == 1)
        #expect(s.sessionInStage == 3)
        #expect(s.decision == .stepBack)
    }

    @Test func soreOnManualSessionRepeats() {
        let h = [outcome(daysAfterStart: 0, stage: 3, session: 1), outcome(daysAfterStart: 2, stage: nil, knee: .mild)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(3 * day))
        #expect(s.stageIndex == 3)
        #expect(s.sessionInStage == 2)
        #expect(s.decision == .repeatSession)
    }

    @Test func gapClockCountsFromManualSessions() {
        // Last planned run 14 days ago, but a manual run 3 days ago: no gap step-back.
        let h = [outcome(daysAfterStart: 0, stage: 4, session: 1), outcome(daysAfterStart: 11, stage: nil)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(14 * day))
        #expect(s.stageIndex == 4)
        #expect(s.sessionInStage == 2)
        #expect(s.decision == .proceed)
    }

    @Test func gapClockStillRunsWhenManualSessionIsOld() {
        let h = [outcome(daysAfterStart: 0, stage: 4, session: 1), outcome(daysAfterStart: 1, stage: nil)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(14 * day))
        #expect(s.stageIndex == 3)
        #expect(s.decision == .stepBackAfterGap)
    }

    @Test func missingCheckInCountsWhenRoundsCompleted() {
        let s = ProgressionRules.suggestion(history: [outcome(daysAfterStart: 0, stage: 0, session: 1, checkedIn: false)],
                                            now: t0.addingTimeInterval(day))
        #expect(s.sessionInStage == 2)
    }

    @Test func weekTenEndsWithTheGoalRunAndHolds() {
        let last = ProgressionPlan.lastStage
        let beforeGoal = ProgressionRules.suggestion(history: week(last, upTo: 2), now: t0.addingTimeInterval(3 * day))
        #expect(beforeGoal.sessionInStage == 3)
        #expect(beforeGoal.role == .goal)
        let s = ProgressionRules.suggestion(history: week(last), now: t0.addingTimeInterval(6 * day))
        #expect(s.stageIndex == last)
        #expect(s.sessionInStage == 3)
        #expect(s.decision == .maintain)
    }

    @Test func aRunWithinTheRestDayDoesntCountTowardStepUp() {
        let h = [outcome(daysAfterStart: 0, stage: 2, session: 1), outcome(daysAfterStart: 1, stage: 2, session: 2)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(3 * day))
        #expect(s.decision == .restFirst)
        #expect(s.sessionInStage == 2)
    }

    @Test func sessionRecordDerivedValues() {
        let schedule = Schedule(name: "T", warmUp: 300, run: 60, walk: 120, rounds: 2, coolDown: 300)
        let record = SessionRecord(
            startedAt: t0, schedule: schedule, stageIndex: 0, sessionInStage: 1,
            segments: [
                SegmentRecord(kind: .warmUp, round: 0, target: 300, actual: 300),
                SegmentRecord(kind: .run, round: 1, target: 60, actual: 70),
                SegmentRecord(kind: .walk, round: 1, target: 120, actual: 120),
                SegmentRecord(kind: .run, round: 2, target: 60, actual: 60),
                SegmentRecord(kind: .walk, round: 2, target: 120, actual: 130),
                SegmentRecord(kind: .run, round: 3, target: 60, actual: 60),
            ],
            distanceMeters: 1000, averageHeartRate: 130)
        #expect(record.duration == 740)
        #expect(record.roundsDone == 3)
        #expect(record.extraRounds == 1)
        #expect(record.completedPlannedRounds)
        #expect(record.totalOverrun == 20)
        #expect(record.paceSecondsPerKm == 740)
    }
}
