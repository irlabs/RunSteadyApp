import Foundation

/// When to remind about a forgotten check-in (K1, and the server reminder in K3): two hours after
/// the run, if that falls in the daytime (07:00 to 21:00 local). Otherwise 08:00: the next
/// morning for an evening run, the same morning for a night run.
/// The "run ended" announcement itself is never delayed; only this one reminder is.
public enum ReminderRule {
    public static let delay: TimeInterval = 2 * 3600
    public static let dayStartHour = 7
    public static let dayEndHour = 21
    public static let morningHour = 8

    public static func remindAt(runEnd: Date, calendar: Calendar = .current) -> Date {
        let candidate = runEnd.addingTimeInterval(delay)
        let hour = calendar.component(.hour, from: candidate)
        if (dayStartHour..<dayEndHour).contains(hour) { return candidate }
        // Before 07:00 → 08:00 that day; 21:00 or later → 08:00 the day after.
        let day = calendar.startOfDay(for: candidate)
        let morningDay = hour < dayStartHour ? day : calendar.date(byAdding: .day, value: 1, to: day) ?? day
        return calendar.date(bySettingHour: morningHour, minute: 0, second: 0, of: morningDay) ?? candidate
    }

    /// The local notification's identifier, so it can be removed once the check-in is answered.
    public static func identifier(for runID: UUID) -> String { "reminder-\(runID.uuidString)" }
}
