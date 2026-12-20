import Foundation
import Testing
@testable import RunSteadyKit

private let day: TimeInterval = 86_400
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func outcome(_ days: Double, stage: Int?, session: Int? = nil, knee: PainLevel = .none,
                     schedule: Schedule? = nil) -> SessionOutcome {
    SessionOutcome(date: t0.addingTimeInterval(days * day), stageIndex: stage, sessionInStage: session,
                   completedPlannedRounds: true, checkIn: CheckIn(feeling: .okay, comfortable: true, knee: knee),
                   schedule: schedule)
}

private func suggest(_ history: [SessionOutcome], at days: Double, injury: Bool = false) -> Suggestion {
    ProgressionRules.suggestion(history: history, now: t0.addingTimeInterval(days * day), hasOpenInjury: injury)
}

/// J3 (2): an open injury note holds the regular step-up too; with roles (T2) every step up: the Stretch after
/// the Settle, the next week after the Easy.
@Suite struct InjuryHoldTests {
    @Test func anOpenNoteHoldsTheStepUp() {
        let h = [outcome(0, stage: 2, session: 1), outcome(2, stage: 2, session: 2), outcome(4, stage: 2, session: 3)]
        #expect(suggest(h, at: 5).decision == .advance)
        let held = suggest(h, at: 5, injury: true)
        #expect(held.decision == .holdForInjury)
        #expect(held.stageIndex == 2)
        #expect(held.sessionInStage == 3)
        #expect(held.reason.contains("week 3"))
    }

    @Test func theStretchAfterTheSettleIsHeldToo() {
        let held = suggest([outcome(0, stage: 2, session: 1)], at: 2, injury: true)
        #expect(held.decision == .holdForInjury)
        #expect(held.role == .settle)
        #expect(held.stageIndex == 2)
    }

    @Test func itKeepsHoldingWhileTheNoteIsOpen() {
        let h = [outcome(0, stage: 2, session: 1), outcome(2, stage: 2, session: 2), outcome(4, stage: 2, session: 3),
                 outcome(6, stage: 2, session: 3)]
        let held = suggest(h, at: 7, injury: true)
        #expect(held.decision == .holdForInjury)
        #expect(held.stageIndex == 2)
        #expect(held.sessionInStage == 3)
    }

    @Test func theEasyIsntOptionalWithAnOpenNote() {
        let h = [outcome(0, stage: 2, session: 1), outcome(2, stage: 2, session: 2)]
        #expect(suggest(h, at: 3).optionalEasy != nil)
        let careful = suggest(h, at: 3, injury: true)
        #expect(careful.role == .easy)
        #expect(careful.optionalEasy == nil)
        // and it doesn't drop after 3 days
        #expect(suggest(h, at: 5.5, injury: true).role == .easy)
    }

    @Test func ownRunsCatchingUpAreHeldToo() {
        // T14: two own runs of week 4's Stretch at week 2's Easy catch up to week 3's Stretch (one week further).
        let above = ProgressionPlan.weeks[3].step.schedule
        let h = [outcome(0, stage: 1, session: 1), outcome(2, stage: nil, schedule: above), outcome(4, stage: nil, schedule: above)]
        #expect(suggest(h, at: 5).decision == .advanceFromManual)
        let held = suggest(h, at: 5, injury: true)
        #expect(held.decision == .holdForInjury)
        #expect(held.stageIndex == 1)
        #expect(held.sessionInStage == 3)
    }

    @Test func itNeverLoosensThePlan() {
        // No step up and after pain: the note changes nothing.
        func place(_ s: Suggestion) -> [Int] { [s.stageIndex, s.sessionInStage] }
        let stretch = [outcome(0, stage: 2, session: 2)]
        #expect(place(suggest(stretch, at: 2, injury: true)) == place(suggest(stretch, at: 2)))
        let pain = [outcome(0, stage: 2, session: 1), outcome(2, stage: 2, session: 2, knee: .painful)]
        #expect(suggest(pain, at: 3, injury: true) == suggest(pain, at: 3))
    }

    @Test func olderWatchesGetADecisionTheyKnow() {
        #expect(Decision.holdForInjury.wire == .maintain)
        #expect(Decision.restFirst.wire == .repeatSession)
        #expect(Decision.halfStep.wire == .maintain)
        #expect(Decision.easySkipped.wire == .advance)
        #expect(Decision.advance.wire == .advance)
    }
}

/// J4 (1): a run less than 48 hours (44 with grace) after the previous one doesn't count toward stepping up.
@Suite struct RestHoldTests {
    @Test func aStretchADayLaterDoesntCount() {
        let h = [outcome(0, stage: 2, session: 1), outcome(1, stage: 2, session: 2)]
        let s = suggest(h, at: 1.5)
        #expect(s.decision == .restFirst)
        #expect(s.stageIndex == 2)
        #expect(s.sessionInStage == 2)
        #expect(s.reason.contains("24 hours"))
    }

