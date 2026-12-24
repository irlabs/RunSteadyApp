import Foundation
import RunSteadyKit
import SwiftData

/// A finished session. The full record is kept as JSON so the same value type
/// travels unchanged between watch, phone and the rule layer.
@Model
final class StoredSession {
    @Attribute(.unique) var id: UUID
    var startedAt: Date
    var payload: Data
    var checkInPayload: Data?
    /// The check-in conversation from the answers on (phone only, G11), so it can be reopened at its end.
    /// Optional, so stores from before it still open.
    var chatPayload: Data?
    /// Set once the check-in answers are saved (H9, H10): the next session still waits for OK / Use this /
    /// Keep mine. Holds the suggestion key at that moment. Cleared by the choice, or when the next run arrives.
    var openChoice: String?
    /// H10: the answers are saved but the coach's wrap-up hasn't arrived (closed while it loaded, or the
    /// app quit). Reopening the check-in gets it then. nil for check-ins from before this field.
    var wrapUpPending: Bool?
    /// DR2 (phone only): plan, progress and injury notes when the check-in started (`PlanSnapshot`), before this run
    /// counted. Set once, never made again. Optional, so older stores still open.
    var beforePayload: Data?
    /// PX3 (phone only): this check-in's id at the coach proxy: random, so its call log can't be matched with the
    /// diagnostics reports, which have the session's id. Never in a report. Optional, so older stores still open.
    var coachCheckInID: UUID?
    /// PX7 (phone only): what the coach's last answer in this check-in was made with, for the reports. nil: no AI.
    var coachModel: String?
    var coachVersion: Int?

    init(_ record: SessionRecord, checkIn: CheckIn? = nil) {
        id = record.id
        startedAt = record.startedAt
        payload = (try? JSONEncoder().encode(record)) ?? Data()
        checkInPayload = checkIn.flatMap { try? JSONEncoder().encode($0) }
    }

    var record: SessionRecord? {
        try? JSONDecoder().decode(SessionRecord.self, from: payload)
    }

