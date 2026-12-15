import Foundation
import Testing
@testable import RunSteadyKit

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
/// 3 × 3 min run / 2 min walk, 5 min warm-up and cool-down.
private let plan = Schedule(name: "T", warmUp: 300, run: 180, walk: 120, rounds: 3, coolDown: 300)

/// Builds a record. `runs`/`walks` are actual seconds per round; missing entries mean the segment never happened.
private func record(
    _ schedule: Schedule = plan, runs: [Int], walks: [Int], stage: Int? = 2
) -> SessionRecord {
    var segments = [SegmentRecord(kind: .warmUp, round: 0, target: schedule.warmUp, actual: schedule.warmUp)]
    for (i, run) in runs.enumerated() {
        segments.append(SegmentRecord(kind: .run, round: i + 1, target: schedule.runTarget(round: i + 1) ?? schedule.extraRun,
                                      actual: run))
        if i < walks.count {
            segments.append(SegmentRecord(kind: .walk, round: i + 1, target: schedule.walkTarget(round: i + 1) ?? schedule.extraWalk,
                                          actual: walks[i]))
        }
    }
    segments.append(SegmentRecord(kind: .coolDown, round: 0, target: schedule.coolDown, actual: schedule.coolDown))
    return SessionRecord(startedAt: t0, schedule: schedule, stageIndex: stage, sessionInStage: stage == nil ? nil : 1,
                         segments: segments, distanceMeters: 3000, averageHeartRate: nil)
}

private func kinds(_ deviations: [Deviation]) -> [Deviation.Kind] { deviations.map(\.kind) }

@Suite struct RunAnalysisTests {
    @Test func noiseThresholdIsTwentySecondsOrTenPercent() {
        #expect(!RunAnalysis.isNotable(difference: 19, target: 60))
        #expect(RunAnalysis.isNotable(difference: 20, target: 60))
        #expect(!RunAnalysis.isNotable(difference: 89, target: 900))
        #expect(RunAnalysis.isNotable(difference: 90, target: 900))
        #expect(!RunAnalysis.isNotable(difference: -30, target: 60))
    }

    @Test func runAsPlannedHasNoDeviations() {
        let r = record(runs: [185, 179, 195], walks: [125, 120, 110])
        #expect(RunAnalysis.deviations(in: r).isEmpty)
    }

    @Test func walkExtendedCollectsLongRoundsAndAllExtraTime() {
        // 4 rounds: walks 1–3 are planned, the one after run 4 is cool-down (G7).
        let four = Schedule(name: "T4", warmUp: 300, run: 180, walk: 120, rounds: 4, coolDown: 300)
        let r = record(four, runs: [180, 180, 180, 180], walks: [180, 130, 170, 400])
        let d = RunAnalysis.deviations(in: r)
        #expect(kinds(d) == [.walkExtended])
        #expect(d[0].rounds == [1, 3])
        #expect(d[0].seconds == 120) // includes the 10 s of round 2, not the closing walk
    }

    // Week 2 shape: 6 × 2 min run / 2 min walk, 10 min planned walking (no walk after the last run).
    private let week2 = Schedule(name: "W2", warmUp: 300, run: 120, walk: 120, rounds: 6, coolDown: 300)

    @Test func oneModeratelyLongWalkIsNotEnough() {
        // One round only (needs 2), 50 s total (needs 72 s), 42% (needs > 75%).
        let r = record(week2, runs: Array(repeating: 120, count: 6), walks: [170, 120, 120, 120, 120, 120])
        #expect(RunAnalysis.deviations(in: r).isEmpty)
    }

    @Test func twoLongWalksNeedEnoughTotalTime() {
        let short = record(week2, runs: Array(repeating: 120, count: 6), walks: [145, 145, 120, 120, 120, 120])
        #expect(RunAnalysis.deviations(in: short).isEmpty) // 50 s < max(60, 60)
        let long = record(week2, runs: Array(repeating: 120, count: 6), walks: [160, 160, 120, 120, 120, 120])
        #expect(kinds(RunAnalysis.deviations(in: long)) == [.walkExtended]) // 80 s
    }

