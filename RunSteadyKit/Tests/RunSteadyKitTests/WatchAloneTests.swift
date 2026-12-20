import Foundation
import Testing
@testable import RunSteadyKit

private let day: TimeInterval = 86_400
private let hour: TimeInterval = 3600
/// A Monday, 07:00 UTC.
private let monday = Date(timeIntervalSince1970: 1_799_996_400)

/// A plan session as the watch records it, run as planned.
private func record(_ at: Date, stage: Int, slot: Int) -> SessionRecord {
    let schedule = ProgressionPlan.session(stage: stage, slot: slot).schedule
    let segments = [SegmentRecord(kind: .warmUp, round: 0, target: schedule.warmUp, actual: schedule.warmUp)]
        + schedule.intervalSegments.map { SegmentRecord(kind: $0.kind, round: $0.round, target: $0.target, actual: $0.target) }
        + [SegmentRecord(kind: .coolDown, round: 0, target: schedule.coolDown, actual: schedule.coolDown)]
    return SessionRecord(startedAt: at, schedule: schedule, stageIndex: stage, sessionInStage: slot, segments: segments,
                         distanceMeters: 3000, averageHeartRate: nil)
}

/// What the watch picks on its own (T4): the rules over its own runs, without check-ins; it can't offer anything.
private func watchPick(_ records: [SessionRecord], at now: Date) -> Suggestion {
    ProgressionRules.suggestion(history: records.map { SessionOutcome($0, checkIn: nil) }, now: now).whenIgnored
}

private func place(_ s: Suggestion) -> [Int] { [s.stageIndex, s.sessionInStage] }

/// T12 (1): the watch alone, folding a history with no phone plan and no check-ins.
@Suite struct WatchAloneTests {
    private let settle = record(monday, stage: 2, slot: 1)
    private let stretch = record(monday.addingTimeInterval(2 * day), stage: 2, slot: 2)

    @Test func settleStretchEasyWithinTheWindow() {
        #expect(place(watchPick([settle], at: monday.addingTimeInterval(day))) == [2, 2])
        let afterStretch = watchPick([settle, stretch], at: monday.addingTimeInterval(3 * day))
        #expect(place(afterStretch) == [2, 3])
        #expect(afterStretch.optionalEasy != nil)
        // The Easy on Friday, within 3 days of Wednesday's Stretch and 48 h after it: week 4.
        let easy = record(monday.addingTimeInterval(4 * day), stage: 2, slot: 3)
        let s = watchPick([settle, stretch, easy], at: monday.addingTimeInterval(5 * day))
        #expect(place(s) == [3, 1])
        #expect(s.decision == .advance)
    }

    @Test func runsLessThanFortyFourHoursApartDontStepUp() {
        let soon = record(monday.addingTimeInterval(day), stage: 2, slot: 2)
        let s = watchPick([settle, soon], at: monday.addingTimeInterval(2 * day))
        #expect(s.decision == .restFirst)
        #expect(place(s) == [2, 2])
        // From 44 h it counts.
        let rested = record(monday.addingTimeInterval(44 * hour), stage: 2, slot: 2)
        #expect(place(watchPick([settle, rested], at: monday.addingTimeInterval(3 * day))) == [2, 3])
    }

    @Test func fourDaysAfterTheStretchIsNextWeeksSettle() {
        let sunday = monday.addingTimeInterval(6 * day)
        let s = watchPick([settle, stretch], at: sunday)
        #expect(place(s) == [3, 1])
        #expect(s.decision == .easySkipped)
        // The same through the watch's gap handling of the plan it held after the Stretch.
        let held = watchPick([settle, stretch], at: stretch.startedAt.addingTimeInterval(hour))
        let adjusted = GapRule.adjust(ActivePlan(held), decision: held.decision, optionalEasy: held.optionalEasy,
                                      since: stretch.startedAt, now: sunday)
        #expect(adjusted?.plan == ActivePlan(s))
        #expect(adjusted?.isWelcomeBack == false)
        // And running it: on to week 4's Stretch, no missed session.
        let next = record(sunday, stage: 3, slot: 1)
        #expect(place(watchPick([settle, stretch, next], at: sunday.addingTimeInterval(day))) == [3, 2])
    }
}

