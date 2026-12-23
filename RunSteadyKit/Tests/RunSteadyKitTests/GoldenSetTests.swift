import Foundation
import Testing
@testable import RunSteadyKit

/// CI10: the scenarios Dirk judged (docs/golden-set), as whole journeys: after each run, check-in or wait, the next session.
/// `expect` is the judged answer; `today` is there only where the rules answer something else (nowhere since Phase RF).
/// `golden-set.json` is written by `python3 docs/golden-set/check.py` from `scenarios.py`; don't edit it by hand.
@Suite struct GoldenSetTests {
    /// Set by check.py: write down what the rules answer instead of comparing.
    static let answersPath = ProcessInfo.processInfo.environment["GOLDEN_ANSWERS"]

    @Test(.enabled(if: answersPath == nil), arguments: GoldenScenario.all)
    func rulesAnswerAsJudged(_ scenario: GoldenScenario) {
        for (step, answer) in zip(scenario.steps, scenario.answers()) {
            #expect(answer == step.today ?? step.expect, "\(scenario.n), hour \(step.hour): judged \(step.expect)")
        }
    }

    @Test func numbersAreUnique() {
        #expect(!GoldenScenario.all.isEmpty)
        #expect(Set(GoldenScenario.all.map(\.n)).count == GoldenScenario.all.count)
    }

