import Foundation
import RunSteadyKit
import SwiftData
import UIKit

/// Where reports go: the server, or the demo's stand-in (UI tests). Each call answers with the HTTP status, nil
/// when there was none.
@MainActor
protocol ReportTransport {
    func put(_ envelope: ReportEnvelope) async -> Int?
    func delete(reporterID: UUID) async -> Int?
}

/// `PUT /reports/<session>`, `PUT /reports/<session>/feedback`, `DELETE /reports` on the relay's API, with the K3
/// install credentials. The reporter id travels in the body or a header and never next to the install id in storage.
struct ReportServer: ReportTransport {
    func put(_ envelope: ReportEnvelope) async -> Int? {
        let path = "reports/\(envelope.sessionID)" + (envelope.createdAt == nil ? "" : "/feedback")
        guard let body = try? JSONEncoder().encode(envelope) else { return 400 }
        return await send("PUT", path, body: body)
    }

    func delete(reporterID: UUID) async -> Int? {
        await send("DELETE", "reports", reporterID: reporterID)
    }

    private func send(_ method: String, _ path: String, body: Data? = nil, reporterID: UUID? = nil) async -> Int? {
        guard let credentials = PushRegistration.registeredCredentials else {
            Diag.log("Reports", "\(method) waits: not registered at the relay yet")
            return nil
        }
        var request = Relay.request(method, path, body: body, credentials: credentials)
        if let reporterID { request.setValue(reporterID.uuidString.lowercased(), forHTTPHeaderField: "X-Reporter-Id") }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            Diag.log("Reports", "\(method) /\(path.prefix(16)): \(body?.count ?? 0) bytes, \(Relay.describe(response, data))")
            return Relay.status(response)
        } catch {
            Diag.log("Reports", "\(method) /\(path.prefix(16)) failed, retried later: \(error.localizedDescription)")
            return nil
        }
    }
}

/// Demo and UI tests: nothing leaves the phone. `-demoReportsReject <n>` refuses the n-th report.
@MainActor
final class DemoReportServer: ReportTransport {
    private(set) var log: [String] = []
    private var puts = 0

    func put(_ envelope: ReportEnvelope) async -> Int? {
        try? await Task.sleep(for: .milliseconds(50))
        puts += 1
        let status = puts == UserDefaults.standard.integer(forKey: "demoReportsReject") ? 422 : 200
        log.append("\(envelope.createdAt == nil ? "report" : "feedback") \(envelope.day) \(status)")
        return status
    }

    func delete(reporterID: UUID) async -> Int? {
        log.append("delete 200")
        return 200
    }
}

/// Phase DR: records a replayable report of every check-in at the runner's choice, keeps it three weeks, and sends
/// it when the runner switched that on.
///
/// Final at the choice, or, when the runner chats on after it, once the check-in closes and the last reply is in
/// (at the latest when the next run arrives).
@MainActor
final class DiagnosticsReports: ObservableObject {
    private let context: ModelContext
    private let transport: ReportTransport
    private let defaults: UserDefaults
    /// Set by the app model, which owns the plan.
    var snapshot: () -> PlanSnapshot = { fatalError("not connected") }
    var settings: () -> ReportSettings = { ReportSettings() }

    /// "Diagnostics reports": the runner's consent. Off by default.
    @Published private(set) var isOn: Bool
    @Published private(set) var counts = Counts()

    struct Counts: Equatable {
        var reports = 0, unsent = 0, rejected = 0, feedback = 0, unsentFeedback = 0
    }

    private static let reporterKey = "diagnosticsReporterID"
    private static let deleteKey = "diagnosticsDeletePending"

    init(context: ModelContext, isDemo: Bool) {
        self.context = context
        transport = isDemo ? DemoReportServer() : ReportServer()
        // The demo never touches the real switch, and starts with it off.
        if isDemo, let demo = UserDefaults(suiteName: "demoReports") {
            demo.removePersistentDomain(forName: "demoReports")
            defaults = demo
        } else {
            defaults = .standard
        }
        isOn = defaults.bool(forKey: AppSettings.Key.diagnosticsReports)
    }

    /// What the demo's server got, for the UI tests.
    var demoLog: [String]? { (transport as? DemoReportServer)?.log }

    // MARK: Recording (DR2, DR3)

    /// Check-ins on screen, and replies or note extractions still on their way per check-in.
    private var onScreen: Set<UUID> = []
    private var busy: [UUID: Int] = [:]

