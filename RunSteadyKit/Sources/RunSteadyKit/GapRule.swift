import Foundation

/// Days without a run. 6 days off repeat the previous session; from 12 days on it's one week back per 12 days, down
/// to week 1. Only `PlanState` applies them, on the phone; the watch gets the outcome as a table (`PlanTableEntry`).
public enum GapRule {
    public static let repeatAfterDays = 6
    public static let daysPerWeekBack = 12
    /// "Nice to see you back after such a long time!": about three months.
    public static let longBreakDays = 90

    /// Whole days from `start` to `now`, with `DayCount`'s 4 hours' grace (T3): "n days" from n × 24 − 4 h.
    /// 0 without a start.
    public static func days(since start: Date?, now: Date) -> Int {
        guard let start else { return 0 }
        return max(0, Int((now.timeIntervalSince(start) + DayCount.grace) / 86_400))
    }

    public static func weeksBack(days: Int) -> Int { days / daysPerWeekBack }

    /// "6 days", "2 weeks", "3 months"
    public static func describe(days: Int) -> String {
        days < 14 ? "\(days) day\(days == 1 ? "" : "s")" : days < longBreakDays ? "\(days / 7) weeks" : "\(days / 30) months"
    }
}
