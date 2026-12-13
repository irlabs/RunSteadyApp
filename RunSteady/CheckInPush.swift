import Foundation
import RunSteadyKit
import UIKit
import UserNotifications

/// K3d: this phone at the check-in push relay. Makes the install credentials (Keychain) on first use,
/// registers the APNs token with them, and hands them to the watch, which reports the end of a run
/// with them (K3e). Registers again when the token or APNs environment changes, and weekly, which
/// also keeps the install from the server's 90-day purge.
@MainActor
final class PushRegistration: ObservableObject {
    static let shared = PushRegistration()

    /// For the diagnostics screen.
    @Published private(set) var status = "Not registered yet"

    private let defaults = UserDefaults.standard
    private let registeredKey = "relayRegistered"
    private static let reregisterAfter: TimeInterval = 7 * 86_400
    private var forceNext = false

    /// What the relay last accepted.
    private struct Registered: Codable {
        let installID: UUID
        let token: String
        let environment: String
        let at: Date
    }

    private var registered: Registered? {
        get { defaults.data(forKey: registeredKey).flatMap { try? JSONDecoder().decode(Registered.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: registeredKey) }
    }

    /// The credentials the relay knows (registered at least once), or nil. The watch only gets these,
    /// so it never uploads with credentials the relay would refuse.
    static var registeredCredentials: InstallCredentials? {
        guard let credentials = InstallCredentials.load(),
              shared.registered?.installID == credentials.installID else { return nil }
        return credentials
    }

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
        if let credentials = Self.registeredCredentials {
            Connectivity.shared.send(credentials)
            status = "Registered as \(credentials.shortID) (\(registered?.environment ?? "?"))"
        }
        application.registerForRemoteNotifications()
    }

    /// Diagnostics: register even when nothing changed.
    func registerAgain() {
        forceNext = true
        UIApplication.shared.registerForRemoteNotifications()
    }

    func didRegister(token: Data) {
        let hex = token.map { String(format: "%02x", $0) }.joined()
        Diag.log("Push", "APNs token …\(hex.suffix(8)) (\(Self.environment))")
        let force = forceNext
        forceNext = false
        Task { await register(hex, force: force) }
    }

    func didFail(_ error: Error) {
        status = "APNs refused: \(error.localizedDescription)"
        Diag.log("Push", "APNs registration failed: \(error.localizedDescription)")
    }

    private func register(_ hex: String, force: Bool) async {
        var credentials = InstallCredentials.load() ?? Self.makeCredentials()
        if !force, let last = registered, last.installID == credentials.installID, last.token == hex,
           last.environment == Self.environment, Date.now.timeIntervalSince(last.at) < Self.reregisterAfter {
            Connectivity.shared.send(credentials)
            await RunReceipts.shared.flush()
            return
        }
        for attempt in 1...2 {
            do {
                let request = try Relay.request("register", json: ["device_token": hex, "environment": Self.environment],
                                                credentials: credentials)
                let (data, response) = try await URLSession.shared.data(for: request)
                let code = Relay.status(response)
                Diag.log("Push", "/register as \(credentials.shortID): \(Relay.describe(response, data))")
                if code == 200 {
                    registered = Registered(installID: credentials.installID, token: hex, environment: Self.environment, at: .now)
                    status = "Registered as \(credentials.shortID) …\(hex.suffix(8)) (\(Self.environment))"
                    Connectivity.shared.send(credentials)
                    await RunReceipts.shared.flush()
                    return
                }
                if code == 401, attempt == 1 {
                    // The relay knows this install id with another secret: start over as a new install.
                    Diag.log("Push", "Install \(credentials.shortID) refused, making new credentials")
                    InstallCredentials.delete()
                    credentials = Self.makeCredentials()
                    continue
                }
                status = "Register: \(Relay.describe(response, data))"
                return
            } catch {
                status = "Register failed: \(error.localizedDescription)"
                Diag.log("Push", "/register failed: \(error.localizedDescription)")
                return
            }
        }
    }

    private static func makeCredentials() -> InstallCredentials {
        let credentials = InstallCredentials.generate()
        let saved = credentials.save()
        Diag.log("Push", "New install \(credentials.shortID)\(saved ? "" : " (Keychain save failed)")")
        return credentials
    }

    // MARK: Logging (K4 checks, K3g)

    /// Logs a notification if it came from APNs: its identifier, and whether that reads as the
    /// run id it carries.
    nonisolated static func logIfRemote(_ notification: UNNotification, _ how: String) {
        guard notification.request.trigger is UNPushNotificationTrigger else { return }
        let request = notification.request
        let carried = request.content.userInfo[RunRouter.sessionKey] as? String
        Diag.log("Push", "\(how): id=\(request.identifier) run=\(carried?.prefix(8) ?? "?") "
                 + "delivered \(Diag.delay(since: notification.date)) ago (app \(Diag.phase))")
    }

    /// Pushes waiting in Notification Center: shown while locked, never passed to the app.
    nonisolated static func logDelivered() {
        UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
            let remote = notifications.filter { $0.request.trigger is UNPushNotificationTrigger }
            Diag.log("Push", "\(notifications.count) notification(s) in Notification Center, \(remote.count) push(es)")
            remote.forEach { logIfRemote($0, "Delivered") }
        }
    }
}

/// K3d: tells the relay the phone has a run (`/run-received`), so it sends no push for it (when this
/// arrives first) and drops its reminder: from then on the phone's own reminder (K1) covers it.
/// Kept and retried (next run, registration, foreground) until the relay answers; a day later the
/// relay has purged the run anyway.
@MainActor
final class RunReceipts {
    static let shared = RunReceipts()

    private let key = "relayRunReceipts"
    private static let keep: TimeInterval = 86_400
    private var flushing = false

    private struct Entry: Codable {
        let receivedAt: Date
        var reported: Bool
    }

    /// Runs this phone got in the last day, by lowercase id.
    private var entries: [String: Entry] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    /// Whether the phone got this run itself (then a push for it adds nothing).
    func has(_ runID: UUID) -> Bool { entries[ReminderRule.promptIdentifier(for: runID)] != nil }

    func report(_ runID: UUID) {
        let id = ReminderRule.promptIdentifier(for: runID)
        if entries[id] == nil { entries[id] = Entry(receivedAt: .now, reported: false) }
        Task { await flush() }
    }

    func flush() async {
        guard !flushing else { return }
        let cutoff = Date.now.addingTimeInterval(-Self.keep)
        entries = entries.filter { $0.value.receivedAt > cutoff }
        let due = entries.filter { !$0.value.reported }.keys.sorted()
        // Not registered yet: the watch has no credentials either, so the relay has nothing to drop.
        guard !due.isEmpty, let credentials = PushRegistration.registeredCredentials else { return }
        flushing = true
        defer { flushing = false }
        // A WatchConnectivity wake gives the app seconds; ask for the time to finish.
        let background = UIApplication.shared.beginBackgroundTask(withName: "run-received")
        defer { UIApplication.shared.endBackgroundTask(background) }
        for id in due {
            do {
                let request = try Relay.request("run-received", json: ["run_id": id], credentials: credentials)
                let (data, response) = try await URLSession.shared.data(for: request)
                Diag.log("Push", "/run-received \(id.prefix(8)): \(Relay.describe(response, data))")
                // Done unless it's worth trying again (no answer, rate limit, server trouble).
                if let code = Relay.status(response), code < 500, code != 429 { entries[id]?.reported = true }
            } catch {
                Diag.log("Push", "/run-received \(id.prefix(8)) failed, retried later: \(error.localizedDescription)")
                return
            }
        }
    }
}
