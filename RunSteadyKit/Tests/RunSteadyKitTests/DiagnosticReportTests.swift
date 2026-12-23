import Foundation
import Testing
@testable import RunSteadyKit

private let day: TimeInterval = 86_400
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// A run of the plan, as planned unless `rounds` says otherwise.
private func session(_ days: Double, _ stage: Int, _ slot: Int, rounds: Int? = nil, complaint: Int? = 1) -> ReportedSession {
    let date = t0.addingTimeInterval(days * day)
    let schedule = ProgressionPlan.session(stage: stage, slot: slot).schedule
    var segments = [SegmentRecord(kind: .warmUp, round: 0, target: 300, actual: 300)]
    for planned in schedule.intervalSegments where planned.round <= rounds ?? .max {
        segments.append(SegmentRecord(kind: planned.kind, round: planned.round, target: planned.target, actual: planned.target))
    }
    segments.append(SegmentRecord(kind: .coolDown, round: 0, target: 300, actual: 300))
    let record = SessionRecord(startedAt: date, schedule: schedule, stageIndex: stage, sessionInStage: slot,
                               segments: segments, distanceMeters: 3000, averageHeartRate: 130)
    let checkIn = complaint.map { CheckIn(feeling: .okay, comfortable: true, complaint: $0, date: date.addingTimeInterval(3000)) }
    return ReportedSession(record: record, checkIn: checkIn, chat: [ReportMessage(role: .coach, text: "Run \(days)")])
}

private func note(open: Bool, at days: Double = 0) -> ReportNote {
    let date = t0.addingTimeInterval(days * day)
    return ReportNote(id: UUID(), kind: .injury, text: "Shin", isOpen: open, goodRuns: 0, createdAt: date,
                      lastMentionedAt: date, sessionID: nil)
}

/// A report the way the app makes one: `run` last, the rules' proposal taken with "Use this".
private func makeReport(_ history: [ReportedSession], run: ReportedSession, noteAfter: Bool = false,
                        choice: ReportChoice? = nil) -> DiagnosticReport {
    let start = run.record.startedAt
    let choiceAt = start.addingTimeInterval(3600)
    // Standing at the run's session, after the last run before it.
    var state = PlanState(at: Position(stage: run.record.stageIndex!, slot: run.record.sessionInStage!),
                          lastRun: history.map(\.record.startedAt).filter { $0 < start }.max())
    state.ran(run.record)
    let before = PlanSnapshot(takenAt: start.addingTimeInterval(2400), rulesNow: start, state: state.before(run.record.id), notes: [])
    let notes = noteAfter ? [note(open: true)] : []
    let proposal = state.checkIn(run.record, run.checkIn!, openInjury: noteAfter)
    let offered = PlanSnapshot(takenAt: choiceAt, state: state, proposal: proposal, notes: notes)
    var report = DiagnosticReport(run: run.record, checkIn: run.checkIn, chat: run.chat, sessions: history + [run],
                                  settings: ReportSettings(), before: before, startedAt: start.addingTimeInterval(2400))
    report.offered = offered
    report.proposed = ReportedCard(.after(offered.suggestion, plan: offered.plan, hasOpenInjury: offered.hasOpenInjury),
                                   suggestion: offered.suggestion)
    report.trace = proposal.trace(at: choiceAt)
    report.choice = choice ?? (report.proposed?.kind == .confirm ? .ok : .useThis)
    let chosen = proposal.choosing(report.choice == .keepMine ? .keep : report.choice == .ok ? .ok(report.proposed!.plan) : .use, at: choiceAt)
    report.accepted = chosen.active(at: choiceAt)
    report.after = PlanSnapshot(takenAt: choiceAt.addingTimeInterval(5), state: chosen, notes: notes)
    report.finalizedAt = choiceAt.addingTimeInterval(5)
    return report
}

@Suite struct DiagnosticReportTests {
    private let history = [session(0, 0, 3), session(2, 1, 1), session(4, 1, 2), session(6, 1, 3)]