    @Test func singleWalkFarOverTargetCounts() {
        let r = record(week2, runs: Array(repeating: 120, count: 6), walks: [215, 120, 120, 120, 120, 120]) // +79%
        #expect(kinds(RunAnalysis.deviations(in: r)) == [.walkExtended])
        let justUnder = record(week2, runs: Array(repeating: 120, count: 6), walks: [210, 120, 120, 120, 120, 120]) // +75%
        #expect(RunAnalysis.deviations(in: justUnder).isEmpty)
    }

    @Test func manySmallOverrunsAreNotEnoughBelowAQuarter() {
        let r = record(week2, runs: Array(repeating: 120, count: 6), walks: Array(repeating: 135, count: 6)) // 90 s, 12.5%
        #expect(RunAnalysis.deviations(in: r).isEmpty)
    }

    @Test func totalOverAQuarterCountsEvenWithoutLongRounds() {
        // 4 × 5 min run / 1 min walk. 19 s over each (under the noise floor), 32% in total.
        let short = Schedule(name: "S", warmUp: 300, run: 300, walk: 60, rounds: 4, coolDown: 300)
        let r = record(short, runs: [300, 300, 300, 300], walks: [79, 79, 79])
        let d = RunAnalysis.deviations(in: r)
        #expect(kinds(d) == [.walkExtended])
        #expect(d[0].rounds.isEmpty)
        #expect(d[0].seconds == 57)
    }

    @Test func fewRoundsNeedOnlyOneLongWalk() {
        // Week 5 shape: 3 rounds, so one long round is enough; total must still reach 60 s.
        let week5 = Schedule(name: "W5", warmUp: 300, run: 480, walk: 120, rounds: 3, coolDown: 300)
        let r = record(week5, runs: [480, 480, 480], walks: [185, 120, 120])
        #expect(kinds(RunAnalysis.deviations(in: r)) == [.walkExtended])
    }

    @Test func runExtended() {
        let r = record(runs: [240, 180, 180], walks: [120, 120, 120])
        let d = RunAnalysis.deviations(in: r)
        #expect(kinds(d) == [.runExtended])
        #expect(d[0].rounds == [1])
        #expect(d[0].seconds == 60)
    }

    @Test func extraRoundsAreNotCountedAsExtendedSegments() {
        let r = record(runs: [180, 180, 180, 180], walks: [120, 120, 120, 120])
        let d = RunAnalysis.deviations(in: r)
        #expect(kinds(d) == [.extraRounds])
        #expect(d[0].rounds == [4])
        #expect(d[0].seconds == 300)
    }

    @Test func tinyExtraRoundIsNoise() {
        let r = record(runs: [180, 180, 180, 8], walks: [120, 120, 120])
        #expect(RunAnalysis.deviations(in: r).isEmpty)
    }

    @Test func stoppedEarlyWithMissingRounds() {
        let r = record(runs: [180, 180], walks: [120])
        let d = RunAnalysis.deviations(in: r)
        #expect(kinds(d) == [.stoppedEarly])
        #expect(d[0].rounds == [3])
        #expect(d[0].seconds == 180) // missing run time only
    }

    @Test func skippingTheLastWalkIsNotStoppingEarly() {
        let r = record(runs: [180, 180, 180], walks: [120, 120])
        #expect(RunAnalysis.deviations(in: r).isEmpty)
    }

    @Test func finalRunCutShortCountsAsStoppedEarly() {
        let r = record(runs: [180, 180, 60], walks: [120, 120])
        let d = RunAnalysis.deviations(in: r)
        #expect(kinds(d) == [.stoppedEarly])
        #expect(d[0].rounds == [3])
        #expect(d[0].seconds == 120)
    }

    @Test func easierManualRunComparedToPlan() {
        let easy = Schedule(name: "Easy", warmUp: 300, run: 60, walk: 120, rounds: 4, coolDown: 300)
        let r = record(easy, runs: [60, 60, 60, 60], walks: [120, 120, 120, 120], stage: nil)
        let d = RunAnalysis.deviations(in: r, plannedSchedule: plan)
        #expect(kinds(d) == [.easierThanPlan])
        #expect(d[0].seconds == 540 - 240)
    }

