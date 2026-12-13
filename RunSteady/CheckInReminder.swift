import Foundation
import RunSteadyKit
import UserNotifications

/// K1: one local reminder for a check-in that wasn't finished, timed by `ReminderRule`.
/// Scheduled when the check-in prompt is posted, removed when the next session is chosen (K1b:
/// the check-in is finished at the plan choice, not when the answers are saved).
/// K1b: once the check-in is started, the same reminder (same id and time) says "finish" instead.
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
        content.title = text("checkin.reminder.title")
        content.body = text("checkin.reminder.body")
        content.sound = .default
        content.userInfo = [RunRouter.sessionKey: record.id.uuidString]
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: remindAt)
        let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { error in
            Diag.log("Notify", "Reminder for \(record.shortID) at \(remindAt.formatted(date: .abbreviated, time: .shortened)): "
                     + (error.map { "failed: \($0.localizedDescription)" } ?? "ok"))
        }
    }

    /// The first answer: a pending reminder gets the "finish your check-in" text. Adding a request with
    /// the same identifier replaces the pending one, so there's never a second reminder. Nothing pending
    /// (already shown, or never scheduled): nothing to do.
    static func markStarted(sessionID: UUID) {
        let id = ReminderRule.identifier(for: sessionID)
        let center = UNUserNotificationCenter.current()
        Task {
            guard let request = await center.pendingNotificationRequests().first(where: { $0.identifier == id }),
                  let content = request.content.mutableCopy() as? UNMutableNotificationContent else { return }
            let title = text("checkin.unfinished.title")
            guard content.title != title else { return }
            content.title = title
            content.body = text("checkin.unfinished.body")
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: request.trigger))
                Diag.log("Notify", "Reminder for \(sessionID.short): check-in started, now \"finish\"")
            } catch {
                Diag.log("Notify", "Reminder for \(sessionID.short): switching to \"finish\" failed: \(error.localizedDescription)")
            }
        }
    }

    static func cancel(for sessionID: UUID) {
        let id = ReminderRule.identifier(for: sessionID)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
        Diag.log("Notify", "Reminder for \(sessionID.short) removed (next session chosen)")
    }

    private static func text(_ key: String) -> String {
        NSString.localizedUserNotificationString(forKey: key, arguments: nil)
    }
}
