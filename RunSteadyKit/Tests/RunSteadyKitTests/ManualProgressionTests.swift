import Foundation
import Testing
@testable import RunSteadyKit

private let day: TimeInterval = 86_400
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func schedule(run: Int, walk: Int = 60, rounds: Int) -> Schedule {
    Schedule(name: "My schedule", warmUp: 300, run: run, walk: walk, rounds: rounds, coolDown: 300)
}

private func planned(_ days: Double, stage: Int) -> SessionOutcome {
    SessionOutcome(date: t0.addingTimeInterval(days * day), stageIndex: stage, completedPlannedRounds: true,
                   checkIn: CheckIn(feeling: .okay, comfortable: true, knee: .none))
}

private func manual(
    _ days: Double, _ schedule: Schedule, completed: Bool = true,
    feeling: Feeling = .great, comfortable: Bool = true, knee: PainLevel = .none, checkedIn: Bool = true
) -> SessionOutcome {
    SessionOutcome(date: t0.addingTimeInterval(days * day), stageIndex: nil, completedPlannedRounds: completed,
                   checkIn: checkedIn ? CheckIn(feeling: feeling, comfortable: comfortable, knee: knee) : nil,
                   schedule: schedule)
}

@Suite struct ManualLevelTests {
    /// T1: each week's step (its Stretch) maps to its week; week 6's test runs less in total, so it sits lower.
    @Test func planWeeksMapToThemselves() {
        for (index, stage) in ProgressionPlan.weeks.enumerated() where stage.step.role == .stretch {
            #expect(ProgressionPlan.level(of: stage.step.schedule) == index, "week \(index + 1)")
        }
        #expect(ProgressionPlan.level(of: ProgressionPlan.weeks[5].step.schedule) == 3)
        // The goal run, 30 min non-stop: week 10.
        #expect(ProgressionPlan.level(of: ProgressionPlan.weeks[9].sessions[2].schedule) == 9)
    }

    @Test func sixTimesThreeIsWeekThree() {
        // 18 min running (week 3's Stretch) with 3 min blocks (weeks 2 and 3).
        #expect(ProgressionPlan.level(of: schedule(run: 180, rounds: 6)) == 2)
    }

    @Test func longBlocksWeighMoreThanTotal() {
        // Blocks at week 4 (8 min, past 5), total at week 2 (16 min): week 3.
        #expect(ProgressionPlan.level(of: schedule(run: 480, rounds: 2)) == 2)
    }

    @Test func shortBlocksHoldBackALargeTotal() {
        // Total at week 4 (24 min), blocks at week 3 (3 min): week 3, not 4.
        #expect(ProgressionPlan.level(of: schedule(run: 180, rounds: 8)) == 2)
    }

    @Test func belowWeekOneHasNoLevel() {
        #expect(ProgressionPlan.level(of: schedule(run: 30, rounds: 4)) == nil)
    }
}

@Suite struct ManualProgressionTests {
    private let sixByThree = schedule(run: 180, rounds: 6)

    @Test func goodManualRunAboveThePlanStepsUpOneWeek() {
        let s = ProgressionRules.suggestion(history: [manual(0, sixByThree)], now: t0.addingTimeInterval(day))
        #expect(s.stageIndex == 1)
        #expect(s.sessionInStage == 1)
        #expect(s.decision == .advanceFromManual)
    }

    @Test func eachGoodManualRunStepsUpOneMoreWeek() {
        let h = [planned(0, stage: 0), manual(2, sixByThree), manual(4, sixByThree)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(5 * day))
        #expect(s.stageIndex == 2)
        #expect(s.decision == .advanceFromManual)
    }

    @Test func stepsStopAtTheManualLevel() {
        // The third one is at the plan's level: a session of week 3 (M8b), no further step-up.
        let h = [planned(0, stage: 0), manual(2, sixByThree), manual(4, sixByThree), manual(6, sixByThree)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(7 * day))
        #expect(s.stageIndex == 2)
        #expect(s.sessionInStage == 2)
    }