    @Test func aFullReportSurvivesTheRoundTrip() throws {
        var report = makeReport(history, run: session(8, 2, 1), noteAfter: true)
        report.reporterID = UUID()
        report.settings.phoneApp = AppVersion(version: "1.0", build: "261221.1")
        report.settings.coach = "scripted"
        report.settings.appSettings = AppSettings(diagnosticsReports: true)
        report.after?.dismissedSuggestion = "2-2-proceed"
        let decoded = try JSONDecoder().decode(DiagnosticReport.self, from: JSONEncoder().encode(report))
        #expect(decoded == report)
        #expect(decoded.history.map(\.record.id) == history.map(\.record.id))
    }

    /// DR9: the whole plan, not just the step the runner is at.
    @Test func everySnapshotHoldsTheCompletePlan() throws {
        let report = makeReport(history, run: session(8, 2, 1))
        let decoded = try JSONDecoder().decode(DiagnosticReport.self, from: JSONEncoder().encode(report))
        for snapshot in [decoded.before, decoded.offered, decoded.after] {
            let plan = try #require(snapshot?.completePlan)
            #expect(plan.version == ProgressionPlan.version)
            #expect(plan.weeks == ProgressionPlan.weeks)
            #expect(plan.weeks.flatMap(\.sessions).count == 30)
            #expect(plan.weeks.last?.sessions.last?.role == .goal)
        }
    }

    /// Phase CI: a plan the chat changed (a longer warm-up, two weeks fewer) shows between before and after.
    @Test func aPlanChangedInTheChatShows() throws {
        var report = makeReport(history, run: session(8, 2, 1))
        var changed = TrainingPlan.standard
        changed.weeks = changed.weeks.dropLast(2).map { week in
            Stage(week: week.week, focus: week.focus, sessions: week.sessions.map { session in
                var schedule = session.schedule
                schedule.warmUp += 300
                return PlanSession(role: session.role, schedule: schedule)
            })
        }
        report.after?.completePlan = changed
        let decoded = try JSONDecoder().decode(DiagnosticReport.self, from: JSONEncoder().encode(report))
        #expect(decoded.before?.completePlan == .standard)
        #expect(decoded.after?.completePlan == changed)
        #expect(ReportReplay(decoded).differences.map(\.what) == ["after: complete plan"])
    }

