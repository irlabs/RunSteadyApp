import Foundation
import Testing
@testable import RunSteadyKit

/// M1: a schedule is warm-up + blocks + cool-down.
@Suite struct BlocksTests {
    private let mix = Schedule(name: "Mix", warmUp: 300, blocks: [
        .runWalk(rounds: 2, run: 300, walk: 120),
        .runWalk(rounds: 2, run: 480, walk: 180),
    ], coolDown: 300)

    private let withExercise = Schedule(name: "Playground", warmUp: 300, blocks: [
        .runWalk(rounds: 2, run: 300, walk: 120),
        .exercise(target: 300),
        .runWalk(rounds: 2, run: 300, walk: 120),
    ], coolDown: 300)

    @Test func singleBlockInitMatchesTheOldShape() {
        let s = Schedule(name: "W4", warmUp: 300, run: 300, walk: 120, rounds: 4, coolDown: 300)
        #expect(s.blocks == [.runWalk(rounds: 4, run: 300, walk: 120)])
        #expect(s.rounds == 4)
        #expect(s.totalRunSeconds == 1200)
        #expect(s.totalWalkSeconds == 360)
        #expect(s.summary == "4 × 5 min run / 2 min walk")
    }

    @Test func mixSegmentsNumberRoundsAcrossBlocks() {
        let segments = mix.plannedSegments.map { "\($0.kind.rawValue)\($0.round):\($0.target)" }
        #expect(segments == [
            "warmUp0:300",
            "run1:300", "walk1:120", "run2:300", "walk2:120",
            "run3:480", "walk3:180", "run4:480",
            "coolDown0:300",
        ])
        #expect(mix.rounds == 4)
        #expect(mix.totalRunSeconds == 1560)
        #expect(mix.totalWalkSeconds == 120 * 2 + 180)
        #expect(mix.totalSeconds == 300 + 1560 + 420 + 300)
    }

    @Test func exerciseReplacesTheWalkBeforeIt() {
        let kinds = withExercise.plannedSegments.map { "\($0.kind.rawValue)\($0.round)" }
        #expect(kinds == ["warmUp0", "run1", "walk1", "run2", "exercise2", "run3", "walk3", "run4", "coolDown0"])
        #expect(withExercise.rounds == 4)
        #expect(withExercise.totalWalkSeconds == 240)
        #expect(withExercise.totalExerciseSeconds == 300)
    }

    @Test func targetsPerRound() {
        #expect(mix.runTarget(round: 2) == 300)
        #expect(mix.runTarget(round: 3) == 480)
        #expect(mix.runTarget(round: 5) == nil)
        #expect(mix.walkTarget(round: 3) == 180)
        #expect(mix.walkTarget(round: 4) == nil)
        #expect(withExercise.walkTarget(round: 2) == nil)
    }

    @Test func extraRoundsUseTheLastRunWalkBlock() {
        #expect(mix.extraRun == 480)
        #expect(mix.extraWalk == 180)
        #expect(mix.longestRun == 480)
    }

    @Test func summaries() {
        #expect(mix.summary == "2 × 5 min / 2 min, then 2 × 8 min / 3 min")
        #expect(withExercise.summary == "2 × 5 min / 2 min, then 5 min exercise, then 2 × 5 min / 2 min")
        let taste = Schedule(name: "T", warmUp: 300, blocks: [
            .runWalk(rounds: 1, run: 900, walk: 300), .runWalk(rounds: 1, run: 1200, walk: 0),
        ], coolDown: 300)
        #expect(taste.summary == "15 min run / 5 min walk / 20 min run")
        #expect(Schedule(name: "C", warmUp: 300, run: 1800, walk: 0, rounds: 1, coolDown: 300).summary == "30 min continuous run")
    }

    @Test func blockSummaries() {
        #expect(Block.runWalk(rounds: 2, run: 300, walk: 120).summary == "2 × 5 min run / 2 min walk")
        #expect(Block.exercise(target: 300).summary == "5 min exercise")
    }

    @Test func oldStoredSchedulesDecodeIntoOneBlock() throws {
        let json = #"{"name":"Week 3","warmUp":300,"run":180,"walk":120,"rounds":5,"coolDown":300}"#
        let s = try JSONDecoder().decode(Schedule.self, from: Data(json.utf8))
        #expect(s == Schedule(name: "Week 3", warmUp: 300, run: 180, walk: 120, rounds: 5, coolDown: 300))
    }

    @Test func blocksRoundTrip() throws {
        let data = try JSONEncoder().encode(withExercise)
        #expect(try JSONDecoder().decode(Schedule.self, from: data) == withExercise)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains(#""kind":"exercise""#))
    }

    @Test func oldRecordsDecode() throws {
        let json = #"""
        {"id":"7D5F0E4C-2F3B-4E4B-9C59-8B8F9E0B2A11","startedAt":800000000,
         "schedule":{"name":"Week 1","warmUp":300,"run":60,"walk":120,"rounds":8,"coolDown":300},
         "stageIndex":0,"sessionInStage":1,"segments":[],"distanceMeters":0}
        """#
        let record = try JSONDecoder().decode(SessionRecord.self, from: Data(json.utf8))
        #expect(record.schedule.blocks == [.runWalk(rounds: 8, run: 60, walk: 120)])
    }

    @Test func closingWalkMergesAfterTheLastRunOfAMix() {
        let segments = [
            SegmentRecord(kind: .run, round: 4, target: 480, actual: 480),
            SegmentRecord(kind: .walk, round: 4, target: 180, actual: 100),
            SegmentRecord(kind: .coolDown, round: 0, target: 300, actual: 300),
        ]
        let merged = mix.mergingClosingWalk(segments)
        #expect(merged.map(\.kind) == [.run, .coolDown])
        #expect(merged.last?.actual == 400)
    }

    @Test func exerciseIsASegmentKind() {
        #expect(SegmentKind.exercise.title == "Exercise")
    }

    @Test func recordsCountRunsNotExercise() {
        let record = SessionRecord(startedAt: .now, schedule: withExercise, stageIndex: nil, sessionInStage: nil, segments: [
            SegmentRecord(kind: .run, round: 1, target: 300, actual: 300),
            SegmentRecord(kind: .exercise, round: 1, target: 300, actual: 420),
            SegmentRecord(kind: .run, round: 2, target: 300, actual: 300),
        ], distanceMeters: 0, averageHeartRate: nil)
        #expect(record.roundsDone == 2)
        #expect(record.runSeconds == 600)
        #expect(record.exerciseSeconds == 420)
    }
}
