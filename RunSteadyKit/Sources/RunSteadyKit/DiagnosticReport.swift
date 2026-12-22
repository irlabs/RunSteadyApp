import Foundation

/// One check-in as a replayable case (Phase DR): what the runner stood at, what they ran, the whole Q&A, what the
/// rules proposed and what the runner chose. With the full sessions, check-ins and chats of the weeks before, so
/// the rules (also changed ones that look further back) can be run again on it (`ReportReplay` in the tests).
///
/// Decoding tolerates missing keys: only the run itself is required. A new field is optional or has a default; bump
/// `currentSchema` when the meaning of an existing one changes.
public struct DiagnosticReport: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    /// How much history a report holds.
    public static let historyDays = 28
    /// How long the phone keeps a report, sent or not, counted from when it was final.
    public static let keepDays = 21

    public var schemaVersion: Int
    /// The random id of whoever sends it. Stamped at upload: reports made with the switch off have none.
    public var reporterID: UUID?
    /// The run's local date (yyyy-MM-dd), for the file name on the server. Stays the same when sent again.
    public var day: String
    /// When the check-in started and when the report became final.
    public var startedAt: Date?
    public var finalizedAt: Date?
    public var settings: ReportSettings
    /// The run as recorded; its `schedule` is what was planned for it.
    public var run: SessionRecord
    public var checkIn: CheckIn?
    /// What was run, placed on the plan by `ProgressionPlan.position(of:ran:)`. nil below week 1.
    public var ranPosition: Position?
    /// Just before the check-in's questions: the plan and progress without this run.
    public var before: PlanSnapshot?
    /// At the choice, before it was applied: what the rules proposed.
    public var offered: PlanSnapshot?
    /// Once the report was final.
    public var after: PlanSnapshot?
    /// All other sessions from `historyDays` before this run on, oldest first, with check-ins and chats.
    public var history: [ReportedSession]
    /// Sessions older than that, not in the report. The rules did see them, so a replay may differ when it isn't 0.
    public var olderSessions: Int
    /// The whole conversation, tapped and typed answers included.
    public var chat: [ReportMessage]
    /// The card the runner answered.
    public var proposed: ReportedCard?
    public var choice: ReportChoice?
    /// The active plan after the choice.
    public var accepted: ActivePlan?

    public var sessionID: UUID { run.id }
    /// The planned schedule.
    public var planned: Schedule { run.schedule }

    /// - Parameter sessions: every stored session; the report picks its own history from them.
    public init(run: SessionRecord, checkIn: CheckIn?, chat: [ReportMessage], sessions: [ReportedSession],
                settings: ReportSettings, before: PlanSnapshot?, startedAt: Date?, timeZone: TimeZone = .current) {
        schemaVersion = Self.currentSchema
        self.run = run
        self.checkIn = checkIn
        self.chat = chat
        self.settings = settings
        self.before = before
        self.startedAt = startedAt
        day = Self.day(run.startedAt, timeZone: timeZone)
        let runs = run.schedule.mergingClosingWalk(run.segments).filter { $0.kind == .run }.map(\.actual)
        ranPosition = ProgressionPlan.position(of: run.schedule, ran: runs)
        let others = sessions.filter { $0.record.id != run.id }.sorted { $0.record.startedAt < $1.record.startedAt }
        history = Self.window(others, before: run.startedAt)
        olderSessions = others.count - history.count
    }

    /// The sessions a report on a run at `date` holds: complete from `historyDays` before it, later ones included
    /// (a late check-in: the rules saw those too).
    static func window(_ sessions: [ReportedSession], before date: Date) -> [ReportedSession] {
        let start = date.addingTimeInterval(-Double(historyDays) * 86_400)
        return sessions.filter { $0.record.startedAt >= start }
    }

    static func day(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// History and this run, as the rules saw them at the choice.
    public var allSessions: [ReportedSession] {
        (history + [ReportedSession(record: run, checkIn: checkIn, chat: chat)])
            .sorted { $0.record.startedAt < $1.record.startedAt }
    }

    /// Kept for three weeks from when it was final.
    public static func isExpired(finalizedAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(finalizedAt) >= Double(keepDays) * 86_400
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        reporterID = try c.decodeIfPresent(UUID.self, forKey: .reporterID)
        run = try c.decode(SessionRecord.self, forKey: .run)
        day = try c.decodeIfPresent(String.self, forKey: .day) ?? Self.day(run.startedAt, timeZone: .gmt)
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt)
        finalizedAt = try c.decodeIfPresent(Date.self, forKey: .finalizedAt)
        settings = try c.decodeIfPresent(ReportSettings.self, forKey: .settings) ?? ReportSettings()
        checkIn = try c.decodeIfPresent(CheckIn.self, forKey: .checkIn)
        ranPosition = try c.decodeIfPresent(Position.self, forKey: .ranPosition)
        before = try c.decodeIfPresent(PlanSnapshot.self, forKey: .before)
        offered = try c.decodeIfPresent(PlanSnapshot.self, forKey: .offered)
        after = try c.decodeIfPresent(PlanSnapshot.self, forKey: .after)
        history = try c.decodeIfPresent([ReportedSession].self, forKey: .history) ?? []
        olderSessions = try c.decodeIfPresent(Int.self, forKey: .olderSessions) ?? 0
        chat = try c.decodeIfPresent([ReportMessage].self, forKey: .chat) ?? []
        proposed = try c.decodeIfPresent(ReportedCard.self, forKey: .proposed)
        choice = try c.decodeIfPresent(ReportChoice.self, forKey: .choice)
        accepted = try c.decodeIfPresent(ActivePlan.self, forKey: .accepted)
    }
}