    @Test func aReportFromBeforeTheCompletePlanDecodes() throws {
        let report = makeReport(history, run: session(8, 2, 1))
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any])
        for key in ["before", "offered", "after"] {
            var snapshot = try #require(json[key] as? [String: Any])
            snapshot["completePlan"] = nil
            snapshot["state"] = nil
            json[key] = snapshot
        }
        let decoded = try JSONDecoder().decode(DiagnosticReport.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.before?.completePlan == nil && decoded.after?.position == report.after?.position)
        #expect(decoded.after?.fullState == nil)
        #expect(ReportReplay(decoded).differences.isEmpty)
    }

    /// An offer carries its fallback, which "Stay steady" applies.
    @Test func anOffersFallbackSurvives() throws {
        var offer = Suggestion(stageIndex: 2, sessionInStage: 2, decision: .advanceEarly, reason: "Early")
        offer.fallback = Suggestion(stageIndex: 1, sessionInStage: 3, decision: .proceed, reason: "Easy",
                                    optionalEasy: OptionalEasy(until: t0, next: .initial))
        #expect(try JSONDecoder().decode(Suggestion.self, from: JSONEncoder().encode(offer)) == offer)
    }

    @Test func anOlderReportWithMissingFieldsDecodes() throws {
        let run = session(8, 2, 1).record
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(run)) as? [String: Any])
        let data = try JSONSerialization.data(withJSONObject: ["run": json, "settings": ["coach": "scripted"], "fromTheFuture": 1])
        let report = try JSONDecoder().decode(DiagnosticReport.self, from: data)
        #expect(report.schemaVersion == 1)
        #expect(report.sessionID == run.id)
        #expect(report.settings.coach == "scripted")
        #expect(report.settings.appSettings == nil)
        #expect(report.history.isEmpty && report.chat.isEmpty && report.before == nil && report.choice == nil)
    }

    @Test func missingSettingsKeysAreTheDefaults() throws {
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)) == AppSettings())
        #expect(!AppSettings().diagnosticsReports)
    }

    @Test func historyIsTheWholeFourWeeksBeforeTheRun() {
        let run = session(40, 3, 1)
        // One just outside, one right on the edge, one without a check-in, one after the run (a late check-in).
        let all = [session(11.9, 0, 1), session(12, 0, 2), session(20, 1, 1, complaint: nil), session(38, 2, 3), session(42, 3, 2), run]
        let report = DiagnosticReport(run: run.record, checkIn: run.checkIn, chat: run.chat, sessions: all.shuffled(),
                                      settings: ReportSettings(), before: nil, startedAt: nil)
        #expect(report.history.map(\.record.id) == all[1...4].map(\.record.id))
        #expect(report.history == Array(all[1...4])) // records, check-ins and chats unchanged
        #expect(report.olderSessions == 1)
        #expect(report.allSessions.map(\.record.id) == [all[1], all[2], all[3], run, all[4]].map(\.record.id))
    }

    @Test func theDayIsTheRunnersOwn() throws {
        let late = ISO8601DateFormatter().date(from: "2026-12-16T23:30:00Z")
        #expect(DiagnosticReport.day(try #require(late), timeZone: try #require(TimeZone(identifier: "Europe/Amsterdam"))) == "2026-12-17")
    }

    @Test func reportsAreKeptThreeWeeks() {
        #expect(!DiagnosticReport.isExpired(finalizedAt: t0, now: t0.addingTimeInterval(20.9 * day)))
        #expect(DiagnosticReport.isExpired(finalizedAt: t0, now: t0.addingTimeInterval(21 * day)))
    }

    /// The date of birth's proxy (the zones) stays off the server, and only injury notes go along.
    @Test func aSnapshotLeavesOutZonesAndOtherNotes() {
        var life = note(open: true)
        life.kind = .life
        let snapshot = PlanSnapshot(takenAt: t0, state: PlanState(),
                                    info: PlanInfo(PlanState(), decidedAt: t0, zones: HeartRateZones(age: 50)), notes: [life])
        #expect(snapshot.info != nil && snapshot.info?.zones == nil)
        #expect(snapshot.notes.isEmpty && !snapshot.hasOpenInjury)
    }
}

@Suite struct ReportReplayTests {
    private let history = [session(0, 0, 3), session(2, 1, 1), session(4, 1, 2), session(6, 1, 3)]

    @Test(arguments: [
        session(8, 2, 1), session(8, 2, 1, rounds: 2), session(8, 2, 1, complaint: 3), session(8, 2, 1, complaint: 5),
        session(8, 2, 1, complaint: 8), session(8, 2, 2), session(8, 5, 2), session(8, 9, 3), session(20, 2, 1),
    ])
    func theSameRulesGiveTheSameResult(run: ReportedSession) throws {
        for choice in [nil, ReportChoice.keepMine] {
            let report = makeReport(history, run: run, noteAfter: (run.checkIn?.complaintScore ?? 1) >= 4, choice: choice)
            // Also after the trip to the server and back: dates decide the optional Easy.
            let replay = ReportReplay(try JSONDecoder().decode(DiagnosticReport.self, from: JSONEncoder().encode(report)))
            #expect(replay.differences.isEmpty, "\(replay.text)")
            #expect(replay.checks.count == 20)
        }
    }

    @Test func aChangedRuleShows() {
        var report = makeReport(history, run: session(8, 2, 1))
        report.after?.suggestion.decision = .stepBack
        #expect(ReportReplay(report).differences.map(\.what) == ["after: rules"])
        report.accepted = .initial
        report.trace?.rule = .short
        #expect(ReportReplay(report).differences.map(\.what) == ["rule", "accepted plan", "after: rules"])
    }