    /// The Easy banks nothing, so it needs no rest to move on.
    @Test func anEasyADayAfterTheStretchStillMovesOn() {
        let h = [outcome(0, stage: 2, session: 1), outcome(2, stage: 2, session: 2), outcome(3, stage: 2, session: 3)]
        let s = suggest(h, at: 4)
        #expect(s.decision == .advance)
        #expect(s.stageIndex == 3)
    }

    @Test func fortyFourHoursCountAsRested() {
        let h = [outcome(0, stage: 2, session: 1), outcome(2 - 4.0 / 24, stage: 2, session: 2)]
        #expect(suggest(h, at: 2.5).role == .easy)
        let short = [outcome(0, stage: 2, session: 1), outcome(2 - 4.1 / 24, stage: 2, session: 2)]
        #expect(suggest(short, at: 2.5).decision == .restFirst)
    }

    @Test func anyEarlierRunCountsAlsoAManualOne() {
        let easy = Schedule(name: "Mine", warmUp: 300, run: 30, walk: 120, rounds: 4, coolDown: 300)
        let h = [outcome(0, stage: 2, session: 1), outcome(2, stage: nil, schedule: easy), outcome(3, stage: 2, session: 2)]
        #expect(suggest(h, at: 4).decision == .restFirst)
    }

    @Test func aHardRunStillRepeatsAndPainStillStepsBack() {
        let pain = [outcome(0, stage: 2, session: 1), outcome(1, stage: 2, session: 2, knee: .painful)]
        #expect(suggest(pain, at: 2).decision == .stepBack)
        let sore = [outcome(0, stage: 2, session: 1), outcome(1, stage: 2, session: 2, knee: .mild)]
        #expect(suggest(sore, at: 2).decision == .repeatSession)
    }

    @Test func aManualRunAboveThePlanADayLaterDoesntPullItUp() {
        let above = ProgressionPlan.weeks[3].step.schedule
        let h = [outcome(0, stage: 1, session: 1), outcome(1, stage: nil, schedule: above)]
        let s = suggest(h, at: 2)
        #expect(s.decision == .restFirst)
        #expect(s.stageIndex == 1)
    }
}

/// J3 (1): what the check-in's card offers, and so what Steady names.
@Suite struct NextChoiceTests {
    private let week6 = Suggestion(stageIndex: 5, sessionInStage: 1, decision: .advance, reason: "")
    private let own = ActivePlan(schedule: Schedule(name: "My schedule", warmUp: 300, run: 480, walk: 90, rounds: 3, coolDown: 300))

    @Test func theSamePlanIsConfirmed() {
        #expect(NextChoice.after(week6, plan: ActivePlan(week6), hasOpenInjury: false) == .confirm(ActivePlan(week6)))
    }

    @Test func sameIntervalsOnThePlanAreConfirmed() {
        // The half step after week 3 (4 × 4 min / 3 min) has week 4's Settle's intervals.
        let next = Suggestion(stageIndex: 3, sessionInStage: 1, decision: .advance, reason: "")
        let current = ActivePlan(schedule: ProgressionPlan.halfStep(after: 2)!, stageIndex: 2, sessionInStage: 3)
        #expect(NextChoice.after(next, plan: current, hasOpenInjury: false) == .confirm(ActivePlan(next)))
    }

    @Test func aScheduleOfTheirOwnIsAlwaysOfferedTheRulesProposal() {
        // Even when the same proposal was kept off before (Keep mine): every check-in proposes it again.
        #expect(NextChoice.after(week6, plan: own, hasOpenInjury: false) == .decide(week6))
    }

    @Test func aDifferentPlanSessionIsADecision() {
        let current = ActivePlan(Suggestion(stageIndex: 4, sessionInStage: 3, decision: .proceed, reason: ""))
        #expect(NextChoice.after(week6, plan: current, hasOpenInjury: false) == .decide(week6))
    }

    @Test func withAnOpenNoteAnEasierScheduleOfTheirOwnStays() {
        let held = Suggestion(stageIndex: 5, sessionInStage: 3, decision: .holdForInjury, reason: "")
        // 3 × 8 / 1:30 is week 5's Settle, below week 6's Easy.
        #expect(NextChoice.after(held, plan: own, hasOpenInjury: true) == .confirm(own))
        // A harder own schedule is offered the easier session.
        let hard = ActivePlan(schedule: ProgressionPlan.weeks[7].step.schedule)
        #expect(NextChoice.after(held, plan: hard, hasOpenInjury: true) == .decide(held))
        // Without the note: the proposal as usual.
        #expect(NextChoice.after(held, plan: own, hasOpenInjury: false) == .decide(held))
    }

    @Test func aStepBackIsStillOfferedOverAnOwnSchedule() {
        let back = Suggestion(stageIndex: 2, sessionInStage: 3, decision: .stepBack, reason: "")
        #expect(NextChoice.after(back, plan: own, hasOpenInjury: true) == .decide(back))
    }
}