/// How the next session was settled.
public enum ReportChoice: String, Codable, Sendable {
    /// "Use this" / "Try it".
    case useThis
    /// "Keep mine" / "Stay steady" / "Ignore".
    case keepMine
    /// Nothing to choose: OK.
    case ok
    /// The runner set a schedule of their own in the editor instead.
    case ownSchedule
}

/// The card at the end of the check-in (`NextChoice`), with the plan it named.
public struct ReportedCard: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case decide, confirm }
    public var kind: Kind
    /// The rules' proposal behind the card.
    public var suggestion: Suggestion
    public var plan: ActivePlan

    public init(_ card: NextChoice, suggestion: Suggestion) {
        switch card {
        case .decide(let offered): (kind, self.suggestion, plan) = (.decide, offered, ActivePlan(offered))
        case .confirm(let confirmed): (kind, self.suggestion, plan) = (.confirm, suggestion, confirmed)
        }
    }
}

public struct ReportMessage: Codable, Hashable, Sendable {
    public enum Role: String, Codable, Sendable { case coach, runner }
    public var role: Role
    public var text: String
    /// Typed by the runner rather than tapped. nil when unknown (older chats) and for the coach.
    public var typed: Bool?
    public var at: Date?

    public init(role: Role, text: String, typed: Bool? = nil, at: Date? = nil) {
        self.role = role
        self.text = text
        self.typed = typed
        self.at = at
    }
}

/// A stored session as the app keeps it: record, check-in, chat.
public struct ReportedSession: Codable, Hashable, Sendable {
    public var record: SessionRecord
    public var checkIn: CheckIn?
    public var chat: [ReportMessage]

    public init(record: SessionRecord, checkIn: CheckIn?, chat: [ReportMessage] = []) {
        self.record = record
        self.checkIn = checkIn
        self.chat = chat
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        record = try c.decode(SessionRecord.self, forKey: .record)
        checkIn = try c.decodeIfPresent(CheckIn.self, forKey: .checkIn)
        chat = try c.decodeIfPresent([ReportMessage].self, forKey: .chat) ?? []
    }
}

public struct ReportNote: Codable, Hashable, Sendable {
    public var id: UUID
    public var kind: CoachNoteKind
    public var text: String
    public var isOpen: Bool
    public var goodRuns: Int
    public var createdAt: Date
    public var lastMentionedAt: Date
    public var sessionID: UUID?

    public init(id: UUID, kind: CoachNoteKind, text: String, isOpen: Bool, goodRuns: Int, createdAt: Date,
                lastMentionedAt: Date, sessionID: UUID?) {
        self.id = id
        self.kind = kind
        self.text = text
        self.isOpen = isOpen
        self.goodRuns = goodRuns
        self.createdAt = createdAt
        self.lastMentionedAt = lastMentionedAt
        self.sessionID = sessionID
    }
}

