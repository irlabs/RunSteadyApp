import Foundation
import UIKit
import UserNotifications

/// K2b spike: registers this phone's APNs device token with the relay (`/register`, spike token)
/// and logs the identifier of every remote notification it sees, to check the K4 assumption that
/// it is the push's `apns-id` (= the run id). K3d replaces the token with install credentials.
@MainActor
final class PushRegistration: ObservableObject {
    static let shared = PushRegistration()

    /// For the diagnostics screen.
    @Published private(set) var status = "Not registered yet"

    /// Which APNs host this build's token belongs to. The provisioning profile says it: development
    /// profiles get sandbox tokens, also in a Release build installed from Xcode or `scripts/deploy`.
    /// App Store and TestFlight builds carry no profile and use production.
    nonisolated static let environment: String = {
        #if targetEnvironment(simulator)
        return "sandbox"
        #else
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .isoLatin1),
              let key = text.range(of: "<key>aps-environment</key>") else { return "production" }
        let rest = text[key.upperBound...]
        guard let open = rest.range(of: "<string>"), let close = rest.range(of: "</string>") else { return "production" }
        return rest[open.upperBound..<close.lowerBound] == "development" ? "sandbox" : "production"
        #endif
    }()

    /// At every launch (Apple: the token can change, ask each time). Works before the notification
    /// permission; the pushes only show once it's granted.
    func start(_ application: UIApplication) {
        guard !UserDefaults.standard.bool(forKey: "demoSeed") else { return }
        application.registerForRemoteNotifications()
    }

    func didRegister(token: Data) {
        let hex = token.map { String(format: "%02x", $0) }.joined()
        Diag.log("Push", "APNs token …\(hex.suffix(8)) (\(Self.environment))")
        Task { await send(hex) }
    }

    func didFail(_ error: Error) {
        status = "APNs refused: \(error.localizedDescription)"
        Diag.log("Push", "APNs registration failed: \(error.localizedDescription)")
    }

    private func send(_ hex: String) async {
        guard let config = SpikeConfig.current else {
            status = "No spike token (Shared/SpikeSecrets.plist)"
            Diag.log("Push", "Not sent to /register: no spike token in this build")
            return
        }
        do {
            let request = try config.request("register", json: ["device_token": hex, "environment": Self.environment])
            let (data, response) = try await URLSession.shared.data(for: request)
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            status = ok ? "Registered …\(hex.suffix(8)) (\(Self.environment))" : "Register: \(SpikeConfig.describe(response, data))"
            Diag.log("Push", "/register: \(SpikeConfig.describe(response, data))")
        } catch {
            status = "Register failed: \(error.localizedDescription)"
            Diag.log("Push", "/register failed: \(error.localizedDescription)")
        }
    }

    // MARK: K4 assumption: identifier == apns-id

    /// Logs a notification if it came from APNs: its identifier, and whether that reads as the
    /// run id it carries.
    nonisolated static func logIfRemote(_ notification: UNNotification, _ how: String) {
        guard notification.request.trigger is UNPushNotificationTrigger else { return }
        let request = notification.request
        let carried = request.content.userInfo[RunRouter.sessionKey] as? String
        let matches = carried.flatMap(UUID.init(uuidString:)) == UUID(uuidString: request.identifier)
        Diag.log("Push", "\(how): id=\(request.identifier) run=\(carried ?? "?") "
                 + "id==run: \(matches ? "yes" : "NO") delivered \(Diag.delay(since: notification.date)) ago (app \(Diag.phase))")
    }

    /// Pushes waiting in Notification Center: shown while locked, never passed to the app.
    nonisolated static func logDelivered() {
        UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
            let remote = notifications.filter { $0.request.trigger is UNPushNotificationTrigger }
            Diag.log("Push", "\(remote.count) push(es) in Notification Center")
            remote.forEach { logIfRemote($0, "Delivered") }
        }
    }
}
