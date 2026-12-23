import Foundation

/// T13: the run block of the week-6 test or the goal run, kept as a benchmark ("15 min, 1.92 km").
public struct TestResult: Hashable, Sendable {
    public var role: SessionRole
    public var date: Date
    /// Seconds of running in the planned run block.
    public var seconds: Int
    public var meters: Double
    public var passed: Bool

    /// nil unless `record` ran a test or the goal run.
    public init?(_ record: SessionRecord, checkIn: CheckIn?) {
        guard let role = ProgressionPlan.role(stage: record.stageIndex, slot: record.sessionInStage),
              role.isTest else { return nil }
        self.role = role
        date = record.startedAt
        seconds = record.runSeconds
        // Older watches don't record the run distance: the run's share of the whole, by time.
        meters = record.runDistanceMeters
            ?? (record.duration > 0 ? record.distanceMeters * Double(record.runSeconds) / Double(record.duration) : 0)
        passed = checkIn?.testPassed == true || (checkIn?.testPassed == nil || role == .test) && record.testDoneOnWatch
    }

    public var paceSecondsPerKm: Double? { meters > 10 ? Double(seconds) / (meters / 1000) : nil }

    /// "15 min, 1.92 km"
    public var summary: String { "\(Format.minutes(seconds / 60 * 60)), \(Format.km(meters: meters)) km" }

    /// "Week 6 test · 15 min, 1.92 km · 7:49 /km"
    public var line: String {
        "\(role == .goal ? "Goal run" : "Week 6 test") · \(summary) · \(Format.pace(secondsPerKm: paceSecondsPerKm)) /km"
    }

    /// The latest passed run of `role`.
    public static func latestPassed(_ role: SessionRole, in runs: [(SessionRecord, CheckIn?)]) -> TestResult? {
        runs.compactMap { TestResult($0.0, checkIn: $0.1) }.filter { $0.role == role && $0.passed }
            .max { $0.date < $1.date }
    }

    /// After the goal run, compared with the week-6 test: "Twice as long as week 6's test, 0:24 /km faster."
    public func compared(with test: TestResult) -> String {
        var text = "\(Format.minutes(seconds / 60 * 60)) now, \(Format.minutes(test.seconds / 60 * 60)) in week 6"
        if let now = paceSecondsPerKm, let then = test.paceSecondsPerKm {
            let difference = Int((then - now).rounded())
            text += difference > 0 ? ", \(Format.clock(difference)) /km faster" : difference < 0
                ? ", \(Format.clock(-difference)) /km slower, over twice the time" : ", at the same pace"
        }
        return text + "."
    }
}

/// T10: what code knows about the plan around a run, for the coach. The model words it; it never computes it.
public enum PlanFacts {
    /// Whether the runner took or skipped the optional Easy before `record`: a run that starts a week after
    /// that week's step. nil when it doesn't apply.
    public static func easyTaken(before record: SessionRecord, earlier: [SessionRecord]) -> Bool? {
        guard let stage = record.stageIndex, stage > 0, record.sessionInStage == 1,
              let previous = earlier.filter({ $0.startedAt < record.startedAt && $0.stageIndex != nil })
                  .max(by: { $0.startedAt < $1.startedAt }),
              previous.stageIndex == stage - 1,
              let role = ProgressionPlan.role(stage: previous.stageIndex, slot: previous.sessionInStage)
        else { return nil }
        switch role {
        case .easy: return true
        case .stretch, .test: return false
        default: return nil
        }
    }

    /// "week 3 of 10, the Stretch (this week's step)", "week 3 of 10, the Easy (lighter, and optional)".
    public static func describe(stage: Int, role: SessionRole, optional: Bool = false) -> String {
        let purpose = role == .easy && !optional ? "lighter, to recover" : role.purpose.lowercased()
        return "week \(stage + 1) of \(ProgressionPlan.weeks.count), the \(role.title) (\(purpose))"
    }
}
