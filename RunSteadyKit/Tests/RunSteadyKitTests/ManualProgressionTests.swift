import Foundation
import Testing
@testable import RunSteadyKit

private let day: TimeInterval = 86_400
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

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

private func planned(_ days: Double, stage: Int, slot: Int = 1) -> SessionOutcome {
    SessionOutcome(date: t0.addingTimeInterval(days * day), stageIndex: stage, sessionInStage: slot,
                   completedPlannedRounds: true, checkIn: CheckIn(feeling: .okay, comfortable: true, knee: .none),
                   schedule: ProgressionPlan.session(stage: stage, slot: slot).schedule)
}

private func manual(
    _ days: Double, _ schedule: Schedule, ran: [Int]? = nil, completed: Bool = true,
    feeling: Feeling = .great, comfortable: Bool = true, complaint: Int = 1, checkedIn: Bool = true
) -> SessionOutcome {
    SessionOutcome(date: t0.addingTimeInterval(days * day), stageIndex: nil, completedPlannedRounds: completed,
                   checkIn: checkedIn ? CheckIn(feeling: feeling, comfortable: comfortable, complaint: complaint) : nil,
                   schedule: schedule, allRuns: ran)
}

private func suggest(_ history: [SessionOutcome], at days: Double, injury: Bool = false) -> Suggestion {
    ProgressionRules.suggestion(history: history, now: t0.addingTimeInterval(days * day), hasOpenInjury: injury)
}

private func place(_ s: Suggestion) -> Position { Position(stage: s.stageIndex, slot: s.sessionInStage) }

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

/// T14 (3): the fold over own runs. Below the current session: ignored. Covering it: counts as it. Beyond it: the
/// session it scored, at most one week further, when 2 of the last 3 good own runs reach that far.
@Suite struct ManualProgressionTests {
    /// Week 4's Easy done: the plan is at week 5's Settle.
    private let atWeekFive = [planned(0, stage: 3, slot: 3)]
    private let fourByEight = schedule(run: 480, walk: 90, rounds: 4)

    @Test func anOwnRunCoveringTheCurrentSessionCountsAsIt() {
        let s = suggest(atWeekFive + [manual(2, schedule(run: 360, walk: 180, rounds: 4))], at: 3)
        #expect(place(s) == at(5, .stretch))
        #expect(s.decision == .proceed)
    }

    @Test func anOwnRunBelowTheCurrentSessionIsIgnored() {
        let s = suggest(atWeekFive + [manual(2, schedule(run: 240, walk: 120, rounds: 4))], at: 3)
        #expect(place(s) == at(5, .settle))
        #expect(s.decision == .advance)
    }

    @Test func oneRunBeyondCountsAsTheCurrentSession() {
        let s = suggest(atWeekFive + [manual(2, fourByEight)], at: 3)
        #expect(place(s) == at(5, .stretch))
        #expect(s.decision == .proceed)
    }

    @Test func twoOfTheLastThreeReachingFurtherCatchUp() {
        let s = suggest(atWeekFive + [manual(2, fourByEight), manual(4, fourByEight)], at: 5)
        // Counted as week 6's Settle: next is week 6's test.
        #expect(place(s) == at(6, .test))
        #expect(s.decision == .advanceFromManual)
        #expect(s.reason.contains("Week 6 · Settle"))
    }

    @Test func aLowerRunBetweenStillLeavesTwoOfThree() {
        let low = schedule(run: 360, walk: 180, rounds: 4) // week 5's Settle: below week 5's Stretch, ignored
        let s = suggest(atWeekFive + [manual(2, fourByEight), manual(4, low), manual(6, fourByEight)], at: 7)
        #expect(place(s) == at(6, .test))
    }

    @Test func oneOfTheLastThreeIsNotEnough() {
        let low = schedule(run: 360, walk: 180, rounds: 4)
        let h = atWeekFive + [manual(2, fourByEight), manual(4, low), manual(6, low), manual(8, fourByEight)]
        // 4 × 8 doesn't cover week 5's Stretch (a 10-min run), so it stays.
        #expect(place(suggest(h, at: 9)) == at(5, .stretch))
    }

    @Test func atMostOneWeekPastTheCurrentSession() {
        // At week 4's Settle; 3 × 10 is week 7's Settle, but counts as week 5's Stretch at most.
        let tenByThree = schedule(run: 600, walk: 120, rounds: 3)
        let s = suggest([planned(0, stage: 2, slot: 3), manual(2, tenByThree), manual(4, tenByThree)], at: 5)
        #expect(place(s) == at(5, .easy))
        #expect(s.decision == .advanceFromManual)
        #expect(s.optionalEasy != nil)
    }

