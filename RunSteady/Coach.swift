import Foundation
import RunSteadyKit

struct ChatMessage: Identifiable, Hashable, Codable {
    enum Role: String, Codable { case coach, user }
    var id = UUID()
    let role: Role
    var text: String
    /// Typed rather than tapped, and when (for the diagnostics reports). nil in chats from before them.
    var typed: Bool?
    var at: Date? = .now
}

/// An open coach note as the coach sees it.
struct NoteBrief: Hashable {
    let id: String
    let kind: CoachNoteKind
    let text: String
    let ageDays: Int
}

/// Everything the coach may talk about. The suggestion is already decided by the rule layer.
struct CoachContext {
    let record: SessionRecord
    let checkIn: CheckIn
    var suggestion: Suggestion
    /// What the pinned card offers (J3): Steady names this session and no other.
    var card: NextChoice
    /// The active plan when the context was made ("Keep mine" keeps it).
    var plan: ActivePlan
    /// An open injury note: counts as pain for the coach (no schedule-editor tip, J3).
    var hasOpenInjury = false
    /// Soreness or pain reported in this check-in, tapped or typed (J4).
    var sore = false
    /// Hours since the previous run, runs this week, extra rounds (J4), computed by code.
    var recovery: RecoveryFacts
    /// Today's notable differences from the schedule; reasons are on `checkIn.reasons`.
    var deviations: [Deviation] = []
    var notes: [NoteBrief] = []
    /// Code-written summary of recent runs (`RunSummary.recent`).
    var recentRuns = ""
    /// Answer to "One-off or keep it easier?" after an easier manual run.
    var keepEasier: Bool?
    /// T10: whether the runner took the optional Easy before this run (a run starting a week), or skipped it.
    var easyTaken: Bool?
}

/// Everyone's coach is one of these: the proxy (`ProxyCoach`), or a stand-in (`DemoCoach`). It only talks, explains and
/// reads notes; it never decides a schedule.
protocol Coach: Sendable {
    /// Asked when the check-in opens: whether there will be answers, and so whether to show text fields.
    func status() async -> CoachAvailability
    /// Throws `CoachUnavailable`.
    func ask(_ call: CoachCall) async throws -> CoachAnswer
}

/// What the app says itself, by rule: the wrap-up without AI (PX8), and the coach's when it fails.
enum CoachText {
    static func wrapUp(_ context: CoachContext) -> String {
        let opening: String
        let complaints = context.checkIn.complaintScore
        if complaints >= 4 {
            opening = "Thanks for being honest about the complaints. That matters more than any plan."
        } else if complaints == 3 {
            opening = "Noted: a little something. Easy does it."
        } else if let test = TestResult(context.record, checkIn: context.checkIn) {
            opening = test.passed ? "You ran it without stopping. That's a real milestone." : "Not yet, and that's fine. It's a big step."
        } else {
            opening = context.checkIn.feeling == .tough ? "Tough ones count too. Well done for getting out." : "Lovely. That's all logged."
        }
        var text = "\(opening) \(context.suggestion.reason)"
        // J4: soreness after a short recovery, linked by code.
        if context.sore, let cause = context.recovery.cause {
            text += " That soreness likely comes from \(cause): tendons need about two days to recover. "
                + "Not a diagnosis; if it lasts or turns sharp, see a professional."
        }
        return text + " " + nextUp(context.card) + " Take a rest day first."
    }

    /// J3: the session the card shows.
    static func nextUp(_ card: NextChoice) -> String {
        switch card {
        case .confirm(let plan) where plan.isManual:
            return "Next up: your own \(plan.schedule.summary)."
        case .confirm(let plan):
            return "Next up: \(plan.title), \(plan.schedule.summary)."
        case .decide(let offer):
            return "Next up: \(ActivePlan(offer).title), \(offer.schedule.summary)."
                + (offer.alternative.map { " Or keep yours: \($0.title)." } ?? "")
        }
    }
}

