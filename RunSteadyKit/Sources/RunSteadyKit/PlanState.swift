import Foundation

/// A session to run, and the plan session it stands in for. The same under the free rules; a coach may later run a
/// variant of its own in a place on the plan (CI5).
public struct PlannedSession: Codable, Hashable, Sendable {
    public var place: Position
    public var schedule: Schedule

    public init(place: Position, schedule: Schedule) {
        self.place = place
        self.schedule = schedule
    }

    public var plan: ActivePlan { ActivePlan(schedule: schedule, stageIndex: place.stage, sessionInStage: place.slot) }
}

/// A run without its check-in. It holds the plan: that session stays until the runner checks in.
public struct WaitingRun: Codable, Hashable, Sendable {
    public var id: UUID
    public var start: Date
    /// The run before it, of any kind (rest, and the length of a break).
    public var previous: Date?
    /// What it ran; for an own run, what the plan had then.
    public var session: PlannedSession
    /// Ran with the runner's own schedule.
    public var isOwn: Bool
}

/// Where the runner stands, saved (Phase RF): one step per check-in, never rebuilt from history. It holds the plan
/// itself, the position in it, the counts and the runner's choices.
///
/// Days without a run aren't written into it: `next(at:)` works those out from the last run, so opening the app
/// changes nothing. The steps are in `FreeRules.swift`.
public struct PlanState: Codable, Hashable, Sendable {
    /// The complete plan this runner follows.
    public var plan: TrainingPlan
    /// The plan's next session, before days off are counted.
    public var next: PlannedSession
    /// Why.
    public var decision: Decision
    public var reason: String
    /// The latest check-in moved the plan on, so 6 days off repeat the session before `next`.
    public var moved: Bool
    /// `next` is an optional Easy: the start of the step run it follows (its 3 days count from there).
    public var easyFrom: Date?
    /// After the Easy: this step again, instead of the next week.
    public var retry: Position?
    /// Runs in a row under two thirds of the session, and as much as next week's step.
    public var back: Int
    public var ahead: Int
    /// Start of the last run, of any kind, checked in or not.
    public var lastRun: Date?
    /// Start of the last run that was checked in. An older run's check-in no longer counts.
    public var judgedUpTo: Date?
    /// Runs without a check-in, oldest first.
    public var waiting: [WaitingRun]
    /// The runner's choice to run something else than `next`: their own schedule, or "Keep mine".
    public var kept: ActivePlan?

    /// A runner at the start of `plan`.
    public init(plan: TrainingPlan = .standard) {
        self.init(plan: plan, at: Position(stage: 0, slot: 1), decision: .start,
                  reason: "Start easy: short runs with generous walk breaks.")
    }

    /// Standing at `place` (demos, tests, the first state after the update).
    public init(plan: TrainingPlan = .standard, at place: Position, decision: Decision = .proceed, reason: String = "",
                moved: Bool = true, lastRun: Date? = nil) {
        self.plan = plan
        next = PlannedSession(place: place, schedule: plan.session(place).schedule)
        self.decision = decision
        self.reason = reason
        self.moved = moved
        (back, ahead, waiting) = (0, 0, [])
        self.lastRun = lastRun
        judgedUpTo = lastRun
    }