    /// The check-in opened. The first time, before any answer, it takes the "before" snapshot (DR2).
    func opened(_ session: StoredSession, before: () -> PlanSnapshot) {
        onScreen.insert(session.id)
        guard session.checkInPayload == nil, session.beforePayload == nil else { return }
        session.before = before()
        try? context.save()
    }

    /// The check-in closed, by X, a swipe or a choice.
    func closed(_ session: StoredSession) {
        onScreen.remove(session.id)
        finalizeIfDone(session.id)
    }

    func began(_ sessionID: UUID) { busy[sessionID, default: 0] += 1 }

    func ended(_ sessionID: UUID) {
        busy[sessionID] = max(0, (busy[sessionID] ?? 0) - 1)
        if !onScreen.contains(sessionID) { finalizeIfDone(sessionID) }
    }

    /// The runner chats on after their choice: the report isn't final any more.
    func chatsOn(_ sessionID: UUID) {
        guard let stored = stored(sessionID), stored.finalizedAt != nil else { return }
        stored.finalizedAt = nil
        try? context.save()
    }

    /// The next session is settled. `offered` was taken before the choice was applied.
    /// - Parameter choice: nil when the next run came first.
    func record(_ session: StoredSession, offered: PlanSnapshot, proposed: ReportedCard, trace: RuleTrace,
                choice: ReportChoice?, accepted: ActivePlan) {
        guard let run = session.record else { return }
        var report = DiagnosticReport(run: run, checkIn: session.checkIn, chat: session.reportMessages, sessions: allSessions(),
                                      settings: settings(), before: session.before, startedAt: session.before?.takenAt)
        report.settings.setCoach(session)
        report.settings.manualSchedule = offered.plan.isManual ? offered.plan.schedule : nil
        report.settings.dismissedSuggestion = offered.dismissedSuggestion
        report.offered = offered
        report.proposed = proposed
        report.trace = trace
        report.choice = choice
        report.accepted = accepted
        stored(session.id).map(context.delete)
        context.insert(StoredReport(report, createdAt: .now))
        try? context.save()
        Diag.log("Reports", "Report for \(run.shortID): \(choice?.rawValue ?? "no choice")")
        finalizeIfDone(session.id)
    }

    /// The next run arrived (before it's stored) or the app starts: what still waited for a close is final now.
    func finalizeOpen() {
        for open in fetch(StoredReport.self) where open.finalizedAt == nil { finalize(open) }
    }

    private func finalizeIfDone(_ sessionID: UUID) {
        guard busy[sessionID, default: 0] == 0, let open = stored(sessionID), open.finalizedAt == nil else { return }
        finalize(open)
    }

    /// Reads the conversation, check-in and notes again (they may have grown since the choice) and closes the report.
    private func finalize(_ stored: StoredReport) {
        let id = stored.id
        guard var report = stored.report else { return }
        if let session = fetch(StoredSession.self).first(where: { $0.id == id }) {
            report.chat = session.reportMessages
            report.checkIn = session.checkIn
            report.settings.setCoach(session)
        }
        report.after = snapshot()
        report.finalizedAt = .now
        stored.report = report
        stored.finalizedAt = report.finalizedAt
        (stored.sentAt, stored.rejected) = (nil, false)
        try? context.save()
        Diag.log("Reports", "Report for \(id.short) final: \(stored.payload.count) bytes, \(report.history.count) earlier runs, \(report.chat.count) messages")
        refresh()
        flush()
    }

    func allSessions() -> [ReportedSession] {
        fetch(StoredSession.self).compactMap { session in
            session.record.map { ReportedSession(record: $0, checkIn: session.checkIn, chat: session.reportMessages) }
        }
    }

    /// At launch: three weeks after a report was final it goes, sent or not, and so does its feedback.
    func prune(now: Date = .now) {
        let expired = fetch(StoredReport.self).filter { DiagnosticReport.isExpired(finalizedAt: $0.finalizedAt ?? $0.createdAt, now: now) }
        expired.forEach(context.delete)
        let kept = Set(fetch(StoredReport.self).map(\.id)).subtracting(expired.map(\.id))
        for feedback in fetch(StoredFeedback.self) where !kept.contains(feedback.sessionID) { context.delete(feedback) }
        try? context.save()
        if !expired.isEmpty { Diag.log("Reports", "Pruned \(expired.count) report(s) older than \(DiagnosticReport.keepDays) days") }
        refresh()
    }

