import Foundation
import Testing
@testable import RunSteadyKit

private let day: TimeInterval = 86_400
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func session(
    _ days: Double, stage: Int, session number: Int? = nil, runs: [Int]? = nil, feltGood: Bool = false,
    feeling: Feeling = .okay, comfortable: Bool = true, knee: PainLevel = .none, completed: Bool = true,
    schedule: Schedule? = nil
) -> SessionOutcome {
    var checkIn = CheckIn(feeling: feeling, comfortable: comfortable, knee: knee)
    if feltGood { checkIn.reasons = [Deviation.Kind.runExtended.rawValue: .feltGood] }
    let week = ProgressionPlan.fiveK[stage].schedule
    return SessionOutcome(date: t0.addingTimeInterval(days * day), stageIndex: stage, sessionInStage: number,
                          completedPlannedRounds: completed, checkIn: checkIn,
                          deviations: feltGood ? [.runExtended] : [], schedule: schedule ?? week,
                          runs: runs ?? Array(repeating: week.longestRun, count: week.rounds))
}

private func taste(_ days: Double, stage: Int, session number: Int, feeling: Feeling = .okay,
                   completed: Bool = true, knee: PainLevel = .none) -> SessionOutcome {
    let schedule = ProgressionPlan.taste(of: stage)!
    return session(days, stage: stage, session: number, runs: schedule.intervalSegments.filter { $0.kind == .run }.map(\.target),
                   feeling: feeling, knee: knee, completed: completed, schedule: schedule)
}

private func suggest(_ history: [SessionOutcome], at days: Double, injury: Bool = false) -> Suggestion {
    ProgressionRules.suggestion(history: history, now: t0.addingTimeInterval(days * day), hasOpenInjury: injury)
}

/// M8: "Taste of next week".
@Suite struct TasteRecipeTests {
    @Test func weekFourTaste() {
        let s = ProgressionPlan.taste(of: 3)!
        #expect(s.blocks == [.runWalk(rounds: 2, run: 300, walk: 120), .runWalk(rounds: 2, run: 480, walk: 180)])
        #expect(s.warmUp == 300)
        #expect(s.coolDown == 300)
        #expect(s.name == "Taste of week 5")
    }

    @Test func oddRoundsKeepTheLargerHalf() {
        // Week 5: 3 × 8/2 → 2 × 8/2 + 1 × 12/3.
        #expect(ProgressionPlan.taste(of: 4)!.blocks == [.runWalk(rounds: 2, run: 480, walk: 120),
                                                         .runWalk(rounds: 1, run: 720, walk: 180)])
    }

    @Test func weekSevenToEightIsSpecial() {
        #expect(ProgressionPlan.taste(of: 6)!.blocks == [.runWalk(rounds: 1, run: 900, walk: 300),
                                                         .runWalk(rounds: 1, run: 1200, walk: 0)])
        #expect(ProgressionPlan.taste(of: 6)!.summary == "15 min run / 5 min walk / 20 min run")
    }

    @Test func noTasteBeyondTheLastWeek() {
        #expect(ProgressionPlan.taste(of: 7) == nil)
    }

    @Test func halfwayLengths() {
        #expect(ProgressionPlan.halfwayRun(of: 3) == 390)  // 5 min + 50% of 3 min
        #expect(ProgressionPlan.halfwayRun(of: 6) == 1050) // 15 min + 50% of 5 min
        #expect(ProgressionPlan.halfwayRun(of: 7) == nil)
    }

    @Test func recognisesATaste() {
        #expect(ProgressionPlan.isTaste(ProgressionPlan.taste(of: 3)!, stage: 3))
        #expect(!ProgressionPlan.isTaste(ProgressionPlan.fiveK[3].schedule, stage: 3))
        #expect(!ProgressionPlan.isTaste(ProgressionPlan.taste(of: 3)!, stage: nil))
        // Warm-up and cool-down don't matter.
        var longer = ProgressionPlan.taste(of: 3)!
        longer.warmUp = 600
        #expect(ProgressionPlan.isTaste(longer, stage: 3))
    }

    @Test func aTastePlanHasItsOwnTitle() {
        let plan = ActivePlan(schedule: ProgressionPlan.taste(of: 3)!, stageIndex: 3, sessionInStage: 2)
        #expect(plan.title == "Week 4 · Taste of week 5")
        #expect(plan.isTaste)
    }
}

@Suite struct TasteOfferTests {
    /// Week 4, 6:30 or more in 2 of 4 runs, felt good.
    private let halfway = [400, 400, 300, 300]

