import Foundation
import Testing
@testable import RunSteadyKit

/// CI10: the scenarios Dirk judged (docs/golden-set), as whole journeys: after each run, check-in or wait, the next session.
/// `expect` is the judged answer; `today` is there only where the rules still answer something else, until Phase RF gets to it.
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
        /// "use" or "keep" on the card. Today's rules read the choice from the next run instead.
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

// MARK: - Today's rules (Phase RF replaces this part)

extension GoldenScenario {
    /// What the rules answer after each step. The injury note is kept as the app does (`Store.noteComplaint`, T17).
    func answers() -> [String] {
        var history = before.map { $0.run.outcome(at: $0.hour) }
        var noteOpen = noteOpen ?? false
        var goodRuns = 0
        func note(_ score: Int) {
            if noteOpen {
                goodRuns = CoachNotes.goodRuns(goodRuns, afterComplaint: score)
                if CoachNotes.isOver(goodRuns: goodRuns) { noteOpen = false }
            } else if CoachNotes.injuryText(complaint: score) != nil {
                (noteOpen, goodRuns) = (true, 0)
            }
        }
        return steps.map { step in
            var now = step.hour
            if let run = step.run {
                history.append(run.outcome(at: step.hour))
                if run.checked ?? true { note(run.c ?? 1) }
                now += 1
            } else if step.lateCheckIn == true {
                history[history.count - 1].checkIn = CheckIn(feeling: .okay, comfortable: true, complaint: 1)
                note(1)
            }
            return ProgressionRules.suggestion(history: history, now: Self.date(now), hasOpenInjury: noteOpen).goldenCode
        }
    }

    static func date(_ hour: Double) -> Date { Date(timeIntervalSince1970: 1_799_971_200 + hour * 3600) }
}

extension GoldenScenario.Run {
    func outcome(at hour: Double) -> SessionOutcome {
        let stage = Int(code.dropLast())! - 1
        let slot = (1...3).first { Position(stage: stage, slot: $0).goldenCode == code }!
        let schedule = own ?? ProgressionPlan.session(stage: stage, slot: slot).schedule
        var segments = [SegmentRecord(kind: .warmUp, round: 0, target: 300, actual: 300)]
        for (i, seconds) in runs.enumerated() {
            let round = i + 1
            segments.append(.init(kind: .run, round: round, target: schedule.runTarget(round: round) ?? schedule.extraRun, actual: seconds))
            if round < runs.count {
                let target = schedule.walkTarget(round: round) ?? schedule.extraWalk
                segments.append(.init(kind: .walk, round: round, target: target, actual: target + (walk ?? 0)))
            }
        }
        segments.append(.init(kind: .coolDown, round: 0, target: 300, actual: 300))
        let record = SessionRecord(startedAt: GoldenScenario.date(hour), schedule: schedule, stageIndex: own == nil ? stage : nil,
                                   sessionInStage: own == nil ? slot : nil, segments: segments, distanceMeters: 3000,
                                   averageHeartRate: nil, pausedInRun: paused ?? false)
        guard checked ?? true else { return SessionOutcome(record, checkIn: nil) }
        var check = CheckIn(feeling: feel ?? .okay, comfortable: comfy ?? true, complaint: c ?? 1)
        check.testPassed = passed
        check.reasons = reason.map { ["runExtended": $0, "walkExtended": $0, "extraRounds": $0] }
        return SessionOutcome(record, checkIn: check)
    }
}

extension Position {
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
    var goldenCode: String {
        var text = decision == .halfStep ? "\(stageIndex + 1)H" : Position(stage: stageIndex, slot: sessionInStage).goldenCode
        if let next = optionalEasy?.next { text += ">" + Position(stage: next.stageIndex!, slot: next.sessionInStage!).goldenCode }
        if let fallback { text += "/" + fallback.goldenCode }
        return text
    }
}
