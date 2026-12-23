import Foundation
import Testing
@testable import RunSteadyKit

private func schedule(run: Int, walk: Int = 60, rounds: Int) -> Schedule {
    Schedule(name: "My schedule", warmUp: 300, run: run, walk: walk, rounds: rounds, coolDown: 300)
}

/// Single runs with walks between (minutes), like the plan's ladders.
private func ladder(_ runs: [Int], walks: [Int]) -> Schedule {
    Schedule(name: "My schedule", warmUp: 300, blocks: runs.enumerated().map { index, run in
        .runWalk(rounds: 1, run: run * 60, walk: (index < walks.count ? walks[index] : walks.last ?? 0) * 60)
    }, coolDown: 300)
}

private func at(_ week: Int, _ role: SessionRole) -> Position {
    Position(stage: week - 1, slot: ProgressionPlan.weeks[week - 1].slot(of: role)!)
}

/// T14: where a schedule of the runner's own sits on the plan: a plan session, not a week.
@Suite struct OwnPositionTests {
    @Test func anExactCopyOfAPlanSessionIsThatSession() {
        for (stage, week) in ProgressionPlan.weeks.enumerated() {
            for (index, session) in week.sessions.enumerated() where session.role != .easy {
                #expect(ProgressionPlan.position(of: session.schedule) == Position(stage: stage, slot: index + 1),
                        "week \(stage + 1) \(session.role.title)")
            }
        }
    }

    @Test func anEasyNeverCounts() {
        for week in ProgressionPlan.weeks {
            let easy = week.sessions[week.easySlot - 1].schedule
            if let position = ProgressionPlan.position(of: easy) {
                #expect(ProgressionPlan.session(position).role != .easy, "\(easy.summary)")
            }
        }
    }

    /// Seen on device: these all scored week 4 with `level(of:)`.
    @Test func whatDirkRan() {
        #expect(ProgressionPlan.position(of: schedule(run: 360, walk: 180, rounds: 4)) == at(5, .settle))
        let mix = Schedule(name: "Mix", warmUp: 300, blocks: [
            .runWalk(rounds: 1, run: 300, walk: 120), .runWalk(rounds: 3, run: 420, walk: 180),
        ], coolDown: 300)
        #expect(ProgressionPlan.position(of: mix) == at(5, .settle))
        #expect(ProgressionPlan.position(of: schedule(run: 480, walk: 90, rounds: 3)) == at(5, .settle))
        #expect(ProgressionPlan.position(of: schedule(run: 480, walk: 90, rounds: 4)) == at(6, .settle))
        #expect(ProgressionPlan.position(of: schedule(run: 600, walk: 120, rounds: 3)) == at(7, .settle))
        #expect(ProgressionPlan.position(of: schedule(run: 300, walk: 180, rounds: 4)) == at(4, .stretch))
        #expect(ProgressionPlan.position(of: schedule(run: 1800, walk: 0, rounds: 1)) == at(10, .goal))
    }

    /// The ladder isn't monotonic: 20 min non-stop covers week 6's test, but not week 5's Settle (24 min). "Every
    /// step up to it" scored it week 4.
    @Test func theFurthestCoveredNotEveryStepUpToIt() {
        #expect(ProgressionPlan.position(of: schedule(run: 1200, walk: 0, rounds: 1)) == at(6, .test))
    }

    @Test func walksAreIgnoredBeyondAnExactCopy() {
        // Week 9's Settle runs 18-12 with 2 min walks; with 3 min walks it is week 8's Stretch exactly.
        #expect(ProgressionPlan.position(of: ladder([18, 12], walks: [2])) == at(9, .settle))
        #expect(ProgressionPlan.position(of: ladder([18, 12], walks: [3])) == at(8, .stretch))
        // 4 × 6 with 1 min walks: no copy, still week 5's Settle.
        #expect(ProgressionPlan.position(of: schedule(run: 360, walk: 60, rounds: 4)) == at(5, .settle))
    }

    @Test func belowWeekOneHasNoPosition() {
        #expect(ProgressionPlan.position(of: schedule(run: 30, rounds: 4)) == nil)
    }

    @Test func exerciseNeverCounts() {
        let plain = schedule(run: 180, walk: 120, rounds: 5)
        var withExercise = plain
        withExercise.blocks.insert(.exercise(target: 1200), at: 0)
        #expect(ProgressionPlan.position(of: withExercise) == ProgressionPlan.position(of: plain))
    }

    @Test func positionsHaveTitles() {
        #expect(at(5, .settle).title == "Week 5 · Settle")
        #expect(at(10, .goal).title == "Week 10 · Goal")
    }
}