    @Test func aStepBackMovesTheProgressBack() {
        let report = makeReport(history, run: session(8, 2, 3, complaint: 5), noteAfter: true)
        #expect(report.before?.position == Position(stage: 2, slot: 3))
        #expect(report.after?.position == Position(stage: 1, slot: 3))
        #expect(report.after?.hasOpenInjury == true)
        #expect(report.choice == .useThis)
        #expect(report.trace?.rule == .complaint && report.trace?.facts?.complaint == 5)
    }

    /// DR11: position, counts and the runner's choice, without a second copy of the plan.
    @Test func theSavedStateIsInTheReport() throws {
        let report = makeReport(history, run: session(8, 2, 2), choice: .keepMine)
        let decoded = try JSONDecoder().decode(DiagnosticReport.self, from: JSONEncoder().encode(report))
        #expect(decoded.after?.state?.easyFrom == report.run.startedAt && decoded.after?.state?.kept != nil)
        #expect(decoded.after?.state?.plan.weeks.isEmpty == true)
        #expect(decoded.after?.fullState?.plan == .standard)
    }
}

/// Replays real reports: only with REPORTS_DIR set (see `ReportReplay`).
@Suite struct ReportReplayFiles {
    static let directory = ProcessInfo.processInfo.environment["REPORTS_DIR"]

    @Test(.enabled(if: directory != nil)) func everyPulledReport() throws {
        let root = URL(fileURLWithPath: try #require(Self.directory))
        let files = (FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)?.allObjects as? [URL] ?? [])
            .filter { $0.pathExtension == "json" && $0.deletingLastPathComponent().lastPathComponent != "feedback" }
            .sorted { $0.path < $1.path }
        #expect(!files.isEmpty, "no reports in \(root.path)")
        for file in files {
            let replay = ReportReplay(try JSONDecoder().decode(DiagnosticReport.self, from: Data(contentsOf: file)))
            print(replay.text)
            #expect(replay.differences.isEmpty, "\(replay.text)")
        }
    }
}

@Suite struct ReportUploadTests {
    @Test func verdicts() {
        #expect(UploadVerdict(status: 200) == .sent)
        #expect(UploadVerdict(status: 204) == .sent)
        #expect([400, 413, 422].allSatisfy { UploadVerdict(status: $0) == .reject })
        // Not about this one report: keep it for later.
        #expect([nil, 401, 404, 429, 500, 503, 504].allSatisfy { UploadVerdict(status: $0) == .stop })
    }

    @Test func crcOfTheCheckString() {
        #expect(Gzip.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
    }

    @Test func gzipHasHeaderAndTrailer() throws {
        let data = Data(String(repeating: "steady ", count: 500).utf8)
        let zipped = try Gzip.compress(data)
        #expect(zipped.prefix(3) == Data([0x1F, 0x8B, 8]))
        #expect(zipped.count < data.count / 10)
        #expect(zipped.suffix(4) == Data([0xAC, 0x0D, 0, 0])) // 3500, little endian
        let raw = zipped.dropFirst(10).dropLast(8)
        #expect(try (Data(raw) as NSData).decompressed(using: .zlib) as Data == data)
    }

    @Test func theEnvelopeCarriesIdsInLowercaseAndTheStampedReport() throws {
        let reporter = UUID()
        let report = makeReport([], run: session(0, 0, 1))
        let envelope = try ReportEnvelope(report, reporterID: reporter)
        #expect(envelope.reporterID == reporter.uuidString.lowercased())
        #expect(envelope.sessionID == report.sessionID.uuidString.lowercased())
        #expect(envelope.day == report.day && envelope.createdAt == nil)
        let json = try (Data(envelope.gzip.dropFirst(10).dropLast(8)) as NSData).decompressed(using: .zlib) as Data
        #expect(try JSONDecoder().decode(DiagnosticReport.self, from: json).reporterID == reporter)
    }

    @Test func feedbackIsStampedInUTC() throws {
        let feedback = ReportFeedback(sessionID: UUID(), createdAt: t0, text: "Odd step back")
        #expect(try ReportEnvelope(feedback, reporterID: UUID()).createdAt == "20270115T080000Z")
    }
}
