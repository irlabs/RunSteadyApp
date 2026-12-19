import Foundation
import Testing
@testable import RunSteadyKit

private let day: TimeInterval = 86_400
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// A planned session of week `stage` (0-based), session `slot`. `feltGood` = runs extended with the "Felt good"
/// reason; by default every run then reached next week's step run length (M8a). `runs` overrides the run lengths.
private func session(
    _ days: Double, stage: Int, slot: Int, feltGood: Bool = false, reason: DeviationReason = .feltGood,
    feeling: Feeling = .okay, comfortable: Bool = true, knee: PainLevel = .none, completed: Bool = true,
    runs: [Int]? = nil
) -> SessionOutcome {
    var checkIn = CheckIn(feeling: feeling, comfortable: comfortable, knee: knee)
    if feltGood { checkIn.reasons = [Deviation.Kind.runExtended.rawValue: reason] }
    let week = ProgressionPlan.session(stage: stage, slot: slot).schedule
    let next = ProgressionPlan.weeks[min(stage + 1, ProgressionPlan.lastStage)].step.schedule.longestRun
    let actual = runs ?? Array(repeating: feltGood ? next : week.longestRun, count: week.rounds)
    return SessionOutcome(date: t0.addingTimeInterval(days * day), stageIndex: stage, sessionInStage: slot,
                          completedPlannedRounds: completed, checkIn: checkIn,
                          deviations: feltGood ? [.runExtended] : [], schedule: week, runs: actual)
}

/// Week `stage`'s Settle (day `days`) and a Stretch two days later.
private func week(_ days: Double, stage: Int, feltGood: Bool = true, runs: [Int]? = nil) -> [SessionOutcome] {
    [session(days, stage: stage, slot: 1), session(days + 2, stage: stage, slot: 2, feltGood: feltGood, runs: runs)]
}

private func suggest(_ history: [SessionOutcome], at days: Double, injury: Bool = false) -> Suggestion {
    ProgressionRules.suggestion(history: history, now: t0.addingTimeInterval(days * day), hasOpenInjury: injury)
}