    @Test(.enabled(if: answersPath != nil))
    func writeAnswers() throws {
        var answers: [String: String] = [:]
        for scenario in GoldenScenario.all {
            for (i, answer) in scenario.answers().enumerated() { answers["\(scenario.n)/\(i)"] = answer }
        }
        try JSONEncoder().encode(answers).write(to: URL(fileURLWithPath: #require(Self.answersPath)))
    }
}

struct GoldenScenario: Decodable, Sendable, CustomTestStringConvertible {
    struct Run: Decodable, Sendable {
        /// The session the plan had: "4X" = week 4 Stretch (S Settle, E Easy, T test, G goal run).
        var code: String
        /// Seconds run per round, as done.
        var runs: [Int]
        /// The runner's own schedule instead of the plan's.
        var own: Schedule?
        /// Extra seconds in every walk.
        var walk: Int?
        var paused: Bool?
        var feel: Feeling?
        var comfy: Bool?
        var c: Int?
        var checked: Bool?
        var passed: Bool?
        var reason: DeviationReason?
    }

    struct Before: Decodable, Sendable {
        var hour: Double
        var run: Run
    }

    struct Step: Decodable, Sendable {
        /// Since midnight of day 0.
        var hour: Double
        var run: Run?
        /// The last run gets its check-in now, all fine.
        var lateCheckIn: Bool?
        /// "use" or "keep" on the card.
        var tap: String?
        /// "4X"; "3E>4S" = optional Easy, then; "5S/4S" = the card offers 5S, Keep mine is 4S.
        var expect: String
        var today: String?
    }

    var n: String
    var title: String
    /// An injury note is open at the start.
    var noteOpen: Bool?
    var before: [Before]
    var steps: [Step]
    var testDescription: String { "\(n). \(title)" }

    static let all: [GoldenScenario] = {
        let url = Bundle.module.url(forResource: "golden-set", withExtension: "json")!
        return try! JSONDecoder().decode([GoldenScenario].self, from: Data(contentsOf: url))
    }()
}

// MARK: - Driving the rules

extension GoldenScenario {
    /// What the rules answer after each step, as the app calls them: a run comes in, its check-in, the tap.
    func answers() -> [String] {
        var state = PlanState()
        for good in before {
            let record = good.run.record(at: good.hour)
            state.ran(record)
            state = state.checkIn(record, good.run.checkIn, openInjury: false).choosing(.ignored, at: record.startedAt)
        }
        var (noteOpen, goodRuns) = (noteOpen ?? false, 0)
        /// The injury note as the app keeps it (`Store.noteComplaint`).
        func note(_ score: Int) {
            if noteOpen {
                goodRuns = CoachNotes.goodRuns(goodRuns, afterComplaint: score)
                if CoachNotes.isOver(goodRuns: goodRuns) { noteOpen = false }
            } else if CoachNotes.injuryText(complaint: score) != nil {
                (noteOpen, goodRuns) = (true, 0)
            }
        }
        var unchecked: SessionRecord?
        return steps.map { step in
            var now = Self.date(step.hour)
            var answered: (SessionRecord, CheckIn)?
            if let run = step.run {
                let record = run.record(at: step.hour)
                state.ran(record)
                now += 3600
                if run.checked ?? true { answered = (record, run.checkIn) } else { unchecked = record }
            } else if step.lateCheckIn == true {
                answered = (unchecked!, CheckIn(feeling: .okay, comfortable: true, complaint: 1))
            }
            guard let (record, checkIn) = answered else { return state.next(at: now).goldenCode }
            note(checkIn.complaintScore)
            let proposal = state.checkIn(record, checkIn, openInjury: noteOpen)
            let answer = proposal.suggestion(at: now).goldenCode
            state = proposal.choosing(step.tap == "use" ? .use : step.tap == "keep" ? .keep : .ignored, at: now)
            return answer
        }
    }

    static func date(_ hour: Double) -> Date { Date(timeIntervalSince1970: 1_799_971_200 + hour * 3600) }
}

extension GoldenScenario.Run {
    func record(at hour: Double) -> SessionRecord {
        let place = Position(code: code)
        return .run(at: GoldenScenario.date(hour), place, runs: runs, own: own, extraWalk: walk ?? 0, paused: paused ?? false)
    }

    var checkIn: CheckIn {
        var check = CheckIn(feeling: feel ?? .okay, comfortable: comfy ?? true, complaint: c ?? 1)
        check.testPassed = passed
        check.reasons = reason.map { ["runExtended": $0, "walkExtended": $0, "extraRounds": $0] }
        return check
    }
}

extension SessionRecord {
    /// A run of the session at `place` (or of the runner's own schedule), with `runs` as the seconds of each run.
    static func run(at date: Date, _ place: Position, runs: [Int]? = nil, own: Schedule? = nil, extraWalk: Int = 0,
                    paused: Bool = false) -> SessionRecord {
        let schedule = own ?? place.session.schedule
        let runs = runs ?? schedule.runTargets
        var segments = [SegmentRecord(kind: .warmUp, round: 0, target: 300, actual: 300)]
        for (i, seconds) in runs.enumerated() {
            let round = i + 1
            segments.append(.init(kind: .run, round: round, target: schedule.runTarget(round: round) ?? schedule.extraRun, actual: seconds))
            if round < runs.count {
                let target = schedule.walkTarget(round: round) ?? schedule.extraWalk
                segments.append(.init(kind: .walk, round: round, target: target, actual: target + extraWalk))
            }
        }
        segments.append(.init(kind: .coolDown, round: 0, target: 300, actual: 300))
        return SessionRecord(startedAt: date, schedule: schedule, stageIndex: own == nil ? place.stage : nil,
                             sessionInStage: own == nil ? place.slot : nil, segments: segments, distanceMeters: 3000,
                             averageHeartRate: nil, pausedInRun: paused)
    }
}

extension Position {
    /// "4X" = week 4 Stretch (S Settle, E Easy, T test, G goal run).
    init(code: String) {
        let stage = Int(code.dropLast())! - 1
        self = (1...3).map { Position(stage: stage, slot: $0) }.first { $0.goldenCode == code }!
    }

    var goldenCode: String {
        let letter = switch ProgressionPlan.session(stage: stage, slot: slot).role {
        case .settle: "S"
        case .stretch: "X"
        case .easy: "E"
        case .test: "T"
        case .goal: "G"
        case .halfStep: "H"
        }
        return "\(stage + 1)\(letter)"
    }
}

extension Suggestion {
    /// "3E>4S" = optional Easy, then; "5S/4S" = the card offers 5S, Keep mine is 4S.
    var goldenCode: String {
        place.goldenCode + (optionalEasy.map { ">" + $0.next.goldenCode } ?? "") + (fallback.map { "/" + $0.goldenCode } ?? "")
    }
}

extension ActivePlan {
    var goldenCode: String { stageIndex.map { Position(stage: $0, slot: sessionInStage!).goldenCode } ?? "own" }
}