/// T14 (2): an own run scores on what was run: extra rounds and longer runs count, shortened ones at what was done.
@Suite struct OwnRunScoreTests {
    private let threeByEight = schedule(run: 480, walk: 90, rounds: 3)

    @Test func asPlannedIsTheSchedulesPosition() {
        #expect(ProgressionPlan.position(of: threeByEight, ran: [480, 480, 480]) == at(5, .settle))
    }

    @Test func anExtraRoundCounts() {
        #expect(ProgressionPlan.position(of: threeByEight, ran: [480, 480, 480, 480]) == at(6, .settle))
    }

    @Test func aShortenedRunCountsAtWhatWasDone() {
        // 4 × 6 stopped after three runs: 18 min, runs of 6: week 4's Settle (16 min, runs of 4).
        #expect(ProgressionPlan.position(of: schedule(run: 360, walk: 180, rounds: 4), ran: [360, 360, 360]) == at(4, .settle))
    }

    @Test func anExactCopyRunAsPlannedStaysThatSession() {
        // Week 8's Stretch covers week 9's Settle too (same runs, longer walks), but a copy run as planned is the copy.
        let stretch = ProgressionPlan.weeks[7].step.schedule
        #expect(ProgressionPlan.position(of: stretch, ran: [18 * 60, 12 * 60]) == at(8, .stretch))
        // Run longer than planned: what was run.
        #expect(ProgressionPlan.position(of: stretch, ran: [20 * 60, 12 * 60]) == at(9, .stretch))
    }

    @Test func aLimitCapsTheWeek() {
        // 3 × 10 is week 7's Settle; up to week 5 it is week 5's Stretch (28 min, a 10-min run).
        #expect(ProgressionPlan.position(of: schedule(run: 600, walk: 120, rounds: 3), ran: [600, 600, 600], upTo: 4)
            == at(5, .stretch))
    }
}

/// T14 (5, 6): an own schedule compared by position, and shown as what it counts as.
@Suite struct OwnScheduleOnThePlanTests {
    private let fiveSettle = ActivePlan(schedule: schedule(run: 360, walk: 180, rounds: 4))

    @Test func withAnOpenNoteAnOwnScheduleAtOrBelowTheProposalStays() {
        let stretch = Suggestion(stageIndex: 4, sessionInStage: 2, decision: .holdForInjury, reason: "")
        #expect(stretch.keepsOwn(fiveSettle, hasOpenInjury: true))
        // Week 5's Settle is no harder than week 5's Settle.
        let settle = Suggestion(stageIndex: 4, sessionInStage: 1, decision: .holdForInjury, reason: "")
        #expect(settle.keepsOwn(fiveSettle, hasOpenInjury: true))
        // Week 5's Stretch is harder than week 5's Settle (same week: `level(of:)` kept it).
        let ownStretch = ActivePlan(schedule: ProgressionPlan.weeks[4].step.schedule)
        #expect(!settle.keepsOwn(ownStretch, hasOpenInjury: true))
        // Below week 1: always easier.
        #expect(settle.keepsOwn(ActivePlan(schedule: schedule(run: 30, rounds: 4)), hasOpenInjury: true))
    }

    @Test func todayShowsWhatAnOwnScheduleCountsAs() {
        #expect(fiveSettle.title == "My schedule")
        #expect(fiveSettle.countsAsTitle == "My schedule ≈ Week 5 · Settle")
        #expect(ActivePlan(schedule: schedule(run: 30, rounds: 4)).countsAsTitle == "My schedule")
        let plan = ActivePlan(Suggestion(stageIndex: 2, sessionInStage: 2, decision: .proceed, reason: ""))
        #expect(plan.countsAsTitle == "Week 3 · Stretch")
    }
}