/// T12 (3): the phone's plan wins once the phone decides after the watch's last run (T4).
@Suite struct WatchPlanSourceTests {
    private let plan = ActivePlan(Suggestion(stageIndex: 2, sessionInStage: 2, decision: .proceed, reason: ""))
    private let runEnd = monday.addingTimeInterval(hour)

    @Test func withoutRunsThePhonesPlan() {
        #expect(!WatchPlanSource.watchDecides(plan: plan, lastRunEnd: nil, phoneDecidedAt: nil))
    }

    @Test func aRunAfterThePhoneDecidedIsTheWatchsCall() {
        #expect(WatchPlanSource.watchDecides(plan: plan, lastRunEnd: runEnd, phoneDecidedAt: monday))
        #expect(WatchPlanSource.watchDecides(plan: plan, lastRunEnd: runEnd, phoneDecidedAt: nil))
    }

    @Test func thePhoneDecidingAfterTheRunWins() {
        #expect(!WatchPlanSource.watchDecides(plan: plan, lastRunEnd: runEnd, phoneDecidedAt: runEnd.addingTimeInterval(60)))
    }

    @Test func aManualScheduleAlwaysStays() {
        let own = ActivePlan(schedule: Schedule(name: "My schedule", warmUp: 300, run: 300, walk: 120, rounds: 4, coolDown: 300))
        #expect(!WatchPlanSource.watchDecides(plan: own, lastRunEnd: runEnd, phoneDecidedAt: nil))
    }

    @Test func thePhonesPlanReplacesTheWatchsPick() {
        let picked = ActivePlan(Suggestion(stageIndex: 2, sessionInStage: 3, decision: .proceed, reason: ""))
        // Decided after the run: replaces it ("Updated from iPhone").
        #expect(WatchPlanSource.replacesPick(picked, with: plan, decidedAt: runEnd.addingTimeInterval(60), lastRunEnd: runEnd))
        // An older decision arriving late doesn't.
        #expect(!WatchPlanSource.replacesPick(picked, with: plan, decidedAt: monday, lastRunEnd: runEnd))
        // The same session: nothing to replace.
        #expect(!WatchPlanSource.replacesPick(plan, with: plan, decidedAt: runEnd.addingTimeInterval(60), lastRunEnd: runEnd))
        #expect(!WatchPlanSource.replacesPick(nil, with: plan, decidedAt: runEnd.addingTimeInterval(60), lastRunEnd: runEnd))
    }

    /// The whole hand-over: the watch's own pick after its run, then the phone's plan once it decides.
    @Test func thePhonesPlanWinsAfterSync() {
        let settle = record(monday, stage: 2, slot: 1)
        let end = settle.startedAt.addingTimeInterval(Double(settle.duration))
        let phonePlan = ActivePlan(Suggestion(stageIndex: 2, sessionInStage: 1, decision: .repeatSession, reason: ""))
        func next(phoneDecidedAt: Date) -> ActivePlan {
            WatchPlanSource.watchDecides(plan: phonePlan, lastRunEnd: end, phoneDecidedAt: phoneDecidedAt)
                ? ActivePlan(watchPick([settle], at: end)) : phonePlan
        }
        // Before the check-in: the watch moves on to the Stretch itself.
        #expect(next(phoneDecidedAt: monday.addingTimeInterval(-day)).role == .stretch)
        // The check-in said it was hard: the phone repeats the Settle, and that wins.
        #expect(next(phoneDecidedAt: end.addingTimeInterval(600)) == phonePlan)
    }
}