    var checkIn: CheckIn? {
        get { checkInPayload.flatMap { try? JSONDecoder().decode(CheckIn.self, from: $0) } }
        set { checkInPayload = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    var before: PlanSnapshot? {
        get { beforePayload.flatMap { try? JSONDecoder().decode(PlanSnapshot.self, from: $0) } }
        set { beforePayload = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }
}

/// DR3 (phone only): the diagnostics report of one check-in, recorded whether they are sent or not and kept three
/// weeks. `id` is the session's.
@Model
final class StoredReport {
    @Attribute(.unique) var id: UUID
    /// A `DiagnosticReport` as JSON, without the reporter id (stamped when sent).
    var payload: Data
    /// When it became final; nil while the runner still chats on after their choice.
    var finalizedAt: Date?
    var sentAt: Date?
    /// The server refused this one (4xx): kept, never sent again.
    var rejected: Bool = false
    var createdAt: Date

    init(_ report: DiagnosticReport, createdAt: Date) {
        id = report.sessionID
        payload = (try? JSONEncoder().encode(report)) ?? Data()
        self.createdAt = createdAt
    }

    var report: DiagnosticReport? {
        get { try? JSONDecoder().decode(DiagnosticReport.self, from: payload) }
        set { if let newValue, let data = try? JSONEncoder().encode(newValue) { payload = data } }
    }
}

/// DR6 (phone only): "Report a problem to the developer" with a run. Several per session allowed.
@Model
final class StoredFeedback {
    @Attribute(.unique) var id: UUID
    var sessionID: UUID
    var text: String
    var createdAt: Date
    var sentAt: Date?
    var rejected: Bool = false

    init(sessionID: UUID, text: String, createdAt: Date = .now) {
        id = UUID()
        self.sessionID = sessionID
        self.text = text
        self.createdAt = createdAt
    }
}

/// The single active plan. On the phone the saved plan state (Phase RF), which decides everything; on the watch the
/// session the phone sent.
@Model
final class StoredPlan {
    /// The session as an `ActivePlan`: what the watch got. The phone only reads it when there is no state yet.
    var payload: Data
    /// The runner's last decision, or the last change of the plan.
    var updatedAt: Date
    /// Key of a suggestion the user chose to ignore, so it is not offered again.
    var dismissedSuggestion: String?
    /// Unused since Phase RF; stays so older stores open unchanged.
    var structuralDeclinedAt: Date?
    /// Phone only: the `PlanState`. Optional, so stores from before Phase RF still open (`AppModel.migrate`).
    var statePayload: Data?

    init(_ plan: ActivePlan) {
        payload = (try? JSONEncoder().encode(plan)) ?? Data()
        updatedAt = .now
    }

    init(_ state: PlanState, updatedAt: Date = .now) {
        payload = Data()
        statePayload = try? JSONEncoder().encode(state)
        self.updatedAt = updatedAt
    }

    var state: PlanState? { statePayload.flatMap { try? JSONDecoder().decode(PlanState.self, from: $0) } }

    func save(_ state: PlanState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        statePayload = data
    }

    /// What the runner runs now. On the phone that follows from the state and the days since the last run.
    var plan: ActivePlan {
        get { state?.active(at: .now) ?? (try? JSONDecoder().decode(ActivePlan.self, from: payload)) ?? .initial }
        set {
            payload = (try? JSONEncoder().encode(newValue)) ?? Data()
            updatedAt = .now
        }
    }
}

/// Something the runner told the coach, kept so the coach can remember it.
@Model
final class CoachNote {
    @Attribute(.unique) var id: UUID
    var text: String
    var kindRaw: String
    var isOpen: Bool
    /// Injury notes: how far they are to closing (`CoachNotes.goodRuns`); a 3 or more starts over.
    /// With a default, so stores from before it still open.
    var goodRuns: Int = 0
    var createdAt: Date
    var lastMentionedAt: Date
    /// The session whose check-in produced the note.
    var sessionID: UUID?

    init(text: String, kind: CoachNoteKind, sessionID: UUID?, date: Date = .now) {
        id = UUID()
        self.text = text
        kindRaw = kind.rawValue
        isOpen = true
        createdAt = date
        lastMentionedAt = date
        self.sessionID = sessionID
    }

    var kind: CoachNoteKind {
        get { CoachNoteKind(rawValue: kindRaw) ?? .other }
        set { kindRaw = newValue.rawValue }
    }

    /// An injury note that still holds the plan: open, without the good runs that close it.
    var holdsThePlan: Bool { kind == .injury && isOpen && !CoachNotes.isOver(goodRuns: goodRuns) }

    /// Short id the language model sees and refers back to.
    var shortID: String { String(id.uuidString.prefix(8)).lowercased() }
}

enum Store {
    static func container(inMemory: Bool) -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: inMemory)
        do {
            return try ModelContainer(for: StoredSession.self, StoredPlan.self, CoachNote.self, StoredReport.self,
                                      StoredFeedback.self, configurations: config)
        } catch {
            fatalError("Could not open the data store: \(error)")
        }
    }

    @MainActor
    static func storedPlan(in context: ModelContext) -> StoredPlan {
        if let existing = try? context.fetch(FetchDescriptor<StoredPlan>()).first { return existing }
        let created = StoredPlan(.initial)
        context.insert(created)
        return created
    }

    @MainActor
    static func openNotes(in context: ModelContext) -> [CoachNote] {
        let descriptor = FetchDescriptor<CoachNote>(predicate: #Predicate { $0.isOpen },
                                                    sortBy: [SortDescriptor(\.createdAt)])
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Notes resolve after about three weeks without a mention.
    @MainActor
    static func resolveStaleNotes(in context: ModelContext, now: Date = .now) {
        for note in openNotes(in: context) where CoachNotes.isStale(lastMentioned: note.lastMentionedAt, now: now) {
            note.isOpen = false
        }
        try? context.save()
    }

    /// The open injury note the complaint question names and its slider answers (T17): the last mentioned one.
    @MainActor
    static func openInjury(in context: ModelContext) -> CoachNote? {
        openNotes(in: context).filter { $0.kind == .injury }.max { $0.lastMentionedAt < $1.lastMentionedAt }
    }

    /// The check-in's complaint score answers the open injury notes: 3 or more is a mention and starts their good runs
    /// over, a 1 closes them at once, a 2 the second time in a row. Without an open note, 4 or more opens one.
    /// - Parameter late: see `apply`.
    @MainActor
    static func noteComplaint(_ score: Int, sessionID: UUID, late: Bool, in context: ModelContext, now: Date = .now) {
        let text = CoachNotes.injuryText(complaint: score)
        let open = openNotes(in: context).filter { $0.kind == .injury }
        if late || open.isEmpty {
            if let text {
                let note = CoachNote(text: text, kind: .injury, sessionID: sessionID, date: now)
                note.isOpen = !late
                context.insert(note)
            }
        } else {
            for note in open {
                note.goodRuns = CoachNotes.goodRuns(note.goodRuns, afterComplaint: score)
                if score > Complaint.goOn { note.lastMentionedAt = now }
                // The slider's own note keeps the latest score; the runner's words stay.
                if let text, CoachNotes.isSliderText(note.text) { note.text = text }
            }
        }
        try? context.save()
    }

    /// PX8: "It's over", tapped by the runner.
    @MainActor
    static func close(_ note: CoachNote, in context: ModelContext) {
        note.isOpen = false
        try? context.save()
        Diag.log("Notes", "Injury note \(note.shortID) closed by the runner")
    }

    /// Closes injury notes after enough good runs in a row. After the check-in's typed answers are read, so a
    /// mention in them lands on the note instead of opening it again as a new one.
    @MainActor
    static func closeHealedNotes(in context: ModelContext) {
        for note in openNotes(in: context) where note.kind == .injury && CoachNotes.isOver(goodRuns: note.goodRuns) {
            note.isOpen = false
            Diag.log("Notes", "Injury note \(note.shortID) closed after good runs")
        }
        try? context.save()
    }

    /// Apply what the note extractor found in a chat message, within the rules in `CoachNotes.apply`.
    /// - Parameter late: the check-in of an older run, when a newer one was checked in already. Open injury notes stay
    ///   as they are, and a new one is only kept, already closed: it says nothing about now.
    @MainActor
    static func apply(_ extraction: NoteExtraction, sessionID: UUID, late: Bool, in context: ModelContext, now: Date = .now) {
        let open = openNotes(in: context)
        let byID = Dictionary(open.map { ($0.shortID, $0) }, uniquingKeysWith: { a, _ in a })
        let changes = CoachNotes.apply(extraction, openNotes: byID.mapValues(\.kind))
        for id in changes.resolve { byID[id]?.isOpen = false }
        for id in changes.mention where !(late && byID[id]?.kind == .injury) { byID[id]?.lastMentionedAt = now }
        for new in changes.new {
            let note = CoachNote(text: new.text, kind: new.kind, sessionID: sessionID, date: now)
            if late, new.kind == .injury { note.isOpen = false }
            context.insert(note)
        }
        try? context.save()
    }

    @MainActor
    static func upsert(_ record: SessionRecord, in context: ModelContext) {
        let id = record.id
        let existing = try? context.fetch(FetchDescriptor<StoredSession>(predicate: #Predicate { $0.id == id })).first
        if existing == nil { context.insert(StoredSession(record)) }
        try? context.save()
    }
}

extension Suggestion {
    /// For the log (H13): "Week 5 · Settle (advance)", with the fallback when there is one.
    var logLabel: String {
        "\(ActivePlan(self).title) (\(decision.rawValue))" + (alternative.map { ", else \($0.title)" } ?? "")
    }
}

#if os(iOS)
extension NextChoice {
    /// Changes whenever the pinned card would show something else.
    var key: String {
        switch self {
        case .decide(let suggestion): "decide-\(suggestion.key)"
        case .confirm(let plan): "confirm-\(plan.title)"
        }
    }

    var logLabel: String {
        switch self {
        case .decide(let suggestion): "\(suggestion.logLabel), Use this / Keep mine"
        case .confirm(let plan): "\(plan.title), OK"
        }
    }
}
#endif

#if os(iOS)
extension StoredSession {
    var chat: [ChatMessage] {
        get { chatPayload.flatMap { try? JSONDecoder().decode([ChatMessage].self, from: $0) } ?? [] }
        set { chatPayload = try? JSONEncoder().encode(newValue) }
    }
}
#endif