    @Test func manualRunBelowThePlanDoesNotMoveIt() {
        let h = [planned(0, stage: 3), manual(2, sixByThree)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(3 * day))
        #expect(s.stageIndex == 3)
        #expect(s.sessionInStage == 2)
        #expect(s.decision == .proceed)
    }

    /// M8b: a good manual run at the plan's level is a session of that week.
    @Test func manualRunAtThePlansLevelCountsAsASessionOfTheWeek() {
        let h = [planned(0, stage: 2), manual(2, sixByThree)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(3 * day))
        #expect(s.stageIndex == 2)
        #expect(s.sessionInStage == 3)
        #expect(s.decision == .proceed)
    }

    /// Also in the Easy's place: the manual run was run instead.
    @Test func manualRunsAtThePlansLevelCompleteTheWeek() {
        let h = [planned(0, stage: 2), manual(2, sixByThree), manual(4, sixByThree)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(5 * day))
        #expect(s.stageIndex == 3)
        #expect(s.decision == .advance)
    }

    @Test func toughManualRunAtThePlansLevelIsIgnored() {
        let h = [planned(0, stage: 2), manual(2, sixByThree, feeling: .tough)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(3 * day))
        #expect(s.sessionInStage == 2)
    }

    @Test func toughUncomfortableOrIncompleteManualRunIsIgnored() {
        for run in [
            manual(2, sixByThree, feeling: .tough),
            manual(2, sixByThree, comfortable: false),
            manual(2, sixByThree, completed: false),
        ] {
            let s = ProgressionRules.suggestion(history: [planned(0, stage: 0), run], now: t0.addingTimeInterval(3 * day))
            #expect(s.stageIndex == 0)
            #expect(s.sessionInStage == 2)
        }
    }

    @Test func manualRunWaitsForItsCheckIn() {
        let h = [planned(0, stage: 0), manual(2, sixByThree, checkedIn: false)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(3 * day))
        #expect(s.stageIndex == 0)
    }

    @Test func soreManualRunDoesNotStepUp() {
        let h = [planned(0, stage: 0), manual(2, sixByThree, knee: .mild)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(3 * day))
        #expect(s.stageIndex == 0)
        #expect(s.decision == .repeatSession)
    }

    @Test func plannedRunAfterTheStepUpCountsInTheNewWeek() {
        let h = [planned(0, stage: 0), manual(2, sixByThree), planned(4, stage: 1)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(5 * day))
        #expect(s.stageIndex == 1)
        #expect(s.sessionInStage == 2)
        #expect(s.decision == .proceed)
    }

    @Test func gapAfterAManualStepUpRepeatsTheOldWeek() {
        let h = [planned(0, stage: 1), manual(2, sixByThree)]
        let s = ProgressionRules.suggestion(history: h, now: t0.addingTimeInterval(9 * day))
        #expect(s.stageIndex == 1)
        #expect(s.decision == .repeatAfterGap)
    }
}

/// M4: a mix is judged on its longest run and the total over its run-walk blocks.
@Suite struct MixLevelTests {
    @Test func twoByFiveThenTwoByEightIsWeekFour() {
        let mix = Schedule(name: "Mix", warmUp: 300, blocks: [
            .runWalk(rounds: 2, run: 300, walk: 120), .runWalk(rounds: 2, run: 480, walk: 180),
        ], coolDown: 300)
        // 26 min in total (week 4: 20, week 5: 28), longest 8 min (week 4: 5, week 5: 10).
        #expect(ProgressionPlan.level(of: mix) == 3)
    }

    @Test func exerciseNeverAddsToTheLevel() {
        let plain = Schedule(name: "P", warmUp: 300, run: 180, walk: 120, rounds: 5, coolDown: 300)
        var withExercise = plain
        withExercise.blocks.insert(.exercise(target: 1200), at: 0)
        #expect(ProgressionPlan.level(of: withExercise) == ProgressionPlan.level(of: plain))
    }
}
