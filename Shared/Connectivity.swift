import Foundation
import RunSteadyKit
import WatchConnectivity

/// Phone ↔ watch sync. Sessions travel watch → phone twice: as a live message when the phone is
/// reachable (wakes the phone app even after a force-quit) and as a queued user-info transfer
/// (delivered whenever the watch is back in range). The phone dedupes by id. The queued copy is held
/// while the phone is locked (H6), so the watch keeps each run until a reply confirms it and resends
/// it as a message when the phone comes back in reach. The active plan
/// (plus `PlanInfo`: gap clock, decision, heart rate zones) travels phone → watch as application
/// context (latest value wins). The phone re-sends its latest
/// plan whenever the session (re)activates or the watch state changes, so one failed send
/// does not leave the watch on a stale schedule.
/// The watch publishes its `AppVersion` and the plan it holds (`PlanReceipt`, G9) the same way
/// (watch → phone application context), so the phone always knows what the watch app last had,
/// even when it is out of range.
///
/// K3d: the phone's relay install credentials ride along in that context, so the watch can report
/// the end of a run to the relay itself (K3e).
///
/// Plans and receipts land in an `Inbox` (G8): the app delegate activates the session at launch,
/// before the app model listens, and a plan delivered in that moment used to be dropped.
///
/// Every event is written to the diagnostics log (`Diag`), with the delivery path and, for
/// sessions, the delay since the watch sent it.
final class Connectivity: NSObject, WCSessionDelegate {
    static let shared = Connectivity()
    private let lock = NSLock()
    private var latestPlan: ActivePlan?
    private var latestInfo: PlanInfo?
    private var latestCredentials: InstallCredentials?
    private var activationRequested = false

    /// Real sessions that arrived before anyone listened (e.g. a background launch before the
    /// UI exists). Handed over as soon as `onSession` is set. Main actor only.
    private var pendingSessions: [SessionRecord] = []
    var onSession: (@MainActor (SessionRecord) -> Void)? {
        didSet { Task { @MainActor in self.flushPendingSessions() } }
    }
    struct ReceivedPlan {
        let plan: ActivePlan
        let info: PlanInfo?
    }
    /// Watch: plans from the phone. Held until the watch model listens (G8).
    @MainActor let plans = Inbox<ReceivedPlan>()
    /// Phone: what the watch reports it holds (G9). Held until the app model listens.
    @MainActor let watchPlans = Inbox<PlanReceipt>()
    /// Phone only: the watch app reported its version, or its install state changed.
    var onWatchState: (@MainActor (_ watch: AppVersion?, _ installed: Bool) -> Void)?
    /// A diagnostics test run (`SessionRecord.isTest`), with the path it came by and when it was sent.
    var onTestRun: (@MainActor (_ record: SessionRecord, _ path: String, _ sentAt: Date?) -> Void)?
    /// Watch only: the phone acknowledged a test run. `kind` is "received" (WatchConnectivity) or "healthKit".
    var onTestAck: (@MainActor (_ runID: UUID, _ kind: String, _ path: String) -> Void)?

    /// This binary's own version, from its Info.plist.
    static let ownVersion = AppVersion(infoDictionary: Bundle.main.infoDictionary)
    private var lastWatchVersion: AppVersion?
    private var lastWatchDevice: DeviceInfo?
    /// Phone: what the watch app last reported about itself (diagnostics reports).
    var watchReport: (version: AppVersion?, device: DeviceInfo?) { lock.withLock { (lastWatchVersion, lastWatchDevice) } }

    /// Safe to call more than once (app delegate and app model both do).
    func activate() {
        guard WCSession.isSupported() else {
            Diag.log("WC", "WatchConnectivity not supported")
            return
        }
        let first = lock.withLock { () -> Bool in
            defer { activationRequested = true }
            return !activationRequested
        }
        guard first else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        Diag.log("WC", "Activating")
    }