    @Test func scoredOnWhatWasRun() {
        // 3 × 8 run as 4 × 8, twice: week 6's Settle.
        let threeByEight = schedule(run: 480, walk: 90, rounds: 3)
        let four = [480, 480, 480, 480]
        let s = suggest(atWeekFive + [manual(2, threeByEight, ran: four), manual(4, threeByEight, ran: four)], at: 5)
        #expect(place(s) == at(6, .test))
    }

    @Test func aShortenedOwnRunStillCountsAtWhatWasDone() {
        // 4 × 6 stopped after three runs: week 4's Settle, below week 5's Settle.
        let s = suggest(atWeekFive + [manual(2, schedule(run: 360, walk: 180, rounds: 4), ran: [360, 360, 360],
                                             completed: false)], at: 3)
        #expect(place(s) == at(5, .settle))
        // At week 4's Settle it counts.
        let h = [planned(0, stage: 2, slot: 3), manual(2, schedule(run: 360, walk: 180, rounds: 4), ran: [360, 360, 360],
                                                       completed: false)]
        #expect(place(suggest(h, at: 3)) == at(4, .stretch))
    }

    @Test func restFirst() {
        // 3 × 10 covers week 5's Stretch; a day after the one before it doesn't count, also not toward catching up.
        let tenByThree = schedule(run: 600, walk: 120, rounds: 3)
        let h = atWeekFive + [manual(2, tenByThree), manual(3, tenByThree)]
        let s = suggest(h, at: 3.5)
        #expect(s.decision == .restFirst)
        #expect(place(s) == at(5, .stretch))
        // Rested again: all three reach week 6's Settle (the furthest 3 × 10 covers up to week 6).
        #expect(place(suggest(h + [manual(5, tenByThree)], at: 6)) == at(6, .test))
    }

    @Test func onlyGoodOwnRunsCount() {
        for run in [
            manual(2, fourByEight, feeling: .tough),
            manual(2, fourByEight, comfortable: false),
            manual(2, fourByEight, complaint: 2, checkedIn: false),
        ] {
            #expect(place(suggest(atWeekFive + [run], at: 3)) == at(5, .settle))
        }
        // Complaints of 2 still count.
        #expect(place(suggest(atWeekFive + [manual(2, fourByEight, complaint: 2)], at: 3)) == at(5, .stretch))
    }

    @Test func complaintsComeFirst() {
        let s = suggest(atWeekFive + [manual(2, fourByEight, complaint: 4)], at: 3)
        #expect(s.decision == .stepBack)
        #expect(place(s) == at(4, .easy))
    }

    /// T4: the watch folds without check-ins, so own runs never count there.
    @Test func withoutCheckInsOwnRunsNeverCount() {
        let h = atWeekFive + [manual(2, fourByEight, checkedIn: false), manual(4, fourByEight, checkedIn: false)]
        #expect(place(suggest(h, at: 5)) == at(5, .settle))
    }

    @Test func anOwnRunStartsThePlan() {
        let s = suggest([manual(0, schedule(run: 180, rounds: 6))], at: 1)
        #expect(place(s) == at(1, .stretch))
        #expect(s.decision == .proceed)
        // Below week 1: not started.
        #expect(suggest([manual(0, schedule(run: 30, rounds: 4))], at: 1).decision == .start)
    }

    @Test func notStartedTwoRunsCatchUpOneWeek() {
        let sixByThree = schedule(run: 180, rounds: 6)
        let s = suggest([manual(0, sixByThree), manual(2, sixByThree)], at: 3)
        // The second counts as week 2's Stretch (week 3's Stretch, capped at week 2): next week 2's Easy.
        #expect(place(s) == at(2, .easy))
        #expect(s.decision == .advanceFromManual)
    }

    @Test func plannedRunAfterCatchingUpCountsInTheNewWeek() {
        let h = atWeekFive + [manual(2, fourByEight), manual(4, fourByEight), planned(6, stage: 5, slot: 2)]
        let s = suggest(h, at: 7)
        #expect(place(s) == at(6, .easy))
    }

    @Test func gapAfterCatchingUpRepeatsTheSessionBefore() {
        let s = suggest(atWeekFive + [manual(2, fourByEight), manual(4, fourByEight)], at: 11)
        #expect(s.decision == .repeatAfterGap)
        #expect(place(s) == at(6, .settle))
    }

    /// J3: the hold after catching up goes back to where the plan was.
    @Test func anOpenNoteHoldsCatchingUp() {
        let s = suggest(atWeekFive + [manual(2, fourByEight), manual(4, fourByEight)], at: 5, injury: true)
        #expect(s.decision == .holdForInjury)
        #expect(place(s) == at(5, .stretch))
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
