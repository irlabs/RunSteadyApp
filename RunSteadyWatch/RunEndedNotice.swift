import Foundation
import RunSteadyKit
import SwiftUI
import UserNotifications
import WatchKit

/// J1: the relay's check-in push reaches the watch as the phone's forwarded notification. While the
/// watch app is in front, watchOS hands it to this app instead of showing it, and without a delegate it
/// vanished silently (12-18 run). Now the watch announces it itself, with sound and haptic and its own
/// text, and shows nothing of the phone's push, which should stay unread on the phone (check on device).
/// With the app in the background there is no `willPresent`: the push shows as usual, so never both.
@MainActor
final class RunEndedNotice: ObservableObject {
    static let shared = RunEndedNotice()
    static let title = "Welcome back"
    static let message = "Review your run on your iPhone"
    /// How long the fallback waits for `willPresent` after the relay said it pushed.
    static let fallbackWait: Duration = .seconds(6)

    @Published var showing = false
    private var announced: Set<UUID> = []

    func hasAnnounced(_ runID: UUID) -> Bool { announced.contains(runID) }

    /// Sound + haptic and the watch's own alert, once per run.
    func announce(runID: UUID, source: String) {
        let state = WKApplication.shared().applicationState.label
        guard announced.insert(runID).inserted else {
            Diag.log("Notify", "Run ended \(runID.short) (\(source), app \(state)): already announced")
            return
        }
        WKInterfaceDevice.current().play(.notification)
        showing = true
        Diag.log("Notify", "Run ended \(runID.short) (\(source), app \(state)): announced on the watch")
    }

    /// Fallback trigger: `/run-ended` answered `pushed: true` while the app is in front. If `willPresent`
    /// doesn't come for the forwarded push within `fallbackWait`, announce it anyway.
    func relayPushed(runID: UUID) {
        let state = WKApplication.shared().applicationState
        guard state != .background else {
            Diag.log("Notify", "Run ended \(runID.short): relay pushed, app in background, the push shows as usual")
            return
        }
        Task {
            try? await Task.sleep(for: Self.fallbackWait)
            guard !hasAnnounced(runID) else { return }
            Diag.log("Notify", "Run ended \(runID.short): no willPresent \(Self.fallbackWait) after the relay pushed")
            announce(runID: runID, source: "upload reply")
        }
    }
}

/// The watch app's notification delegate (J1). Set at launch.
final class WatchNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = WatchNotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let request = notification.request
        let trigger = request.trigger.map { String(describing: type(of: $0)) } ?? "none"
        Task { @MainActor in
            let state = WKApplication.shared().applicationState.label
            // The check-in push: its identifier is the run id (collapse id, K4). The reminder's is `reminder-<id>`.
            guard let runID = ReminderRule.runID(inPromptIdentifier: request.identifier) else {
                Diag.log("Notify", "willPresent \(request.identifier) (app \(state), trigger \(trigger)): not a check-in, not shown")
                completionHandler([])
                return
            }
            Diag.log("Notify", "willPresent check-in push \(runID.short) (app \(state), trigger \(trigger))")
            RunEndedNotice.shared.announce(runID: runID, source: "willPresent")
            // Nothing of the phone's text on the watch; it should stay unread on the phone.
            completionHandler([])
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        Diag.log("Notify", "Opened on the watch: \(response.notification.request.identifier) (\(response.actionIdentifier))")
        completionHandler()
    }
}

/// J1: the watch's own alert for the check-in push. On the root view, and on sheets (diagnostics, where
/// the test button is), since an alert can't show from under a sheet.
private struct RunEndedNoticeAlert: ViewModifier {
    @ObservedObject private var notice = RunEndedNotice.shared

    func body(content: Content) -> some View {
        content.alert(RunEndedNotice.title, isPresented: $notice.showing) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(RunEndedNotice.message)
        }
    }
}

extension View {
    func runEndedNotice() -> some View { modifier(RunEndedNoticeAlert()) }
}
