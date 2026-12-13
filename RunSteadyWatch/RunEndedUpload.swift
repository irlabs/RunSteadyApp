import Foundation
import WatchKit

/// K2c spike: "run ended" to the relay as a background `URLSession` upload, so watchOS sends it
/// whenever the watch gets a network (known Wi-Fi, the phone over Bluetooth, cellular), also when
/// the app is suspended. Started from the diagnostics screen with a fresh run id and end time = now,
/// not from a real run (that comes with K3e). Each step is logged under "Spike".
final class RunEndedUpload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = RunEndedUpload()
    static let identifier = "nl.irlabs.runsteady.run-ended"

    private let lock = NSLock()
    /// Response bodies by task, filled as data arrives.
    private var bodies: [Int: Data] = [:]
    /// Background tasks watchOS handed over while it delivers this session's events.
    private var refreshTasks: [WKURLSessionRefreshBackgroundTask] = []

    private let startedKey = "spikeRunEndedStarted"
    /// When each upload was started (run id → time), to log how long watchOS held it.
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

    /// A fresh run id, end time now: the body goes to a file (background uploads only take files).
    func start() {
        guard let config = SpikeConfig.current else {
            Diag.log("Spike", "Run ended: no spike token in this build (Shared/SpikeSecrets.plist)")
            return
        }
        let runID = UUID().uuidString
        let endedAt = Date()
        do {
            var request = try config.request("run-ended", json: [
                "run_id": runID,
                "ended_at": ISO8601DateFormatter().string(from: endedAt),
            ])
            let body = request.httpBody ?? Data()
            request.httpBody = nil
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("run-ended-\(runID).json")
            try body.write(to: file)
            let task = session.uploadTask(with: request, fromFile: file)
            task.taskDescription = runID
            lock.withLock { started[runID] = endedAt }
            task.resume()
            Diag.log("Spike", "Run ended \(runID.prefix(8).lowercased()): upload queued (\(Connectivity.describe(.default)))")
        } catch {
            Diag.log("Spike", "Run ended: couldn't queue the upload: \(error.localizedDescription)")
        }
    }

    /// From `WatchAppDelegate.handle(_:)`: keep the task until the session's events are delivered.
    func hold(_ task: WKURLSessionRefreshBackgroundTask) {
        Diag.log("Spike", "Woken for upload events (app \(Diag.phase))")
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
            Diag.log("Spike", "Run ended \(short): failed after \(held): \(error.localizedDescription)")
        } else {
            Diag.log("Spike", "Run ended \(short): sent, \(held) after the end (app \(Diag.phase)): "
                     + SpikeConfig.describe(task.response, data))
        }
        try? FileManager.default.removeItem(
            at: FileManager.default.temporaryDirectory.appendingPathComponent("run-ended-\(runID).json"))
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
