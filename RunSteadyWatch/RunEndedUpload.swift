import Foundation
import RunSteadyKit
import WatchKit

/// K3e: "run ended" to the relay (`/run-ended`) as a background `URLSession` upload, so watchOS sends
/// it whenever the watch gets a network (known Wi-Fi, the phone over Bluetooth, cellular), also when
/// the app is suspended (K2d). The relay pushes the check-in to the phone right away and keeps one
/// reminder (`ReminderRule`) until the phone reports it has the run.
///
/// Needs the install credentials the phone sends with the plan; without them (phone app never
/// opened, or never registered) nothing is uploaded and the phone announces the run when it gets it,
/// as before K3. Each step is logged under "Relay".
final class RunEndedUpload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = RunEndedUpload()
    static let identifier = "nl.irlabs.runsteady.run-ended"

    /// K4: how long a phone in reach gets to confirm the run before the relay is asked. A reply
    /// usually takes about a second; then the phone announces the check-in itself and no push is
    /// needed (it would come on top of the phone's own notification).
    static let phoneGrace: Duration = .seconds(8)

    private let lock = NSLock()
    /// Response bodies by task, filled as data arrives.
    private var bodies: [Int: Data] = [:]
    /// Background tasks watchOS handed over while it delivers this session's events.
    private var refreshTasks: [WKURLSessionRefreshBackgroundTask] = []

    private let startedKey = "relayRunEndedStarted"
    /// When each upload was queued (run id → run end), to log how long watchOS held it.
    private var started: [String: Date] {
        get { (UserDefaults.standard.dictionary(forKey: startedKey) as? [String: Date]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: startedKey) }
    }

    /// Made at launch too: a session with the same identifier picks up the events of uploads that
    /// finished while the app wasn't running.
    private(set) lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }()

    func reconnect() { _ = session }

    /// At the end of a real run, right after it went to the phone (app still in front).
    @MainActor
    func runEnded(_ record: SessionRecord, at end: Date = .now) async {
        guard InstallCredentials.load() != nil else {
            Diag.log("Relay", "Run \(record.shortID): no relay credentials from the phone yet, no upload")
            return
        }
        if Connectivity.shared.phoneReachable,
           await Connectivity.shared.waitForConfirmation(of: record.id, timeout: Self.phoneGrace) {
            Diag.log("Relay", "Run \(record.shortID): the phone has it, no upload")
            return
        }
        queue(runID: record.id, endedAt: end, remindAt: ReminderRule.remindAt(runEnd: end))
    }

    /// Diagnostics (K3g): a made-up run, ended now, its reminder in `reminderIn`. The phone doesn't
    /// have it, so it gets the push and, unless the check-in is opened, the reminder.
    func test(reminderIn: TimeInterval) {
        let now = Date()
        queue(runID: UUID(), endedAt: now, remindAt: now.addingTimeInterval(reminderIn))
    }

    /// The body goes to a file (background uploads only take files).
    private func queue(runID: UUID, endedAt: Date, remindAt: Date?) {
        let short = runID.short
        guard let credentials = InstallCredentials.load() else {
            Diag.log("Relay", "Run ended \(short): no relay credentials from the phone yet")
            return
        }
        do {
            var json: [String: Any] = ["run_id": runID.uuidString, "ended_at": Relay.iso.string(from: endedAt)]
            if let remindAt { json["remind_at"] = Relay.iso.string(from: remindAt) }
            var request = try Relay.request("run-ended", json: json, credentials: credentials)
            let body = request.httpBody ?? Data()
            request.httpBody = nil
            let file = Self.file(for: runID.uuidString)
            try body.write(to: file)
            let task = session.uploadTask(with: request, fromFile: file)
            task.taskDescription = runID.uuidString
            lock.withLock { started[runID.uuidString] = endedAt }
            task.resume()
            Diag.log("Relay", "Run ended \(short): upload queued, reminder "
                     + "\(remindAt?.formatted(date: .omitted, time: .shortened) ?? "none") (\(Connectivity.describe(.default)))")
        } catch {
            Diag.log("Relay", "Run ended \(short): couldn't queue the upload: \(error.localizedDescription)")
        }
    }

    /// `/run-ended` answers `{"pushed": true}` when it sent the check-in push.
    static func pushed(in data: Data?) -> Bool {
        guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return json["pushed"] as? Bool ?? false
    }

    private static func file(for runID: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("run-ended-\(runID).json")
    }

    /// From `WatchAppDelegate.handle(_:)`: keep the task until the session's events are delivered.
    func hold(_ task: WKURLSessionRefreshBackgroundTask) {
        Diag.log("Relay", "Woken for upload events (app \(Diag.phase))")
        lock.withLock { refreshTasks.append(task) }
        reconnect()
    }

    // MARK: URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.withLock { bodies[dataTask.taskIdentifier, default: Data()].append(data) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let runID = task.taskDescription ?? "?"
        let data = lock.withLock { bodies.removeValue(forKey: task.taskIdentifier) }
        let since = lock.withLock { started.removeValue(forKey: runID) }
        let held = Diag.delay(since: since)
        let short = runID.prefix(8).lowercased()
        if let error {
            Diag.log("Relay", "Run ended \(short): failed after \(held): \(error.localizedDescription)")
        } else {
            Diag.log("Relay", "Run ended \(short): sent, \(held) after the end (app \(Diag.phase)): "
                     + Relay.describe(task.response, data))
            // J1 fallback: the relay pushed while the app may be in front, where the forwarded push is swallowed.
            if Self.pushed(in: data), let id = UUID(uuidString: runID) {
                DispatchQueue.main.async { RunEndedNotice.shared.relayPushed(runID: id) }
            }
        }
        try? FileManager.default.removeItem(at: Self.file(for: runID))
        finishRefreshTasks()
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        finishRefreshTasks()
    }

    private func finishRefreshTasks() {
        let tasks = lock.withLock {
            defer { refreshTasks.removeAll() }
            return refreshTasks
        }
        guard !tasks.isEmpty else { return }
        DispatchQueue.main.async { tasks.forEach { $0.setTaskCompletedWithSnapshot(false) } }
    }
}