/// What the coach gets to know, as text (PX7). Computed by code; the instructions around it are on the server
/// (server/src/runsteady_server/coach_proxy/prompts.py), which also names the last line. A new kind of fact goes here.
enum CoachFacts {
    /// For the wrap-up and the chat.
    static func text(_ context: CoachContext) -> String {
        let record = context.record
        let check = context.checkIn
        let suggestion = context.suggestion
        // With reported pain or an open injury note (J3), never steer the runner toward overriding the easier plan.
        let editor = check.complaintScore >= 4 || context.hasOpenInjury ? "not now" : "allowed"
        return """
        Today's run: \(todaysSession(record)): \(record.schedule.summary). Rounds done: \(record.roundsDone) of \(record.schedule.rounds) planned. \
        \(todaysBlocks(record))Distance \(Format.km(meters: record.distanceMeters)) km, time \(Format.clock(record.duration)), \
        average pace \(Format.pace(secondsPerKm: record.paceSecondsPerKm)) min/km, total overrun past segment targets \
        \(Format.clock(record.totalOverrun)).
        Check-in answers: overall "\(check.feeling.title)"\(check.effort.map { " (effort \($0) of 10)" } ?? ""), comfortable pace: \
        \(check.comfortable ? "yes" : "no"), complaints (pain, stiffness, tiredness, anything that holds them back): \
        \(check.complaintScore) of 10 ("\(Complaint.label(check.complaintScore))"). \(testAnswers(context))
        \(easyFact(context))
        Decision by the rules: \(suggestion.decision.title). Reason: \(suggestion.reason)
        \(nextSessionLine(context))
        \(offer(context))\(easier(context))

        Recovery (computed by the app): \(context.recovery.prompt(sore: context.sore))

        Today's differences from the schedule, measured by the app, with the runner's tapped reasons:
        \(deviations(context))

        Recent runs (computed by the app, newest first):
        \(context.recentRuns.isEmpty ? "- none" : context.recentRuns)

        What you remember from earlier conversations (open notes, oldest first):
        \(notes(context))

        Schedule editor: \(editor)
        """
    }

    /// For the note extractor.
    static func openNotes(_ notes: [NoteBrief]) -> String {
        "Open notes:\n" + (notes.isEmpty ? "(none)"
            : notes.map { "[\($0.id)] \($0.kind.rawValue): \($0.text)" }.joined(separator: "\n"))
    }

    /// The two offers the rules can make next to the normal plan.
    private static func offer(_ context: CoachContext) -> String {
        let suggestion = context.suggestion
        guard let stay = suggestion.alternative else {
            return "No skipping ahead, week back or smaller step is on offer; don't suggest one or describe a session yourself."
        }
        let why = suggestion.decision == .skipAhead
            ? "The last two runs were as much as next week's Stretch and felt good, so the app offers to skip ahead"
            : "The last two runs ended well short of the plan, so the app offers a week back, to build up from there again"
        return why + ". It's the runner's choice: Use this (\(ActivePlan(suggestion).title)) or Keep mine (\(stay.title)). "
            + "Both are fine; don't push either way."
    }

    /// T10: "week 3 of 10, the Stretch (this week's step)", or the runner's own schedule (T14: with the plan
    /// session it ran as much as).
    private static func todaysSession(_ record: SessionRecord) -> String {
        guard let stage = record.stageIndex, let role = record.role else {
            guard let position = record.ownPosition else { return "the runner's own schedule (easier than week 1)" }
            return "the runner's own schedule, which ran as much as \(PlanFacts.describe(stage: position.stage, role: position.session.role))"
        }
        return PlanFacts.describe(stage: stage, role: role)
    }