@Suite struct EarlyStepUpTests {
    @Test func aFeltGoodStretchOffersNextWeeksStretch() {
        let s = suggest(week(0, stage: 2), at: 3)
        #expect(s.decision == .advanceEarly)
        #expect(s.stageIndex == 3)
        #expect(s.sessionInStage == ProgressionPlan.weeks[3].stepSlot)
        #expect(s.role == .stretch)
        // Stay steady: this week's optional Easy, as normal.
        #expect(s.alternative == ActivePlan(schedule: ProgressionPlan.session(stage: 2, slot: 3).schedule,
                                            stageIndex: 2, sessionInStage: 3))
        #expect(s.fallback?.optionalEasy != nil)
    }

    @Test func anOfferDoesNotMoveTheRunnerYet() {
        let s = suggest(week(0, stage: 2), at: 3)
        #expect(s.position.stageIndex == 2)
        #expect(s.position.sessionInStage == 3)
        let normal = suggest([session(0, stage: 2, slot: 1)], at: 1)
        #expect(normal.position == normal)
    }

    @Test func aStretchThatDidntGoLongIsNotEnough() {
        let s = suggest(week(0, stage: 2, feltGood: false), at: 3)
        #expect(s.decision == .proceed)
        #expect(s.sessionInStage == 3)
    }

    @Test func aSettleThatWentLongDoesntCount() {
        let s = suggest([session(0, stage: 2, slot: 1, feltGood: true)], at: 1)
        #expect(s.decision == .proceed)
        #expect(s.sessionInStage == 2)
    }

    @Test func incidentalReasonsOtherThanFeltGoodDontCount() {
        let h = [session(0, stage: 2, slot: 1), session(2, stage: 2, slot: 2, feltGood: true, reason: .traffic)]
        #expect(suggest(h, at: 3).decision == .proceed)
    }

    @Test func soreToughOrUncomfortableInTheLastThreeSessions() {
        for spoiler in [session(0, stage: 2, slot: 1, knee: .mild),
                        session(0, stage: 2, slot: 1, feeling: .tough),
                        session(0, stage: 2, slot: 1, comfortable: false)] {
            // The Settle is run twice (a hard one comes again; mild complaints too).
            let h = [spoiler, session(2, stage: 2, slot: 1), session(4, stage: 2, slot: 2, feltGood: true)]
            let s = suggest(h, at: 5)
            #expect(s.decision == .proceed)
            #expect(s.stageIndex == 2)
            #expect(s.sessionInStage == 3)
        }
    }

    @Test func openInjuryNoteBlocks() {
        let s = suggest(week(0, stage: 2), at: 3, injury: true)
        #expect(s.decision == .proceed)
        #expect(s.sessionInStage == 3)
        #expect(s.optionalEasy == nil) // and the Easy isn't optional
    }

    @Test func recentStepBackBlocks() {
        let h = [
            session(0, stage: 3, slot: 1, knee: .painful), // complaints 5 → week 3's Easy
            session(2, stage: 2, slot: 3),
        ] + week(4, stage: 3)
        #expect(suggest(h, at: 7).decision == .proceed)
    }

    @Test func stepBackOverTwoWeeksAgoDoesNotBlock() {
        let h = [
            session(0, stage: 3, slot: 1, knee: .painful),
            session(5, stage: 2, slot: 3),
            session(10, stage: 3, slot: 1, completed: false),
        ] + week(15, stage: 3)
        #expect(suggest(h, at: 18).decision == .advanceEarly)
    }

    @Test func neverEarlyIntoTheTestWeekOrTheLastWeek() {
        // Week 5 → week 6 is the test; week 9 → week 10.
        for stage in [4, 8] {
            let s = suggest(week(0, stage: stage), at: 3)
            #expect(s.decision == .proceed)
            #expect(s.stageIndex == stage)
        }
        #expect(suggest(week(0, stage: 7), at: 3).decision == .advanceEarly)
        #expect(suggest(week(0, stage: 5).prefix(1) + [session(2, stage: 5, slot: 3)] + week(4, stage: 6), at: 7)
            .decision == .advanceEarly)
    }

    @Test func aGapRepeatsInstead() {
        let s = suggest(week(0, stage: 2), at: 9)
        #expect(s.decision == .repeatAfterGap)
        #expect(s.stageIndex == 2)
    }

    @Test func consecutiveEarlyStepUpsAreAllowedAfterAGoodRun() {
        // Accepted: week 4's Stretch right after week 3's, felt good again.
        let h = week(0, stage: 2) + [session(4, stage: 3, slot: 2, feltGood: true)]
        let s = suggest(h, at: 5)
        #expect(s.decision == .advanceEarly)
        #expect(s.stageIndex == 4)
    }

    @Test func safetyNetAfterAToughEarlyStepUp() {
        let h = week(0, stage: 2) + [session(4, stage: 3, slot: 2, feeling: .tough)]
        let next = suggest(h, at: 5)
        #expect(next.decision == .repeatSession)
        #expect(next.stageIndex == 3)
        #expect(next.sessionInStage == 3) // an Easy, then the Stretch again

        let later = h + [session(6, stage: 3, slot: 3), session(8, stage: 3, slot: 2, feltGood: true)]
        #expect(suggest(later, at: 9).decision == .proceed) // within ~2 weeks of the tough run
    }

    @Test func eachWeekCanBeLeftEarlyOnlyOnce() {
        let h = week(0, stage: 2) + [
            session(4, stage: 3, slot: 2, knee: .painful), // complaints 5 on a Stretch → week 3's Easy
            session(6, stage: 2, slot: 3),
            // Kept the step-up off: week 3's Stretch again, felt good. Week 3 was already left early once.
            session(22, stage: 2, slot: 2, feltGood: true),
        ]
        #expect(suggest(h, at: 23).decision == .proceed)
    }

    /// M8a: a session counts only when enough runs reached next week's full run length.
    @Test func halfwayExtensionsDontCountTowardAnEarlyStepUp() {
        // Week 4's Stretch (4 × 5 min): 6 min runs are not week 5's 10 min.
        let h = week(0, stage: 3, runs: [360, 360, 360, 360])
        #expect(suggest(h, at: 3).decision != .advanceEarly)
    }

    @Test func twoRunsAtFullLengthAreEnough() {
        // min(2, ⌈4/2⌉) = 2 of the 4 runs at week 5's 10 min.
        let h = week(0, stage: 3, runs: [600, 600, 300, 300])
        #expect(suggest(h, at: 3).decision == .advanceEarly)
    }

    @Test func oneRunAtFullLengthIsNotEnoughWithFourRounds() {
        let h = week(0, stage: 3, runs: [600, 300, 300, 300])
        #expect(suggest(h, at: 3).decision != .advanceEarly)
    }

    @Test func blocksNeeded() {
        #expect(ProgressionPlan.blocksNeeded(rounds: 1) == 1)
        #expect(ProgressionPlan.blocksNeeded(rounds: 2) == 1)
        #expect(ProgressionPlan.blocksNeeded(rounds: 3) == 2)
        #expect(ProgressionPlan.blocksNeeded(rounds: 8) == 2)
    }
}
