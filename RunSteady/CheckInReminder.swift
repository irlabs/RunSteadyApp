import Foundation
import RunSteadyKit
import UserNotifications

/// K1: one local reminder for a check-in that wasn't answered, timed by `ReminderRule`.
/// Scheduled when the check-in prompt is posted, removed when the answers are saved.
enum CheckInReminder {
    static func schedule(for record: SessionRecord, now: Date = .now) {
        // The record has no end time; start + moving time is close enough for a 2 h reminder.
        let runEnd = record.startedAt.addingTimeInterval(TimeInterval(record.duration))
        let remindAt = ReminderRule.remindAt(runEnd: runEnd)
        let id = ReminderRule.identifier(for: record.id)
        guard remindAt > now else {
            Diag.log("Notify", "Reminder for \(record.shortID) skipped: due \(remindAt.formatted(date: .omitted, time: .shortened)) already passed")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = NSString.localizedUserNotificationString(forKey: "checkin.reminder.title", arguments: nil)
        content.body = NSString.localizedUserNotificationString(forKey: "checkin.reminder.body", arguments: nil)
        content.sound = .default
        content.userInfo = [RunRouter.sessionKey: record.id.uuidString]
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: remindAt)
        let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { error in
            Diag.log("Notify", "Reminder for \(record.shortID) at \(remindAt.formatted(date: .abbreviated, time: .shortened)): "
                     + (error.map { "failed: \($0.localizedDescription)" } ?? "ok"))
        }
    }

    static func cancel(for sessionID: UUID) {
        let id = ReminderRule.identifier(for: sessionID)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
        Diag.log("Notify", "Reminder for \(sessionID.short) removed (check-in answered)")
    }
}