    /// T13: the test questions, after the week-6 test or the goal run.
    private static func testAnswers(_ context: CoachContext) -> String {
        guard let role = context.record.role, role.isTest else { return "" }
        let minutes = context.record.schedule.longestRun / 60
        let result = TestResult(context.record, checkIn: context.checkIn)
        var text = role == .goal ? "Goal run, the whole \(minutes) minutes: " : "Test, \(minutes) minutes non-stop (90% is enough): "
        text += (result?.passed == true ? "passed" : "not yet") + (context.checkIn.testPassed == nil ? " (as the watch saw it)" : "")
        // The check-in's question named this figure, so the coach has to know where it came from.
        text += ". The watch counted \(Format.clock(context.record.runs.max() ?? 0)) of running"
            + (context.record.pausedInRun == true ? ", with a pause" : " without a pause")
            + "; the check-in's question told the runner so"
        if let talk = context.checkIn.talk { text += "; at the end: \(talk.title.lowercased())" }
        if let result, result.passed {
            text += ". Benchmark: \(result.summary)"
        }
        return text + "."
    }

    /// T10: whether the optional Easy before this run was taken.
    private static func easyFact(_ context: CoachContext) -> String {
        switch context.easyTaken {
        case true?: "Before this run they took the optional Easy run."
        case false?: "Before this run they left out the optional Easy run, which is fine: it's optional."
        case nil: ""
        }
    }

    /// An exercise block in today's run.
    private static func todaysBlocks(_ record: SessionRecord) -> String {
        var text = ""
        if record.exerciseSeconds > 0 {
            text += "It included free exercise (like playground strength) for \(Format.clock(record.exerciseSeconds)); "
                + "that is not running and never counts toward the plan. "
        }
        return text
    }

    /// J3: the session the pinned card shows, in the prompt, so Steady never names another one.
    private static func nextSessionLine(_ context: CoachContext) -> String {
        let suggestion = context.suggestion
        let only = "Name exactly this as the next session, never another one."
        switch context.card {
        case .confirm(let plan) where plan.isManual:
            let held = suggestion.keepsOwn(plan, hasOpenInjury: context.hasOpenInjury)
                ? " It's no harder than the plan's \(nextSession(suggestion)), which suits while something is sore, so "
                    + "the app keeps it." : ""
            let counts = ProgressionPlan.position(of: plan.schedule).map { " (about \($0.title) on the plan)" } ?? ""
            return "Next session: the runner's own schedule, \(plan.schedule.summary)\(counts).\(held) The app shows it with "
                + "an OK button. \(only)"
        case .confirm(let plan):
            let optional = context.suggestion.whenIgnored.optionalEasy != nil && ActivePlan(context.suggestion.whenIgnored) == plan
            let easy = optional ? " The Easy is optional: a run within 3 days of the Stretch is the Easy; a later run "
                + "starts the next session by itself, nothing to tap." : ""
            return "Next session: \(nextSession(plan, optional: optional)): \(plan.schedule.summary). The app shows it with an "
                + "OK button.\(easy) " + only
        case .decide(let offer):
            let keep = offer.alternative.map { "\($0.title): \($0.schedule.summary)" }
                ?? (context.plan.isManual ? "their own schedule, \(context.plan.schedule.summary)"
                    : "\(context.plan.title): \(context.plan.schedule.summary)")
            return "Next session proposed by the app: \(nextSession(offer)): \(offer.schedule.summary). The app shows "
                + "it on a card with Use this (the proposal) or Keep mine (\(keep)); it's the runner's choice. Name the "
                + "proposal as the next session, never another one, and mention that keeping their own is fine."
        }
    }

    /// T10: "week 3 of 10, the Easy (lighter, and optional): 6 × 2 min…", so Steady names what the card shows.
    private static func nextSession(_ plan: ActivePlan, optional: Bool = false) -> String {
        guard let stage = plan.stageIndex, let role = plan.role else { return "the runner's own schedule" }
        return PlanFacts.describe(stage: stage, role: role, optional: optional)
    }

    private static func nextSession(_ suggestion: Suggestion) -> String {
        nextSession(ActivePlan(suggestion), optional: suggestion.optionalEasy != nil)
    }

    private static func easier(_ context: CoachContext) -> String {
        switch context.keepEasier {
        case true?: " After this easier run of their own, the runner chose to keep it easier for now; their own schedule stays."
        case false?: " This easier run of their own was a one-off; the plan above is back on."
        case nil: ""
        }
    }