    /// Sends a finished session as a queued user-info transfer. With `viaMessage`, it also goes out as
    /// a live message when the counterpart is reachable (that path wakes the iPhone app in the background).
    func send(_ record: SessionRecord, viaMessage: Bool = false) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated,
              let data = try? JSONEncoder().encode(record) else {
            Diag.log("WC", "Session \(record.shortID) not sent: session not activated")
            return
        }
        let payload: [String: Any] = ["session": data, "sentAt": Date().timeIntervalSince1970]
        if viaMessage {
            #if os(watchOS)
            // H6: kept until the phone confirms it, and resent when the phone comes back in reach.
            // Test runs too, so the diagnostics fake run checks the same delivery path.
            remember(record.id, data: data, sentAt: Date())
            #endif
            if session.isReachable {
                sendMessage(payload, id: record.id, label: "Session \(record.shortID)")
            } else {
                Diag.log("WC", "Session \(record.shortID): not reachable, no message")
            }
        }
        session.transferUserInfo(payload)
        Diag.log("WC", "Session \(record.shortID) queued as userInfo (\(session.outstandingUserInfoTransfers.count) outstanding)")
    }

    /// A live message with a reply, which confirms the run (H6).
    private func sendMessage(_ payload: [String: Any], id: UUID, label: String) {
        WCSession.default.sendMessage(payload, replyHandler: { reply in
            Diag.log("WC", "\(label): message reply \(reply.keys.sorted())")
            #if os(watchOS)
            self.confirm(id, how: "message reply")
            #endif
            self.handle(reply, path: "message reply")
        }, errorHandler: { error in
            Diag.log("WC", "\(label): message failed: \(error.localizedDescription)")
        })
        Diag.log("WC", "\(label) sent as message")
    }

    #if os(watchOS)
    private let unconfirmedKey = "unconfirmedRuns"

    private func updateUnconfirmed<T>(_ change: (inout UnconfirmedRuns) -> T) -> T {
        lock.withLock {
            var runs = UserDefaults.standard.data(forKey: unconfirmedKey)
                .flatMap { try? JSONDecoder().decode(UnconfirmedRuns.self, from: $0) } ?? UnconfirmedRuns()
            let result = change(&runs)
            UserDefaults.standard.set(try? JSONEncoder().encode(runs), forKey: unconfirmedKey)
            return result
        }
    }

    private func remember(_ id: UUID, data: Data, sentAt: Date) {
        updateUnconfirmed { $0.add(id, payload: data, at: sentAt) }
    }

    /// Runs the phone confirmed while this app ran (K3e).
    private var confirmedRuns: Set<UUID> = []

    /// K3e: waits up to `timeout` for the phone to confirm run `id` (a reply to its message). True:
    /// the phone has it and announces the check-in itself.
    func waitForConfirmation(of id: UUID, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if lock.withLock({ confirmedRuns.contains(id) }) { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return lock.withLock { confirmedRuns.contains(id) }
    }

    private func confirm(_ id: UUID, how: String) {
        lock.withLock { _ = confirmedRuns.insert(id) }
        let had = updateUnconfirmed { runs -> Bool in
            let had = runs.contains(id)
            runs.confirm(id)
            return had
        }
        if had { Diag.log("WC", "Session \(id.short) confirmed by \(how)") }
    }

    /// H6 (B): whether the phone can get a live message now; the run summary says where the check-in waits.
    var phoneReachable: Bool {
        WCSession.isSupported() && WCSession.default.activationState == .activated && WCSession.default.isReachable
    }

    /// H6: the phone is reachable again (or the app came back): resend what it hasn't confirmed. The
    /// phone may be locked; a live message still gets through then, the queued userInfo doesn't.
    func resendUnconfirmed(reason: String) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isReachable else { return }
        let now = Date()
        let due = updateUnconfirmed { runs -> [UnconfirmedRuns.Entry] in
            runs.dropExpired(now: now)
            let due = runs.due(now: now)
            due.forEach { runs.resent($0.id) }
            return due
        }
        guard !due.isEmpty else { return }
        Diag.log("WC", "Resending \(due.count) unconfirmed run(s) (\(reason))")
        for entry in due {
            let payload: [String: Any] = ["session": entry.payload, "sentAt": entry.firstSent.timeIntervalSince1970,
                                          "resend": entry.resends + 1]
            sendMessage(payload, id: entry.id, label: "Session \(entry.id.short) resend \(entry.resends + 1)")
        }
    }
    #endif

    /// Phone → watch: confirms a test run. Sent both ways, the watch ignores repeats.
    func sendTestAck(_ runID: UUID, kind: String) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated else { return }
        let payload: [String: Any] = ["testAck": runID.uuidString, "ackKind": kind]
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil) { error in
                Diag.log("WC", "Ack \(kind) message failed: \(error.localizedDescription)")
            }
        }
        session.transferUserInfo(payload)
        Diag.log("WC", "Ack \(kind) for \(runID.short) sent (reachable: \(session.isReachable))")
    }

    #if os(watchOS)
    /// Watch → phone: the log entries the phone hasn't confirmed yet (H14). `upTo` comes back in
    /// `didFinish` and becomes the mark.
    func sendLog(_ batch: LogBatch) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated else {
            Diag.log("WC", "Log not sent: session not activated")
            return
        }
        var metadata: [String: Any] = ["kind": "diagnosticsLog"]
        if let upTo = batch.upTo { metadata["upTo"] = upTo.timeIntervalSince1970 }
        session.transferFile(batch.url, metadata: metadata)
        Diag.log("WC", "Log file queued: \(batch.count) entries (\(session.outstandingFileTransfers.count) outstanding)")
    }

    /// Watch → phone: a run's H8 trace (start of the run in detail).
    func sendTrace(_ url: URL) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated else {
            Diag.log("WC", "Trace not sent: session not activated")
            return
        }
        let name = url.lastPathComponent
        // H14: each trace goes once; one still on its way isn't queued again.
        if session.outstandingFileTransfers.contains(where: { $0.file.metadata?["name"] as? String == name }) {
            Diag.log("WC", "Trace \(name) already on its way")
            return
        }
        session.transferFile(url, metadata: ["kind": "runTrace", "name": name])
        Diag.log("WC", "Trace \(name) queued")
    }
    #endif

    /// Remembers `plan` and pushes it now if possible; otherwise it goes out on the next activation.
    /// With `viaMessage` (the resend button, G9) it also goes as a live message when the watch is reachable.
    func send(_ plan: ActivePlan, info: PlanInfo? = nil, viaMessage: Bool = false) {
        lock.withLock {
            latestPlan = plan
            latestInfo = info
        }
        pushLatestPlan(viaMessage: viaMessage)
    }

    #if os(iOS)
    /// K3d: the relay credentials for the watch, sent with the plan (now, if they changed).
    func send(_ credentials: InstallCredentials) {
        let changed = lock.withLock { () -> Bool in
            defer { latestCredentials = credentials }
            return latestCredentials != credentials
        }
        if changed { pushLatestPlan() }
    }
    #endif

    private func pushLatestPlan(viaMessage: Bool = false) {
        let (latest, info, credentials) = lock.withLock { (latestPlan, latestInfo, latestCredentials) }
        guard let plan = latest, WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else {
            Diag.log("WC", "Plan send deferred: session not activated")
            return
        }
        #if os(iOS)
        guard session.isPaired, session.isWatchAppInstalled else {
            Diag.log("WC", "Plan send deferred: paired=\(session.isPaired) watchAppInstalled=\(session.isWatchAppInstalled)")
            return
        }
        #endif
        do {
            var context: [String: Any] = ["plan": try JSONEncoder().encode(plan)]
            if let info { context["planInfo"] = try JSONEncoder().encode(info) }
            if let credentials { context["install"] = try JSONEncoder().encode(credentials) }
            // Every push differs, so the watch gets it (and confirms it) even when the plan is unchanged.
            context["sentAt"] = Date().timeIntervalSince1970
            try session.updateApplicationContext(context)
            Diag.log("WC", "Plan sent: \(plan.title)\(credentials.map { ", install \($0.shortID)" } ?? "")")
            if viaMessage, session.isReachable {
                session.sendMessage(context, replyHandler: nil) { error in
                    Diag.log("WC", "Plan message failed: \(error.localizedDescription)")
                }
            }
        } catch {
            Diag.log("WC", "Plan send failed: \(error.localizedDescription)")
        }
    }

    #if os(watchOS)
    private let receiptKey = "planReceipt"

    /// G9: the plan this watch now holds. Kept, so it is reported again after a relaunch.
    func report(_ receipt: PlanReceipt) {
        UserDefaults.standard.set(try? JSONEncoder().encode(receipt), forKey: receiptKey)
        publishState()
    }

    /// The app version and the plan receipt, in one context (each update replaces the whole context).
    private func publishState() {
        guard WCSession.default.activationState == .activated,
              let data = try? JSONEncoder().encode(Self.ownVersion) else { return }
        var context: [String: Any] = ["appVersion": data]
        context["device"] = try? JSONEncoder().encode(DeviceInfo.current)
        if let receipt = UserDefaults.standard.data(forKey: receiptKey) { context["planReceipt"] = receipt }
        do {
            try WCSession.default.updateApplicationContext(context)
        } catch {
            Diag.log("WC", "State publish failed: \(error.localizedDescription)")
        }
    }
    #endif

    #if os(iOS)
    /// Ask a reachable watch app for its version right now (e.g. "Try again"). Without a reply the
    /// last published version stays in place.
    func refreshWatchState() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let session = WCSession.default
        reportWatchState(session)
        guard session.isReachable else { return }
        session.sendMessage(["request": "appVersion"], replyHandler: { [weak self] reply in
            self?.handle(reply, path: "version reply")
        }, errorHandler: { error in
            Diag.log("WC", "Version request failed: \(error.localizedDescription)")
        })
    }

    private func reportWatchState(_ session: WCSession) {
        let installed = session.isPaired && session.isWatchAppInstalled
        let watch = lock.withLock { lastWatchVersion }
        Task { @MainActor in self.onWatchState?(watch, installed) }
    }
    #endif

    /// One line describing the session, for the log.
    static func describe(_ session: WCSession) -> String {
        var parts = ["state=\(session.activationState.rawValue)", "reachable=\(session.isReachable)"]
        #if os(iOS)
        parts += ["paired=\(session.isPaired)", "watchAppInstalled=\(session.isWatchAppInstalled)"]
        #else
        parts += ["companionInstalled=\(session.isCompanionAppInstalled)"]
        #endif
        parts.append("outstandingUserInfo=\(session.outstandingUserInfoTransfers.count)")
        return parts.joined(separator: " ")
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if let error { Diag.log("WC", "Activation failed: \(error.localizedDescription)") }
        Diag.log("WC", "Activated: \(Self.describe(session))")
        handle(session.receivedApplicationContext, path: "context (on activation)")
        pushLatestPlan()
        #if os(watchOS)
        // After a plan that came with the activation has been taken (main actor), so the report has it.
        Task { @MainActor in self.publishState() }
        resendUnconfirmed(reason: "activation")
        #else
        refreshWatchState()
        #endif
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        if message["request"] as? String == "appVersion", let data = try? JSONEncoder().encode(Self.ownVersion) {
            var reply: [String: Any] = ["appVersion": data]
            reply["device"] = try? JSONEncoder().encode(DeviceInfo.current)
            replyHandler(reply)
            return
        }
        handle(message, path: "message")
        replyHandler(["received": true])
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handle(message, path: "message")
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        handle(userInfo, path: "userInfo")
    }

    func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        let what = userInfoTransfer.userInfo.keys.sorted().joined(separator: ",")
        Diag.log("WC", "userInfo [\(what)] delivered\(error.map { " with error: \($0.localizedDescription)" } ?? "")")
        #if os(watchOS)
        if error == nil, let data = userInfoTransfer.userInfo["session"] as? Data,
           let record = try? JSONDecoder().decode(SessionRecord.self, from: data) {
            confirm(record.id, how: "userInfo delivery")
        }
        #endif
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handle(applicationContext, path: "context")
    }

    #if os(watchOS)
    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let metadata = fileTransfer.file.metadata
        let isTrace = metadata?["kind"] as? String == "runTrace"
        Diag.log("WC", "\(isTrace ? "Trace" : "Log file") transfer \(error.map { "failed: \($0.localizedDescription)" } ?? "delivered")")
        // H14: confirmed, so it isn't sent again and may be dropped once it's 2 days old.
        guard error == nil else { return }
        if isTrace {
            if let name = metadata?["name"] as? String { DiagStore.shared.markTracesSent([name]) }
        } else if let upTo = metadata?["upTo"] as? Double {
            DiagStore.shared.markLogSent(upTo: Date(timeIntervalSince1970: upTo))
        }
    }
    #endif

    #if os(iOS)
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The file is deleted once this returns, so read it now.
        if file.metadata?["kind"] as? String == "runTrace" {
            let name = file.metadata?["name"] as? String ?? file.fileURL.lastPathComponent
            DiagStore.shared.importTrace(from: file.fileURL, name: name)
            Diag.log("WC", "Watch trace received: \(name)")
            return
        }
        let added = DiagStore.shared.importWatchLog(from: file.fileURL)
        Diag.log("WC", "Watch log received: \(added) new entries")
    }
    #endif

    private func handle(_ message: [String: Any], path: String) {
        let sentAt = (message["sentAt"] as? Double).map(Date.init(timeIntervalSince1970:))
        if let data = message["session"] as? Data {
            if let record = try? JSONDecoder().decode(SessionRecord.self, from: data) {
                let resend = (message["resend"] as? Int).map { " (resend \($0))" } ?? ""
                Diag.log("WC", "Session \(record.shortID)\(record.isTestRun ? " (test)" : "") via \(path)\(resend), "
                         + "\(Diag.delay(since: sentAt)) after send, app \(Diag.phase)")
                if record.isTestRun {
                    let via = message["resend"] == nil ? path : "\(path)\(resend)"
                    Task { @MainActor in self.onTestRun?(record, via, sentAt) }
                } else {
                    Task { @MainActor in self.deliver(record) }
                }
            } else {
                Diag.log("WC", "Session via \(path) could not be decoded")
            }
        }
        if let id = (message["testAck"] as? String).flatMap(UUID.init(uuidString:)) {
            let kind = message["ackKind"] as? String ?? "received"
            Task { @MainActor in self.onTestAck?(id, kind, path) }
        }
        if let data = message["plan"] as? Data, let plan = try? JSONDecoder().decode(ActivePlan.self, from: data) {
            let info = (message["planInfo"] as? Data).flatMap { try? JSONDecoder().decode(PlanInfo.self, from: $0) }
            Diag.log("WC", "Plan via \(path): \(plan.title)\(info?.zones == nil ? "" : ", with zones")")
            Task { @MainActor in self.plans.receive(ReceivedPlan(plan: plan, info: info)) }
        }
        #if os(watchOS)
        if let data = message["install"] as? Data, let credentials = try? JSONDecoder().decode(InstallCredentials.self, from: data),
           credentials != InstallCredentials.load() {
            let saved = credentials.save()
            Diag.log("WC", "Relay install \(credentials.shortID) via \(path)\(saved ? "" : ": Keychain save failed")")
        }
        #endif
        #if os(iOS)
        if let data = message["appVersion"] as? Data, let version = try? JSONDecoder().decode(AppVersion.self, from: data) {
            Diag.log("WC", "Watch version via \(path): \(version.label)")
            lock.withLock { lastWatchVersion = version }
            reportWatchState(.default)
        }
        if let data = message["device"] as? Data, let device = try? JSONDecoder().decode(DeviceInfo.self, from: data) {
            lock.withLock { lastWatchDevice = device }
        }
        if let data = message["planReceipt"] as? Data, let receipt = try? JSONDecoder().decode(PlanReceipt.self, from: data) {
            Diag.log("WC", "Watch holds \(receipt.plan.title) via \(path)")
            Task { @MainActor in self.watchPlans.receive(receipt) }
        }
        #endif
    }

    @MainActor
    private func deliver(_ record: SessionRecord) {
        if let onSession {
            onSession(record)
        } else {
            pendingSessions.append(record)
            Diag.log("WC", "Session \(record.shortID) held until the app model is ready")
        }
    }

    @MainActor
    private func flushPendingSessions() {
        guard let onSession, !pendingSessions.isEmpty else { return }
        let held = pendingSessions
        pendingSessions = []
        held.forEach(onSession)
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) { Diag.log("WC", "Became inactive") }
    func sessionDidDeactivate(_ session: WCSession) {
        Diag.log("WC", "Deactivated, reactivating")
        session.activate()
    }
    /// Pairing or watch-app install changed (e.g. the watch app was just installed): resend.
    func sessionWatchStateDidChange(_ session: WCSession) {
        Diag.log("WC", "Watch state changed: \(Self.describe(session))")
        pushLatestPlan()
        reportWatchState(session)
    }
    #endif

    func sessionReachabilityDidChange(_ session: WCSession) {
        Diag.log("WC", "Reachable: \(session.isReachable)")
        #if os(iOS)
        if session.isReachable { refreshWatchState() }
        #else
        if session.isReachable { resendUnconfirmed(reason: "phone reachable") }
        #endif
    }
}

extension UUID {
    /// First 8 hex digits, for log lines.
    var short: String { String(uuidString.prefix(8)).lowercased() }
}

extension SessionRecord {
    var shortID: String { id.short }
}
