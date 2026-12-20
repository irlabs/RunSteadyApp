import Foundation

/// Day counts between runs, start to start, with 4 hours' grace (T3): runners run at roughly the same
/// time of day, so "n days later" counts from n × 24 h − 4 h. Shared by phone and watch.
public enum DayCount {
    public static let grace: TimeInterval = 4 * 3600

    /// The moment `days` days after `start` count as passed.
    public static func passed(_ days: Int, after start: Date) -> Date {
        start.addingTimeInterval(Double(days) * 86_400 - grace)
    }

    /// The end of "within `days` days" of `start`: a run starting before it is still within (T3: the Easy
    /// window, Mon 07:00 → Thu 11:00).
    public static func within(_ days: Int, after start: Date) -> Date {
        start.addingTimeInterval(Double(days) * 86_400 + grace)
    }
}

/// J4: about 48 hours between runs, so tendons and muscles can recover. A run started earlier doesn't
/// count toward stepping up (`ProgressionRules`), and Today and the watch show a rest line until then.
public enum RestRule {
    public static let days = 2
    /// Where a day starts for the rest line: before 05:00 still counts as the evening before.
    public static let dayStartHour = 5

    /// When a run after `start` counts as rested: 44 h later.
    public static func restedAt(after start: Date) -> Date { DayCount.passed(days, after: start) }

    /// Whether a run starting at `next` had its rest after the run that started at `previous`.
    public static func isRested(previous: Date?, next: Date) -> Bool {
        guard let previous else { return true }
        return next >= restedAt(after: previous)
    }

    /// Whole hours between two run starts.
    public static func hours(from previous: Date, to next: Date) -> Int {
        max(0, Int(next.timeIntervalSince(previous) / 3600))
    }

    /// "Rest day • wait until Wednesday" while the last run started less than 44 h ago, else nil.
    /// The rested day by its weekday, "tomorrow", or "this morning / afternoon / evening" on the day itself.
    /// A rested time before 05:00 counts as that morning; `now` before 05:00 counts as the evening before.
    public static func line(lastRun: Date?, now: Date, calendar: Calendar = .current) -> String? {
        guard let lastRun else { return nil }
        let rested = restedAt(after: lastRun)
        guard now < rested else { return nil }
        let restedDay = calendar.startOfDay(for: rested)
        let today = calendar.startOfDay(for: now.addingTimeInterval(-Double(dayStartHour) * 3600))
        let days = calendar.dateComponents([.day], from: today, to: restedDay).day ?? 0
        let when: String
        switch days {
        case ...0:
            let hour = calendar.component(.hour, from: rested)
            when = hour < 12 ? "this morning" : hour < 18 ? "this afternoon" : "this evening"
        case 1:
            when = "tomorrow"
        default:
            when = weekdays[calendar.component(.weekday, from: rested) - 1]
        }
        return "Rest day • wait until \(when)"
    }

    /// English, whatever the device's language (UI strings are English).
    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
}

/// J4: what code knows about the recovery behind a run, for the coach. The model words it; it never
/// computes it.
public struct RecoveryFacts: Hashable, Sendable {
    public struct Run: Hashable, Sendable {
        public var start: Date
        public var extraRounds: Int
        public init(start: Date, extraRounds: Int) {
            self.start = start
            self.extraRounds = extraRounds
        }
    }

    /// Start to start; nil for the first run.
    public var hoursSincePrevious: Int?
    /// At least 44 h after the previous run (`RestRule`).
    public var rested: Bool
    /// Runs started in the 7 days up to this one, this one included.
    public var runsLast7Days: Int
    /// Extra rounds in this run and, when it came before a full rest, in the previous one.
    public var extraRounds: Int

    /// More than about three runs a week counts as runs close together (PLAN.md: three sessions a week with rest days).
    public static let runsPerWeek = 3

    public init(run: Run, earlier: [Run]) {
        let before = earlier.filter { $0.start < run.start }.sorted { $0.start < $1.start }
        let previous = before.last
        hoursSincePrevious = previous.map { RestRule.hours(from: $0.start, to: run.start) }
        rested = RestRule.isRested(previous: previous?.start, next: run.start)
        let weekAgo = run.start.addingTimeInterval(-7 * 86_400)
        runsLast7Days = before.filter { $0.start > weekAgo }.count + 1
        extraRounds = run.extraRounds + (rested ? 0 : previous?.extraRounds ?? 0)
    }