    // MARK: The switch (DR3, DR5)

    /// Random, made the first time the switch goes on and kept from then on. Not the install id.
    private var reporterID: UUID? {
        defaults.string(forKey: Self.reporterKey).flatMap(UUID.init(uuidString:))
    }

    /// After the consent sheet. Sends everything unsent of the last three weeks, oldest first.
    func turnOn() {
        if reporterID == nil { defaults.set(UUID().uuidString, forKey: Self.reporterKey) }
        setOn(true)
        flush()
    }

    /// Deletes everything under the reporter id on the server (again on the next foreground if it can't now). What
    /// is still on the phone counts as unsent again: the consent text promises those three weeks when it goes back on.
    func turnOff() {
        setOn(false)
        defaults.set(true, forKey: Self.deleteKey)
        fetch(StoredReport.self).forEach { $0.sentAt = nil }
        fetch(StoredFeedback.self).forEach { $0.sentAt = nil }
        try? context.save()
        refresh()
        flush()
    }

    private func setOn(_ on: Bool) {
        defaults.set(on, forKey: AppSettings.Key.diagnosticsReports)
        isOn = on
        Diag.log("Reports", "Diagnostics reports \(on ? "on" : "off")")
    }

    var appSettings: AppSettings { AppSettings(diagnosticsReports: isOn) }

    // MARK: Feedback (DR6)

    func hasReport(_ sessionID: UUID) -> Bool { stored(sessionID) != nil }

    func report(problem text: String, sessionID: UUID) {
        context.insert(StoredFeedback(sessionID: sessionID, text: text))
        try? context.save()
        Diag.log("Reports", "Feedback on \(sessionID.short), \(text.count) characters")
        refresh()
        flush()
    }

    // MARK: Sending (DR5)

    private var sending = false
    private var sendAgain = false

