import Foundation
import Testing
@testable import RunSteadyKit

/// J3 (1): what the check-in's card offers, and so what Steady names.
@Suite struct NextChoiceTests {
    private let week6 = Suggestion(stageIndex: 5, sessionInStage: 1, decision: .advance, reason: "")
    private let own = ActivePlan(schedule: Schedule(name: "My schedule", warmUp: 300, run: 480, walk: 90, rounds: 3, coolDown: 300))

    @Test func theSamePlanIsConfirmed() {
        #expect(NextChoice.after(week6, plan: ActivePlan(week6), hasOpenInjury: false) == .confirm(ActivePlan(week6)))
    }

    @Test func sameIntervalsOnThePlanAreConfirmed() {
        // Week 9's Easy is week 8's.
        let next = Suggestion(stageIndex: 7, sessionInStage: 3, decision: .stepBack, reason: "")
        let current = ActivePlan(Suggestion(stageIndex: 8, sessionInStage: 3, decision: .proceed, reason: ""))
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