    /// Missing keys get a default, so a state saved by an older build still reads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        plan = try c.decodeIfPresent(TrainingPlan.self, forKey: .plan) ?? .standard
        next = try c.decode(PlannedSession.self, forKey: .next)
        decision = try c.decodeIfPresent(Decision.self, forKey: .decision) ?? .proceed
        reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
        moved = try c.decodeIfPresent(Bool.self, forKey: .moved) ?? true
        easyFrom = try c.decodeIfPresent(Date.self, forKey: .easyFrom)
        retry = try c.decodeIfPresent(Position.self, forKey: .retry)
        back = try c.decodeIfPresent(Int.self, forKey: .back) ?? 0
        ahead = try c.decodeIfPresent(Int.self, forKey: .ahead) ?? 0
        lastRun = try c.decodeIfPresent(Date.self, forKey: .lastRun)
        judgedUpTo = try c.decodeIfPresent(Date.self, forKey: .judgedUpTo)
        waiting = try c.decodeIfPresent([WaitingRun].self, forKey: .waiting) ?? []
        kept = try c.decodeIfPresent(ActivePlan.self, forKey: .kept)
    }

    func planned(_ place: Position) -> PlannedSession { PlannedSession(place: place, schedule: plan.session(place).schedule) }

    // MARK: What's next

    /// The plan's next session at `now`, whatever the runner keeps instead: a run without a check-in holds it, the
    /// optional Easy drops after its days, and days off go back.
    public func next(at now: Date) -> Suggestion {
        let days = GapRule.days(since: lastRun, now: now)
        if let run = waiting.last {
            return weeksBack(from: run.session.place, days: days)
                ?? suggest(run.session, .awaitingCheckIn, "Check in on your last run to move on. Until then the same session stays.")
        }
        guard lastRun != nil else { return suggest(next, decision, reason) }
        var (session, decision, reason, moved) = (next, decision, reason, moved)
        var optional: OptionalEasy?
        if let easy = easyWindow {
            if easy.drops(now: now) {
                (session, decision, reason, moved) = (planned(afterEasy), .easySkipped, easy.reason, true)
            } else {
                optional = easy
            }
        }
        if let back = weeksBack(from: session.place, days: days) { return back }
        if days >= GapRule.repeatAfterDays, moved, let previous = plan.previous(session.place) {
            return suggest(planned(previous), .repeatAfterGap,
                           "It's been \(GapRule.describe(days: days)), so repeat the last session before moving on.")
        }
        return suggest(session, decision, reason, optional)
    }

    /// What the runner runs at `now`: what they keep (their own schedule always wins), else the plan's next session.
    public func active(at now: Date) -> ActivePlan {
        guard let kept, kept.isManual || waiting.isEmpty else { return ActivePlan(next(at: now)) }
        return keptAfterBreak(at: now).map(ActivePlan.init) ?? kept
    }

    /// The session a break of 6 days or more led to, and why ("Welcome back"). nil without a break, and with the
    /// runner's own schedule, which stays.
    public func afterBreak(at now: Date) -> Suggestion? {
        if kept?.isManual == true { return nil }
        if kept != nil, waiting.isEmpty { return keptAfterBreak(at: now) }
        let next = next(at: now)
        return next.decision.isAfterGap ? next : nil
    }

    private func keptAfterBreak(at now: Date) -> Suggestion? {
        guard let stage = kept?.stageIndex, let slot = kept?.sessionInStage else { return nil }
        return weeksBack(from: Position(stage: stage, slot: slot), days: GapRule.days(since: lastRun, now: now))
    }

    /// From 12 days off: one week back per 12 days, to that week's first session, never before week 1.
    private func weeksBack(from place: Position, days: Int) -> Suggestion? {
        let weeks = GapRule.weeksBack(days: days)
        guard weeks > 0 else { return nil }
        let target = plan.first(place.stage - weeks)
        return suggest(planned(target), .stepBackAfterGap, "It's been \(GapRule.describe(days: days)), so the plan steps "
            + "back to week \(target.stage + 1). That rebuilds safely, and you'll be back where you were soon.")
    }

    private func suggest(_ session: PlannedSession, _ decision: Decision, _ reason: String,
                         _ optional: OptionalEasy? = nil) -> Suggestion {
        var result = Suggestion(session.place, decision: decision, reason: reason, optionalEasy: optional)
        if session.schedule != result.schedule { result.sessionToRun = session.schedule }
        return result
    }

    private var afterEasy: Position { retry ?? plan.afterEasy(next.place.stage) }

    /// T3: until when the Easy is on offer, and what follows.
    private var easyWindow: OptionalEasy? {
        easyFrom.map { OptionalEasy(until: DayCount.within(OptionalEasy.days, after: $0), next: planned(afterEasy).plan) }
    }

    // MARK: For the watch

    /// What the watch gets (RF5): the session to run now, and what days off change about it. It doesn't depend on
    /// when it's made, so the phone can send it again without the watch seeing another plan.
    public var forWatch: (plan: ActivePlan, optionalEasy: OptionalEasy?, table: [PlanTableEntry]) {
        guard let lastRun else { return (active(at: .distantPast), nil, []) }
        let plan = active(at: lastRun)
        guard !plan.isManual else { return (plan, nil, []) }
        var table: [PlanTableEntry] = []
        for days in [GapRule.repeatAfterDays] + (1...self.plan.weeks.count).map({ $0 * GapRule.daysPerWeekBack }) {
            let from = DayCount.passed(days, after: lastRun)
            let then = active(at: from)
            // The Easy's own end isn't a break: the watch gets that with the Easy.
            guard then != (table.last?.plan ?? plan), kept != nil || next(at: from).decision.isAfterGap else { continue }
            table.append(PlanTableEntry(days: days, from: from, plan: then))
        }
        return (plan, kept == nil && waiting.isEmpty ? easyWindow : nil, table)
    }
}

/// One line of the watch's table: from `days` days after the last run, this session.
public struct PlanTableEntry: Codable, Hashable, Sendable {
    public var days: Int
    public var from: Date
    public var plan: ActivePlan

    public init(days: Int, from: Date, plan: ActivePlan) {
        self.days = days
        self.from = from
        self.plan = plan
    }
}