    /// Sends what's due, one at a time. After every final report, on launch and foreground, and when switched on.
    func flush() {
        guard !sending else { sendAgain = true; return }
        guard isOn || defaults.bool(forKey: Self.deleteKey) else { return }
        sending = true
        Task {
            let background = UIApplication.shared.beginBackgroundTask(withName: "diagnostics-reports")
            repeat {
                sendAgain = false
                await sendDue()
            } while sendAgain
            sending = false
            refresh()
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    private func sendDue() async {
        guard let reporterID else { return defaults.removeObject(forKey: Self.deleteKey) }
        if defaults.bool(forKey: Self.deleteKey) {
            // Also before anything new goes up, when it was switched on again meanwhile.
            guard UploadVerdict(status: await transport.delete(reporterID: reporterID)) == .sent else { return }
            defaults.removeObject(forKey: Self.deleteKey)
        }
        while isOn, let next = due(StoredReport.self).min(by: { $0.finalizedAt! < $1.finalizedAt! }) {
            let final = next.finalizedAt
            // One that can't be read can't be sent either.
            let envelope = next.report.flatMap { try? ReportEnvelope($0, reporterID: reporterID) }
            let status = if let envelope { await transport.put(envelope) } else { Int?.some(422) }
            // Switched off, or chatted on, while it was under way: it's due again later.
            guard isOn else { return }
            guard next.finalizedAt == final else { continue }
            guard mark(UploadVerdict(status: status), "Report \(next.id.short)", status,
                       sent: { next.sentAt = .now }, rejected: { next.rejected = true }) else { return }
        }
        while isOn, let next = due(StoredFeedback.self).min(by: { $0.createdAt < $1.createdAt }) {
            let feedback = ReportFeedback(sessionID: next.sessionID, createdAt: next.createdAt, text: next.text)
            let envelope = try? ReportEnvelope(feedback, reporterID: reporterID)
            let status = if let envelope { await transport.put(envelope) } else { Int?.some(422) }
            guard isOn else { return }
            guard mark(UploadVerdict(status: status), "Feedback on \(next.sessionID.short)", status,
                       sent: { next.sentAt = .now }, rejected: { next.rejected = true }) else { return }
        }
    }

    /// - Returns: whether to go on with the next one.
    private func mark(_ verdict: UploadVerdict, _ what: String, _ status: Int?, sent: () -> Void, rejected: () -> Void) -> Bool {
        switch verdict {
        case .sent: sent()
        case .reject:
            rejected()
            Diag.log("Reports", "\(what) rejected (\(status ?? 0)), kept on the phone")
        case .stop:
            Diag.log("Reports", "\(what) not sent (\(status.map(String.init) ?? "no answer")), next try in the foreground")
            return false
        }
        try? context.save()
        refresh()
        return true
    }

    private func due(_: StoredReport.Type) -> [StoredReport] {
        fetch(StoredReport.self).filter {
            guard let final = $0.finalizedAt else { return false }
            return $0.sentAt == nil && !$0.rejected && !DiagnosticReport.isExpired(finalizedAt: final, now: .now)
        }
    }

    private func due(_: StoredFeedback.Type) -> [StoredFeedback] {
        fetch(StoredFeedback.self).filter { $0.sentAt == nil && !$0.rejected }
    }

    // MARK: Helpers

    private func refresh() {
        let reports = fetch(StoredReport.self), feedback = fetch(StoredFeedback.self)
        counts = Counts(reports: reports.count, unsent: reports.filter { $0.sentAt == nil && !$0.rejected }.count,
                        rejected: reports.filter(\.rejected).count, feedback: feedback.count,
                        unsentFeedback: feedback.filter { $0.sentAt == nil && !$0.rejected }.count)
    }

    private func stored(_ sessionID: UUID) -> StoredReport? {
        try? context.fetch(FetchDescriptor<StoredReport>(predicate: #Predicate { $0.id == sessionID })).first
    }

    private func fetch<T: PersistentModel>(_: T.Type) -> [T] { (try? context.fetch(FetchDescriptor<T>())) ?? [] }
}

extension StoredSession {
    var reportMessages: [ReportMessage] {
        chat.map { ReportMessage(role: $0.role == .coach ? .coach : .runner, text: $0.text, typed: $0.typed, at: $0.at) }
    }
}

extension ReportSettings {
    /// PX7: as the server said with its last answer in this check-in. Its instructions' version covers model and effort.
    mutating func setCoach(_ session: StoredSession) {
        coach = session.coachModel ?? "scripted"
        promptVersion = session.coachVersion
    }
}

extension ReportNote {
    init(_ note: CoachNote) {
        self.init(id: note.id, kind: note.kind, text: note.text, isOpen: note.isOpen, goodRuns: note.goodRuns,
                  createdAt: note.createdAt, lastMentionedAt: note.lastMentionedAt, sessionID: note.sessionID)
    }
}

// MARK: What the app model puts in a report

extension AppModel {
    /// The complete plan this runner follows. The same for everyone until Phase CI, where it becomes their own.
    var trainingPlan: TrainingPlan { state.plan }

    /// Plan, progress and injury notes now. With `proposal`: at the choice after a check-in.
    func planSnapshot(_ proposal: Proposal? = nil) -> PlanSnapshot { snapshot(state, proposal, rulesNow: nil) }

    /// DR2, the start of this run's check-in: progress as the run began, without the run itself.
    func planSnapshot(before run: SessionRecord) -> PlanSnapshot {
        state.isTooLate(run.id) ? planSnapshot() : snapshot(state.before(run.id), nil, rulesNow: run.startedAt)
    }

    private func snapshot(_ state: PlanState, _ proposal: Proposal?, rulesNow: Date?) -> PlanSnapshot {
        let notes = (try? container.mainContext.fetch(FetchDescriptor<CoachNote>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        return PlanSnapshot(takenAt: .now, rulesNow: rulesNow, state: state, proposal: proposal, info: planInfo,
                            dismissedSuggestion: storedPlan.dismissedSuggestion, notes: notes.map(ReportNote.init))
    }

    var reportSettings: ReportSettings {
        var settings = ReportSettings()
        let watch = Connectivity.shared.watchReport
        settings.phoneApp = Connectivity.ownVersion
        settings.watchApp = watch.version
        settings.syncProtocol = SyncProtocol.current
        settings.planVersion = ProgressionPlan.version
        settings.age = zones.map { 220 - $0.maxHeartRate }
        settings.timeZone = TimeZone.current.identifier
        settings.phoneModel = DeviceInfo.current.model
        settings.phoneOS = DeviceInfo.current.os
        settings.watchModel = watch.device?.model
        settings.watchOS = watch.device?.os
        settings.appSettings = reports.appSettings
        return settings
    }
}