    private static func deviations(_ context: CoachContext) -> String {
        guard !context.deviations.isEmpty else { return "- none worth mentioning" }
        return context.deviations
            .map { "- " + RunSummary.describe($0, reason: context.checkIn.reasons?[$0.id]) }
            .joined(separator: "\n")
    }

    private static func notes(_ context: CoachContext) -> String {
        guard !context.notes.isEmpty else { return "- none" }
        return context.notes.map { note in
            let age = note.ageDays == 0 ? "today" : note.ageDays == 1 ? "1 day ago" : "\(note.ageDays) days ago"
            return "- \(note.kind.title.lowercased()), \(age): \(note.text)"
        }.joined(separator: "\n")
    }
}

/// Demo and UI tests: nothing leaves the phone. `-demoCoach <mode>`:
/// - `on` (default): answers in fixed texts, and reads "knee" as an injury note
/// - `failsOnce`: like `on`, but the first chat message gets no answer
/// - `offline`, `notAllowed`: no coach
/// - `limit`: like `on`, until the first chat message
/// - `server`: the real proxy (`RelayConfig.plist`), with the demo's runs
/// `-scriptedCoach YES` is `notAllowed`, also without `-demoSeed`: no AI calls.
actor DemoCoach: Coach {
    enum Mode: String { case on, failsOnce, offline, notAllowed, limit }
    private let mode: Mode
    private var asked = 0

    init(_ mode: Mode) { self.mode = mode }

    func status() async -> CoachAvailability {
        try? await Task.sleep(for: .milliseconds(300))
        return switch mode {
        case .on, .failsOnce, .limit: .available(messageChars: CoachCall.messageChars)
        case .offline: .unavailable(.unreachable)
        case .notAllowed: .unavailable(.notAllowed)
        }
    }

    func ask(_ call: CoachCall) async throws -> CoachAnswer {
        try await Task.sleep(for: .milliseconds(900))
        if case .unavailable(let reason) = await status() { throw reason }
        let said = call.messages.last?.text ?? ""
        switch call.purpose {
        case .extract:
            let knee = said.localizedCaseInsensitiveContains("knee")
            return answer(notes: NoteExtraction(newNotes: knee ? [.init(text: "Knee sore after the run", kind: .injury)] : []))
        case .wrapUp:
            return answer("Lovely that you got out there again. \(reason(call.facts))\(next(call.facts))")
        case .reply:
            asked += 1
            if mode == .failsOnce, asked == 1 { throw CoachUnavailable.modelFailed }
            if mode == .limit { throw CoachUnavailable.runnerLimit }
            // The facts sent with this message: the note it opened is in them already.
            return answer(call.facts.contains("Schedule editor: not now")
                ? "Thanks for telling me, I'll remember that. \(next(call.facts)) If it lasts or turns sharp, have it looked at."
                : "Good to hear. \(next(call.facts)) Slow and steady.")
        }
    }

    private func answer(_ text: String? = nil, notes: NoteExtraction? = nil) -> CoachAnswer {
        CoachAnswer(text: text, notes: notes, version: 0, model: "demo")
    }

    /// The rules' reason out of the facts: "Decision by the rules: …. Reason: …".
    private func reason(_ facts: String) -> String {
        guard let line = facts.split(separator: "\n").first(where: { $0.hasPrefix("Decision by the rules:") }),
              let start = line.range(of: "Reason: ") else { return "" }
        return "\(line[start.upperBound...]) "
    }

    /// The next session's name out of the facts: "Next session: week 2 of 10, the Easy (…): …".
    private func next(_ facts: String) -> String {
        guard let line = facts.split(separator: "\n").first(where: { $0.hasPrefix("Next session") }),
              let name = line.firstRange(of: /week \d+ of 10, the \w+/) else { return "The card shows what's next." }
        return "Next is \(line[name].replacing(" of 10, the", with: "'s"))."
    }
}