    @Test func easierThanPlanOnlyForManualSessions() {
        let r = record(runs: [180, 180, 180], walks: [120, 120, 120])
        let harder = Schedule(name: "H", warmUp: 300, run: 300, walk: 120, rounds: 4, coolDown: 300)
        #expect(RunAnalysis.deviations(in: r, plannedSchedule: harder).isEmpty)
    }

    @Test func manualRunAtPlanLevelIsNotEasier() {
        let r = record(runs: [180, 180, 180], walks: [120, 120, 120], stage: nil)
        #expect(RunAnalysis.deviations(in: r, plannedSchedule: plan).isEmpty)
    }

    @Test func severalDeviationsComeInFixedOrderWithStableIds() {
        let r = record(runs: [240, 180, 180, 180], walks: [200, 120, 120])
        let d = RunAnalysis.deviations(in: r)
        #expect(kinds(d) == [.runExtended, .walkExtended, .extraRounds])
        #expect(d.map(\.id) == ["runExtended", "walkExtended", "extraRounds"])
        #expect(RunAnalysis.deviations(in: r) == d)
    }
}

/// M3: per-segment targets; exercise blocks never count.
@Suite struct MixAnalysisTests {
    private let mix = Schedule(name: "Mix", warmUp: 300, blocks: [
        .runWalk(rounds: 2, run: 300, walk: 120),
        .exercise(target: 300),
        .runWalk(rounds: 2, run: 480, walk: 180),
    ], coolDown: 300)

    private func mixRecord(runs: [Int], walks: [Int: Int] = [:], exercise: Int = 300) -> SessionRecord {
        var segments = [SegmentRecord(kind: .warmUp, round: 0, target: 300, actual: 300)]
        for (i, actual) in runs.enumerated() {
            let round = i + 1
            segments.append(SegmentRecord(kind: .run, round: round, target: mix.runTarget(round: round) ?? 480, actual: actual))
            if round == 2 { segments.append(SegmentRecord(kind: .exercise, round: 2, target: 300, actual: exercise)) }
            if let walk = walks[round] {
                segments.append(SegmentRecord(kind: .walk, round: round, target: mix.walkTarget(round: round) ?? 180, actual: walk))
            }
        }
        segments.append(SegmentRecord(kind: .coolDown, round: 0, target: 300, actual: 300))
        return SessionRecord(startedAt: t0, schedule: mix, stageIndex: 3, sessionInStage: 1, segments: segments,
                             distanceMeters: 4000, averageHeartRate: nil)
    }

    @Test func onTargetMixHasNoDeviations() {
        #expect(RunAnalysis.deviations(in: mixRecord(runs: [300, 300, 480, 480], walks: [1: 120, 3: 180])).isEmpty)
    }

    @Test func runsAreJudgedAgainstTheirOwnBlock() {
        // 480 s in round 1 (target 300) is long; 480 s in round 3 is on target.
        let d = RunAnalysis.deviations(in: mixRecord(runs: [480, 300, 480, 480], walks: [1: 120, 3: 180]))
        #expect(d.first { $0.kind == .runExtended }?.rounds == [1])
    }

    @Test func longExerciseIsNotAWalkBreak() {
        let d = RunAnalysis.deviations(in: mixRecord(runs: [300, 300, 480, 480], walks: [1: 120, 3: 180], exercise: 900))
        #expect(d.isEmpty)
    }

    @Test func stoppedEarlyCountsTheMissingRunsOfTheirBlock() {
        let d = RunAnalysis.deviations(in: mixRecord(runs: [300, 300, 480], walks: [1: 120, 3: 180]))
        let stopped = d.first { $0.kind == .stoppedEarly }
        #expect(stopped?.rounds == [4])
        #expect(stopped?.seconds == 480)
    }

    @Test func extraRoundsAreJudgedOnTheLastBlock() {
        let d = RunAnalysis.deviations(in: mixRecord(runs: [300, 300, 480, 480, 400], walks: [1: 120, 3: 180, 4: 180]))
        #expect(d.contains { $0.kind == .extraRounds })
    }
}