    @Test func runningPastHalfwayOffersATaste() {
        let s = suggest([session(0, stage: 3, runs: halfway, feltGood: true)], at: 1)
        #expect(s.decision == .taste)
        #expect(s.stageIndex == 3)
        #expect(s.sessionInStage == 2)
        #expect(s.schedule == ProgressionPlan.taste(of: 3))
        #expect(ActivePlan(s).isTaste)
        // Stay steady: the next session of the week.
        #expect(s.alternative == ActivePlan(schedule: ProgressionPlan.fiveK[3].schedule, stageIndex: 3, sessionInStage: 2))
        #expect(s.position.decision == .proceed)
        #expect(s.position.sessionInStage == 2)
    }

    @Test func notFarEnough() {
        // 6:20 is under the 6:30 halfway mark.
        #expect(suggest([session(0, stage: 3, runs: [380, 380, 380, 380], feltGood: true)], at: 1).decision == .proceed)
    }

    @Test func notEnoughBlocks() {
        #expect(suggest([session(0, stage: 3, runs: [400, 300, 300, 300], feltGood: true)], at: 1).decision == .proceed)
    }

    @Test func needsFeltGood() {
        #expect(suggest([session(0, stage: 3, runs: halfway)], at: 1).decision == .proceed)
    }

    @Test func troubleBlocks() {
        for spoiler in [session(0, stage: 3, runs: halfway, feltGood: true, feeling: .tough),
                        session(0, stage: 3, runs: halfway, feltGood: true, comfortable: false)] {
            #expect(suggest([spoiler], at: 1).decision != .taste)
        }
    }

    @Test func openInjuryBlocks() {
        #expect(suggest([session(0, stage: 3, runs: halfway, feltGood: true)], at: 1, injury: true).decision == .proceed)
    }

    @Test func aGapBlocks() {
        #expect(suggest([session(0, stage: 3, runs: halfway, feltGood: true)], at: 8).decision == .repeatAfterGap)
    }

    @Test func weekSevenTasteAtSeventeenThirty() {
        let s = suggest([session(0, stage: 6, runs: [1050, 900], feltGood: true)], at: 1)
        #expect(s.decision == .taste)
        #expect(s.schedule.blocks == ProgressionPlan.taste(of: 6)!.blocks)
    }

    @Test func fullLengthTwiceIsAnEarlyStepUpNotATaste() {
        let full = [480, 480, 300, 300]
        let s = suggest([session(0, stage: 3, runs: full, feltGood: true), session(2, stage: 3, runs: full, feltGood: true)], at: 3)
        #expect(s.decision == .advanceEarly)
    }

    @Test func fullLengthOnceIsATaste() {
        let s = suggest([session(0, stage: 3, runs: [480, 480, 300, 300], feltGood: true)], at: 1)
        #expect(s.decision == .taste)
    }

    @Test func goodTasteStepsUp() {
        let h = [session(0, stage: 3, runs: halfway, feltGood: true), taste(2, stage: 3, session: 2)]
        let s = suggest(h, at: 3)
        #expect(s.decision == .advance)
        #expect(s.stageIndex == 4)
        #expect(s.sessionInStage == 1)
    }

    @Test func toughTasteKeepsTheWeekWithoutSteppingBack() {
        let h = [session(0, stage: 3, runs: halfway, feltGood: true), taste(2, stage: 3, session: 2, feeling: .tough)]
        let s = suggest(h, at: 3)
        #expect(s.stageIndex == 3)
        #expect(s.sessionInStage == 2)
        #expect(s.decision == .maintain)
        #expect(s.schedule == ProgressionPlan.fiveK[3].schedule)
    }

    @Test func incompleteTasteKeepsTheWeek() {
        let h = [session(0, stage: 3, runs: halfway, feltGood: true), taste(2, stage: 3, session: 2, completed: false)]
        let s = suggest(h, at: 3)
        #expect(s.stageIndex == 3)
        #expect(s.decision == .maintain)
    }

    @Test func painfulTasteStillStepsBack() {
        let h = [session(0, stage: 3, runs: halfway, feltGood: true), taste(2, stage: 3, session: 2, knee: .painful)]
        #expect(suggest(h, at: 3).decision == .stepBack)
    }

    @Test func aTasteDoesntOfferAnotherTaste() {
        var t = taste(2, stage: 3, session: 2, feeling: .tough)
        t.checkIn?.reasons = [Deviation.Kind.runExtended.rawValue: .feltGood]
        t.deviations = [.runExtended]
        #expect(suggest([session(0, stage: 3), t], at: 3).decision != .taste)
    }

    @Test func goodWeekSevenTasteStepsUpToWeekEight() {
        let h = [session(0, stage: 6, runs: [1050, 900], feltGood: true), taste(2, stage: 6, session: 2)]
        let s = suggest(h, at: 3)
        #expect(s.stageIndex == 7)
        #expect(s.decision == .advance)
    }
}

/// (b): the step-up to next week was declined twice in a row.
@Suite struct DeclinedStepUpTasteTests {
    /// Week 4 done (3 good sessions), then session 3 run again after each declined step-up.
    private func weekDone() -> [SessionOutcome] {
        [session(0, stage: 3, session: 1), session(2, stage: 3, session: 2), session(4, stage: 3, session: 3)]
    }