    public init(_ record: SessionRecord, earlier: [SessionRecord]) {
        self.init(run: Run(start: record.startedAt, extraRounds: record.extraRounds),
                  earlier: earlier.map { Run(start: $0.startedAt, extraRounds: $0.extraRounds) })
    }

    /// Less than 44 h since the previous run, or more than three runs in a week.
    public var shortRecovery: Bool { !rested || runsLast7Days > Self.runsPerWeek }

    /// The short recovery in a few words, e.g. "two runs 23 hours apart, with 1 extra round"; nil when rested.
    public var cause: String? {
        var parts: [String] = []
        if !rested, let hours = hoursSincePrevious {
            var text = "two runs \(hours) hours apart"
            if extraRounds > 0 { text += ", with \(extraRounds) extra round\(extraRounds == 1 ? "" : "s")" }
            parts.append(text)
        }
        if runsLast7Days > Self.runsPerWeek { parts.append("\(runsLast7Days) runs in the last 7 days") }
        return parts.isEmpty ? nil : parts.joined(separator: " and ")
    }

    /// The facts for the coach prompt, with the link to soreness when there is one (J4 (2)).
    /// - Parameter sore: soreness or pain reported in this check-in (tapped, or typed into an injury note).
    public func prompt(sore: Bool) -> String {
        var text = hoursSincePrevious.map { "Today's run started \($0) hours after the previous run" }
            ?? "This was the runner's first recorded run"
        text += "; \(runsLast7Days) run\(runsLast7Days == 1 ? "" : "s") in the last 7 days, today's included"
        if extraRounds > 0, !rested { text += "; \(extraRounds) extra round\(extraRounds == 1 ? "" : "s") across these two runs" }
        text += ". Beginners need about 48 hours between runs: tendons and muscles adapt more slowly than heart "
            + "and lungs, so rest days are part of the training."
        guard let cause else { return text }
        if sore {
            text += " Likely link: the runner reports soreness after \(cause). Explain, gently and as likely, not as "
                + "a diagnosis, that this gave tendons and muscles no time to recover and is the likely reason it "
                + "hurts today; then make it the reason to keep it steady and take a rest day between runs."
        } else {
            text += " This came after \(cause). If it fits, mention briefly that a rest day between runs helps; don't lecture."
        }
        return text
    }
}

/// What the check-in's pinned card offers once the wrap-up is in (H4, H9), and so the session Steady names
/// (J3): "OK" for a next session that needs no choice, else the rules' proposal with Use this / Keep mine.
public enum NextChoice: Hashable, Sendable {
    case decide(Suggestion)
    case confirm(ActivePlan)

    /// Every check-in proposes the rules' next session again, also one kept off before (J3 (1)).
    /// Same intervals on the plan move on without asking. With an open injury note, a schedule of the
    /// runner's own that's no harder than the proposal stays (J3 (2)): more careful, never less.
    public static func after(_ suggestion: Suggestion, plan: ActivePlan, hasOpenInjury: Bool) -> NextChoice {
        let next = ActivePlan(suggestion)
        if next == plan || (!plan.isManual && next.schedule.sameIntervals(as: plan.schedule)) { return .confirm(next) }
        if suggestion.keepsOwn(plan, hasOpenInjury: hasOpenInjury) { return .confirm(plan) }
        return .decide(suggestion)
    }
}

extension Suggestion {
    /// J3 (2): with an open injury note, a schedule of the runner's own at or before the proposed session on the
    /// plan (`ProgressionPlan.position(of:)`, T14) stays, rather than offering them something harder.
    public func keepsOwn(_ plan: ActivePlan, hasOpenInjury: Bool) -> Bool {
        guard hasOpenInjury, plan.isManual else { return false }
        guard let own = ProgressionPlan.position(of: plan.schedule) else { return true }
        return ProgressionPlan.order(own) <= ProgressionPlan.order(Position(stage: stageIndex, slot: sessionInStage))
    }
}
