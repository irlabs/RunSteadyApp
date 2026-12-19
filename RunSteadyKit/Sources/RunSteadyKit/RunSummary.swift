import Foundation

/// Short, code-written facts about runs for the coach prompt. The model talks about these; it never computes them.
public enum RunSummary {
    /// e.g. "2 days ago: week 2 Settle, 6 of 6 rounds, 3.21 km, Great, comfortable, complaints 1/10.
    /// Walk breaks ran long (+1:10): Needed the rest."
    public static func line(_ record: SessionRecord, checkIn: CheckIn?, now: Date) -> String {
        let days = max(0, Calendar(identifier: .gregorian).dateComponents([.day], from: record.startedAt, to: now).day ?? 0)
        let when = days == 0 ? "Today" : days == 1 ? "Yesterday" : "\(days) days ago"
        let plan = record.stageIndex.map { stage in
            "week \(stage + 1) \((ProgressionPlan.role(of: record.schedule, stage: stage, slot: record.sessionInStage) ?? .settle).title)"
        } ?? "own schedule"
        var text = "\(when): \(plan)\(record.schedule.isMixed ? " (\(record.schedule.summary))" : ""), "
            + "\(record.roundsDone) of \(record.schedule.rounds) rounds, "
            + "\(Format.km(meters: record.distanceMeters)) km"
        // M9: exercise blocks are not running; the coach hears about them separately.
        if record.exerciseSeconds > 0 { text += ", exercise \(Format.clock(record.exerciseSeconds))" }
        if let checkIn {
            text += ", \(checkIn.feeling.title), \(checkIn.comfortable ? "comfortable" : "not comfortable"), "
                + "complaints \(checkIn.complaintScore)/10"
            if let passed = checkIn.testPassed { text += passed ? ", ran the whole test" : ", test not whole" }
            text += "."
        } else {
            text += ", no check-in."
        }
        for deviation in RunAnalysis.deviations(in: record) {
            text += " " + describe(deviation, reason: checkIn?.reasons?[deviation.id])
        }
        return text
    }

    /// One deviation with its tapped reason, e.g. "Runs went past target (+0:40): Felt good."
    public static func describe(_ deviation: Deviation, reason: DeviationReason?) -> String {
        let time = Format.clock(deviation.seconds)
        let what = switch deviation.kind {
        case .walkExtended: "Walk breaks ran long (+\(time))"
        case .runExtended: "Runs went past target (+\(time))"
        case .extraRounds: "Extra rounds (+\(time))"
        case .stoppedEarly: "Stopped early (\(time) of running left)"
        case .easierThanPlan: "Easier than the plan (\(time) less running)"
        }
        return what + ": " + (reason?.title ?? "no reason given") + "."
    }

    /// The most recent `limit` runs, newest first, one per line.
    public static func recent(_ runs: [(SessionRecord, CheckIn?)], now: Date, limit: Int = 5) -> String {
        runs.sorted { $0.0.startedAt > $1.0.startedAt }.prefix(limit)
            .map { "- " + line($0.0, checkIn: $0.1, now: now) }
            .joined(separator: "\n")
    }
}