    @Test func oneDeclineStillOffersTheStepUp() {
        let h = weekDone() + [session(6, stage: 3, session: 3)]
        let s = suggest(h, at: 7)
        #expect(s.decision == .advance)
        #expect(s.stageIndex == 4)
    }

    @Test func twoDeclinesOfferATaste() {
        let h = weekDone() + [session(6, stage: 3, session: 3), session(8, stage: 3, session: 3)]
        let s = suggest(h, at: 9)
        #expect(s.decision == .taste)
        #expect(s.stageIndex == 3)
        #expect(s.sessionInStage == 3)
        #expect(s.schedule == ProgressionPlan.taste(of: 3))
        #expect(s.reason.contains("taste of 8 min"))
        // Stay steady: week 4 again.
        #expect(s.alternative == ActivePlan(schedule: ProgressionPlan.fiveK[3].schedule, stageIndex: 3, sessionInStage: 3))
        #expect(s.position.stageIndex == 3)
    }

    @Test func sessionsThatDidntEarnItDontCount() {
        let h = weekDone() + [
            session(6, stage: 3, session: 3),                   // first step-up kept off; earned it again
            session(8, stage: 3, session: 3, feeling: .tough),  // second kept off; didn't earn it: ignored
        ]
        #expect(suggest(h, at: 9).decision == .repeatSession)
        let more = h + [session(10, stage: 3, session: 3)]     // earned it: the step-up comes as a taste
        #expect(suggest(more, at: 11).decision == .taste)
    }

    @Test func painResetsTheCount() {
        let h = weekDone() + [
            session(6, stage: 3, session: 3),
            session(8, stage: 3, session: 3, knee: .painful),   // back to week 3
            session(10, stage: 2, session: 1), session(12, stage: 2, session: 2), session(14, stage: 2, session: 3),
            session(16, stage: 3, session: 1), session(18, stage: 3, session: 2), session(20, stage: 3, session: 3),
            session(22, stage: 3, session: 3),                  // one decline since
        ]
        #expect(suggest(h, at: 23).decision == .advance)
    }

    /// J3: an open injury note holds the regular step-up too, so there's no step-up to taste instead of.
    @Test func openInjuryNoteBlocksTheTasteAndHoldsTheStepUp() {
        let h = weekDone() + [session(6, stage: 3, session: 3), session(8, stage: 3, session: 3)]
        #expect(suggest(h, at: 9, injury: true).decision == .holdForInjury)
    }
}

/// M9: the runner asks for a taste in the chat; code checks the limits.
@Suite struct RequestedTasteTests {
    private let position = Suggestion(stageIndex: 3, sessionInStage: 2, decision: .proceed, reason: "")

    @Test func aTasteOfNextWeek() {
        let s = ProgressionRules.requestedTaste(position: position, lastCheckIn: CheckIn(feeling: .great, comfortable: true, knee: .none),
                                                hasOpenInjury: false)
        #expect(s?.decision == .taste)
        #expect(s?.stageIndex == 3)
        #expect(s?.sessionInStage == 2)
        #expect(s?.schedule == ProgressionPlan.taste(of: 3))
        #expect(s?.alternative == ActivePlan(position))
    }

    @Test func neverWithPain() {
        for knee in [PainLevel.mild, .painful] {
            #expect(ProgressionRules.requestedTaste(position: position, lastCheckIn: CheckIn(feeling: .okay, comfortable: true, knee: knee),
                                                    hasOpenInjury: false) == nil)
        }
    }

    @Test func neverTwoWeeksAheadOfWhatWasRun() {
        for decision in [Decision.advance, .advanceFromManual] {
            let stepped = Suggestion(stageIndex: 4, sessionInStage: 1, decision: decision, reason: "")
            #expect(ProgressionRules.requestedTaste(position: stepped, lastCheckIn: nil, hasOpenInjury: false) == nil)
        }
    }

    @Test func neverWithAnOpenInjuryNote() {
        #expect(ProgressionRules.requestedTaste(position: position, lastCheckIn: nil, hasOpenInjury: true) == nil)
    }

    @Test func intoWeekEightOnlyAsTheSpecialTaste() {
        let week7 = Suggestion(stageIndex: 6, sessionInStage: 1, decision: .proceed, reason: "")
        #expect(ProgressionRules.requestedTaste(position: week7, lastCheckIn: nil, hasOpenInjury: false)?.schedule.blocks
                == ProgressionPlan.taste(of: 6)!.blocks)
        let week8 = Suggestion(stageIndex: 7, sessionInStage: 1, decision: .maintain, reason: "")
        #expect(ProgressionRules.requestedTaste(position: week8, lastCheckIn: nil, hasOpenInjury: false) == nil)
    }
}