/// The plan and the runner's progress in it at one moment, with everything the rules used, so the same call can be
/// made again. Taken then and never rebuilt later: the coach may one day change progress or plan (Phase CI).
public struct PlanSnapshot: Codable, Hashable, Sendable {
    public var takenAt: Date
    /// The `now` the rules got.
    public var rulesNow: Date
    /// The active session: what the runner is about to run.
    public var plan: ActivePlan
    /// The complete plan as it was then: every week and session (DR9). nil in reports from before that.
    public var completePlan: TrainingPlan?
    /// `ProgressionPlan.position(of:)` of the active schedule: what an own schedule counts as.
    public var planPosition: Position?
    /// What the rules said, and its session as it was in the plan then.
    public var suggestion: Suggestion
    public var next: ActivePlan
    /// Where the runner stood in the plan (`Suggestion.position`).
    public var position: Position
    /// As sent to the watch, without heart rate zones (the report only has the age).
    public var info: PlanInfo?
    public var structuralDeclinedAt: Date?
    public var dismissedSuggestion: String?
    /// Injury notes, resolved ones too.
    public var notes: [ReportNote]

    /// Runs the rules on `sessions`.
    public init(takenAt: Date, rulesNow: Date? = nil, plan: ActivePlan, completePlan: TrainingPlan,
                sessions: [ReportedSession], info: PlanInfo? = nil,
                structuralDeclinedAt: Date? = nil, dismissedSuggestion: String? = nil, notes: [ReportNote]) {
        self.takenAt = takenAt
        self.rulesNow = rulesNow ?? takenAt
        self.plan = plan
        self.completePlan = completePlan
        planPosition = ProgressionPlan.position(of: plan.schedule)
        self.info = info
        self.info?.zones = nil
        self.structuralDeclinedAt = structuralDeclinedAt
        self.dismissedSuggestion = dismissedSuggestion
        self.notes = notes.filter { $0.kind == .injury }
        suggestion = Self.rules(sessions, now: self.rulesNow, structuralDeclinedAt: structuralDeclinedAt,
                                hasOpenInjury: self.notes.contains(where: \.isOpen))
        next = ActivePlan(suggestion)
        let stands = suggestion.position
        position = Position(stage: stands.stageIndex, slot: stands.sessionInStage)
    }

    public var hasOpenInjury: Bool { notes.contains { $0.kind == .injury && $0.isOpen } }

    /// The rules on these sessions with this snapshot's inputs.
    public func replay(_ sessions: [ReportedSession]) -> Suggestion {
        Self.rules(sessions, now: rulesNow, structuralDeclinedAt: structuralDeclinedAt, hasOpenInjury: hasOpenInjury)
    }

    private static func rules(_ sessions: [ReportedSession], now: Date, structuralDeclinedAt: Date?,
                              hasOpenInjury: Bool) -> Suggestion {
        ProgressionRules.suggestion(history: sessions.map { SessionOutcome($0.record, checkIn: $0.checkIn) }, now: now,
                                    structuralDeclinedAt: structuralDeclinedAt, hasOpenInjury: hasOpenInjury)
    }
}

/// Everything that was set when the report was made. All optional: a missing one was unknown.
public struct ReportSettings: Codable, Hashable, Sendable {
    public var phoneApp: AppVersion?
    /// What the watch last reported.
    public var watchApp: AppVersion?
    public var syncProtocol: Int?
    public var planVersion: Int?
    /// The coach: a model id, or "scripted".
    public var coach: String?
    public var promptVersion: Int?
    /// The runner's own schedule, when that was the active plan.
    public var manualSchedule: Schedule?
    public var dismissedSuggestion: String?
    public var structuralDeclinedAt: Date?
    /// Behind the heart rate zones: the age only, never the date of birth.
    public var age: Int?
    public var timeZone: String?
    /// Hardware and system, e.g. "iPhone17,1" and "iOS 18.3.1".
    public var phoneModel: String?
    public var phoneOS: String?
    public var watchModel: String?
    public var watchOS: String?
    public var appSettings: AppSettings?

    public init() {}
}

/// The runner's "Report a problem to the developer" with a run (DR6). Stored next to the report, never in it.
public struct ReportFeedback: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var reporterID: UUID?
    public var sessionID: UUID
    public var createdAt: Date
    public var text: String

    public init(sessionID: UUID, createdAt: Date, text: String) {
        schemaVersion = DiagnosticReport.currentSchema
        self.sessionID = sessionID
        self.createdAt = createdAt
        self.text = text
    }
}
