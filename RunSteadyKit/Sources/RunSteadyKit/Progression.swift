import Foundation

public struct Stage: Hashable, Sendable {
    public let week: Int
    public let schedule: Schedule
    public let focus: String
}

/// Default 8-week run-walk build-up to a continuous 30 minutes (≈ 5K at an easy pace).
public enum ProgressionPlan {
    public static let sessionsPerStage = 3

    public static let fiveK: [Stage] = [
        stage(1, run: 60, walk: 120, rounds: 8, "Find an easy rhythm"),
        stage(2, run: 120, walk: 120, rounds: 6, "Equal parts run and walk"),
        stage(3, run: 180, walk: 120, rounds: 5, "Running starts to lead"),
        stage(4, run: 300, walk: 120, rounds: 4, "Five-minute runs"),
        stage(5, run: 480, walk: 120, rounds: 3, "Longer steady blocks"),
        stage(6, run: 720, walk: 60, rounds: 2, "Short walk breaks only"),
        stage(7, run: 900, walk: 60, rounds: 2, "Two long runs"),
        stage(8, run: 1800, walk: 0, rounds: 1, "30 minutes non-stop"),
    ]

    /// Which plan week a schedule matches, or nil when it is easier than week 1.
    /// Judged on total running time over the run-walk blocks and on the longest run (M4); exercise
    /// blocks never count. The run length weighs more, so the result is the midpoint of the two,
    /// rounded toward the run-length week.
    public static func level(of schedule: Schedule) -> Int? {
        let byTotal = fiveK.lastIndex { $0.schedule.totalRunSeconds <= schedule.totalRunSeconds } ?? -1
        let byBlock = fiveK.lastIndex { $0.schedule.longestRun <= schedule.longestRun } ?? -1
        let level = Int((Double(byTotal + byBlock) / 2).rounded(byBlock >= byTotal ? .up : .down))
        return level >= 0 ? level : nil
    }

    /// How many runs of a session must reach a length to count (early step-up, taste): half of them,
    /// rounded up, or 2, whichever is fewer.
    public static func blocksNeeded(rounds: Int) -> Int { min(2, (max(1, rounds) + 1) / 2) }

    /// The longer run of week `stage`'s taste: next week's run length, except week 7 → 8: 20 min.
    public static func tasteRun(of stage: Int) -> Int? {
        guard stage >= 0, stage + 1 < fiveK.count else { return nil }
        return stage == fiveK.count - 2 ? 1200 : fiveK[stage + 1].schedule.longestRun
    }

    /// A run reached halfway from this week's run length to the taste's longer one (taste offer, M8).
    public static func halfwayRun(of stage: Int) -> Int? {
        guard let taste = tasteRun(of: stage) else { return nil }
        let run = fiveK[stage].schedule.longestRun
        return run + (taste - run) / 2
    }

    /// "Taste of next week" (M8): the first half of this week's rounds (rounded up) as they are, the rest at
    /// next week's run length with walks 1 min longer. Week 7 → 8 is 15 min run / 5 min walk / 20 min run.
    /// nil in the last week.
    public static func taste(of stage: Int) -> Schedule? {
        guard let longer = tasteRun(of: stage),
              case let .runWalk(rounds, run, walk)? = fiveK[stage].schedule.blocks.first else { return nil }
        let week = fiveK[stage].schedule
        let blocks: [Block]
        if stage == fiveK.count - 2 {
            blocks = [.runWalk(rounds: 1, run: run, walk: 300), .runWalk(rounds: 1, run: longer, walk: 0)]
        } else {
            let kept = (rounds + 1) / 2
            blocks = [.runWalk(rounds: kept, run: run, walk: walk), .runWalk(rounds: rounds - kept, run: longer, walk: walk + 60)]
        }
        return Schedule(name: "Taste of week \(stage + 2)", warmUp: week.warmUp, blocks: blocks, coolDown: week.coolDown)
    }

    /// Whether `schedule` is the taste of plan week `stage`. Judged on the blocks only, so another
    /// warm-up or cool-down still counts.
    public static func isTaste(_ schedule: Schedule, stage: Int?) -> Bool {
        guard let stage, let taste = taste(of: stage) else { return false }
        return schedule.blocks == taste.blocks
    }

    private static func stage(_ week: Int, run: Int, walk: Int, rounds: Int, _ focus: String) -> Stage {
        Stage(week: week,
              schedule: Schedule(name: "Week \(week)", warmUp: 300, run: run, walk: walk, rounds: rounds, coolDown: 300),
              focus: focus)
    }
}

/// What the rule layer needs to know about a finished session.
public struct SessionOutcome: Hashable, Sendable {
    public var date: Date
    public var stageIndex: Int?
    /// Which session of its week the watch ran. Places a rerun of a lower week (H13); nil in old records.
    public var sessionInStage: Int?
    public var completedPlannedRounds: Bool
    public var checkIn: CheckIn?
    /// Notable deviations from the schedule, as found by `RunAnalysis`.
    public var deviations: Set<Deviation.Kind>
    /// The schedule that was run: places manual sessions on the plan, and tells a taste from a normal session.
    public var schedule: Schedule?
    /// Actual seconds of each planned run (exercise never counts). For the early step-up and the taste (M8).
    public var runs: [Int]

    public init(date: Date, stageIndex: Int?, sessionInStage: Int? = nil, completedPlannedRounds: Bool,
                checkIn: CheckIn?, deviations: Set<Deviation.Kind> = [], schedule: Schedule? = nil, runs: [Int] = []) {
        self.date = date
        self.stageIndex = stageIndex
        self.sessionInStage = sessionInStage
        self.completedPlannedRounds = completedPlannedRounds
        self.checkIn = checkIn
        self.deviations = deviations
        self.schedule = schedule
        self.runs = runs
    }

    public init(_ record: SessionRecord, checkIn: CheckIn?) {
        let planned = record.schedule.rounds
        let runs = record.schedule.mergingClosingWalk(record.segments)
            .filter { $0.kind == .run && $0.round <= planned }.map(\.actual)
        self.init(date: record.startedAt, stageIndex: record.stageIndex, sessionInStage: record.sessionInStage,
                  completedPlannedRounds: record.completedPlannedRounds, checkIn: checkIn,
                  deviations: Set(RunAnalysis.deviations(in: record).map(\.kind)), schedule: record.schedule, runs: runs)
    }

    /// A planned session that ran the taste of its week (M8).
    public var isTaste: Bool { schedule.map { ProgressionPlan.isTaste($0, stage: stageIndex) } ?? false }

    /// Completed, comfortable, not Tough, nothing sore.
    var wentWell: Bool {
        guard completedPlannedRounds else { return false }
        guard let checkIn else { return true }
        return checkIn.feeling != .tough && checkIn.comfortable && checkIn.knee == .none
    }

    /// At least `ProgressionPlan.blocksNeeded` of the planned runs lasted `length` or more.
    func reached(_ length: Int, stage: Int) -> Bool {
        let rounds = schedule?.rounds ?? ProgressionPlan.fiveK[stage].schedule.rounds
        return runs.filter { $0 >= length }.count >= ProgressionPlan.blocksNeeded(rounds: rounds)
    }

    /// A manual run that went well enough to pull the plan up: checked in, completed, comfortable,
    /// not tough, nothing sore. Its plan week, if it has one.
    var manualLevelEarned: Int? {
        guard stageIndex == nil, completedPlannedRounds, let checkIn, checkIn.feeling != .tough,
              checkIn.comfortable, checkIn.knee == .none, let schedule else { return nil }
        return ProgressionPlan.level(of: schedule)
    }

    /// The tapped reason for a deviation, or nil when it wasn't answered.
    public func reason(for kind: Deviation.Kind) -> DeviationReason? {
        checkIn?.reasons?[kind.rawValue]
    }
}

public enum Decision: String, Codable, Sendable {
    case start, proceed, advance, repeatSession, stepBack, repeatAfterGap, stepBackAfterGap, maintain
    /// Walk breaks keep running long: offered, never applied automatically.
    case stepBackStructural
    /// Runs extended because they felt good: step up after two sessions instead of three. Offered only.
    case advanceEarly
    /// A good manual run above the plan pulls it up one week, never past the manual run's own level.
    case advanceFromManual
    /// "Taste of next week" (M8): offered only, the normal plan stays the fallback.
    case taste
    /// J3: an open injury note holds the step-up; the last session of the week comes again.
    case holdForInjury
    /// J4: a good run less than 48 h (44 with grace) after the previous one doesn't count toward stepping up.
    case restFirst

    public var title: String {
        switch self {
        case .start: "Let's begin"
        case .proceed: "On track"
        case .advance: "Step up"
        case .repeatSession: "Repeat"
        case .stepBack: "Ease back"
        case .repeatAfterGap: "Welcome back"
        case .stepBackAfterGap: "Rebuild gently"
        case .maintain: "Hold steady"
        case .stepBackStructural: "Settle in"
        case .advanceEarly: "Ready early"
        case .advanceFromManual: "Catching up"
        case .taste: "A taste"
        case .holdForInjury: "Let it settle"
        case .restFirst: "Rest first"
        }
    }

    /// The decision as watches before J3/J4 understand it (`PlanInfo`): they drop the whole info on an
    /// unknown value. Each maps to one that gives the same gap handling.
    public var wire: Decision {
        switch self {
        case .holdForInjury: .maintain
        case .restFirst: .repeatSession
        default: self
        }
    }
}

public struct Suggestion: Hashable, Sendable {
    public var stageIndex: Int
    public var sessionInStage: Int
    public var decision: Decision
    public var reason: String
    /// What "Keep mine" / "Stay steady" applies instead: the normal plan. Only set for offers with a
    /// fallback (`.stepBackStructural`, `.advanceEarly`).
    public var alternative: ActivePlan? = nil
    public var schedule: Schedule {
        if decision == .taste, let taste = ProgressionPlan.taste(of: stageIndex) { return taste }
        return ProgressionPlan.fiveK[stageIndex].schedule
    }
    public var stage: Stage { ProgressionPlan.fiveK[stageIndex] }

    /// Where the runner stands. An early step-up or a taste is only an offer (staying steady is the
    /// default), so it doesn't move them until they try it.
    public var position: Suggestion {
        guard decision == .advanceEarly || decision == .taste, let stay = alternative, let stage = stay.stageIndex
        else { return self }
        return Suggestion(stageIndex: stage, sessionInStage: stay.sessionInStage ?? 1, decision: .proceed, reason: reason)
    }
}

/// Tunable thresholds for the rule layer.
public struct ProgressionPolicy: Sendable {
    /// A gap of at least this many days repeats the last session.
    public var repeatAfterDays = 6
    /// A gap of at least this many days steps back one stage.
    public var stepBackAfterDays = 12
    /// A gap of at least this many days steps back two stages.
    public var stepBackTwoAfterDays = 24
    /// Structural walking: a walk extended in `structuralCount` of the last `structuralWindow` planned sessions.
    public var structuralWindow = 5
    public var structuralCount = 3
    /// Early step-up: runs extended with "Felt good" in `earlyCount` of the last `earlyWindow` planned sessions.
    public var earlyWindow = 3
    public var earlyCount = 2
    /// No early step-up within this many days of a step-back or of a hard run right after an early step-up.
    public var earlyCooldownDays = 14

    public init() {}
    public static let standard = ProgressionPolicy()
}

/// Deterministic hold / repeat / step-back logic. The language model never decides any of this.
public enum ProgressionRules {
    /// - Parameters:
    ///   - structuralDeclinedAt: when the runner last declined a structural step-back;
    ///     only later sessions count toward a new pattern.
    ///   - hasOpenInjury: an open injury note blocks an early step-up and holds the regular one (J3). It can
    ///     only make the plan more careful.
    public static func suggestion(
        history: [SessionOutcome], now: Date, policy: ProgressionPolicy = .standard,
        structuralDeclinedAt: Date? = nil, hasOpenInjury: Bool = false
    ) -> Suggestion {
        let plan = ProgressionPlan.fiveK
        let lastStage = plan.count - 1
        let sessions = history.sorted { $0.date < $1.date }

        let notStarted = Suggestion(stageIndex: 0, sessionInStage: 1, decision: .start,
                                    reason: "Start easy: short runs with generous walk breaks.")
        // The gap clock counts from any session.
        guard let last = sessions.last else { return notStarted }
        // Only a planned session, or a manual one that steps the plan up, starts the plan.
        var started = sessions.contains { $0.stageIndex != nil }

        // Fold the history into (stage, sessions banked at that stage).
        // Manual sessions never bank progress. They count for pain, and a good one above the plan
        // moves it up one week at a time, never past its own level.
        var stage = 0
        var banked = 0
        var decision = Decision.start
        var reason = ""
        // Planned sessions since the last step-back, for the structural walking rule.
        var sinceStepBack: [SessionOutcome] = []
        // For the early step-up cooldowns and limits.
        var lastStepBack: Date?
        var lastHardAfterEarly: Date?
        var weeksLeftEarly: Set<Int> = []
        // Sessions of the plan's weeks with the week they counted in: planned ones, and good manual runs at
        // the plan's level (M8b). For the early step-up and the taste.
        var weekSessions: [(outcome: SessionOutcome, stage: Int)] = []
        // Step-ups to the next week the runner kept off ("Keep mine"), in a row, and for which week (M8 (b)).
        var declined = (week: -1, count: 0)
        // Where the runner stood before the latest step-up, for the injury hold (J3).
        var beforeStepUp = (stage: 0, banked: 0)

        /// J4: whether `outcome` started a full rest after the run before it (any kind of run, start to start).
        /// Without it a good run doesn't count toward stepping up.
        func rested(_ outcome: SessionOutcome, after previous: Date?) -> Bool {
            guard !RestRule.isRested(previous: previous, next: outcome.date), let previous else { return true }
            decision = .restFirst
            reason = "Good run, but it came \(RestRule.hours(from: previous, to: outcome.date)) hours after the one "
                + "before, so it doesn't count toward stepping up yet. A rest day between runs gives tendons and "
                + "muscles the time they need to recover."
            return false
        }

        /// A good session of the current week: bank it, and step up after three.
        func bank(_ outcome: SessionOutcome, after previous: Date?) {
            guard rested(outcome, after: previous) else { return }
            banked += 1
            if banked >= ProgressionPlan.sessionsPerStage {
                if stage < lastStage {
                    beforeStepUp = (stage, banked)
                    stage += 1
                    banked = 0
                    decision = .advance
                    reason = "Three comfortable sessions done. Time for a small step up."
                } else {
                    banked = ProgressionPlan.sessionsPerStage - 1
                    decision = .maintain
                    reason = "You're running 30 minutes non-stop. Keep it steady and enjoy it."
                }
            } else {
                decision = .proceed
                reason = "Comfortable session. Same intervals again to let them settle."
            }
        }

        for (index, outcome) in sessions.enumerated() {
            let previous = index > 0 ? sessions[index - 1].date : nil
            var isFirstAfterEarly = false
            if let s = outcome.stageIndex, s != stage {
                // The session of that week the watch ran says where in it the runner was (H13): a later
                // session of a lower week is no step-back but a step-up kept off ("Keep mine") or a gap repeat.
                let resumed = min(max(0, (outcome.sessionInStage ?? 1) - 1), ProgressionPlan.sessionsPerStage - 1)
                // A lower week from its first session means a step-back was applied (gap or accepted offer).
                if s < stage, resumed == 0 { sinceStepBack = []; lastStepBack = outcome.date; declined = (-1, 0) }
                // The week below right after a step-up: the runner kept that step-up off.
                if s == stage - 1, resumed > 0, decision == .advance {
                    declined = declined.week == s ? (s, declined.count + 1) : (s, 1)
                }
                // A higher one means an accepted early step-up: the fold advances on its own after three.
                if s > stage { weeksLeftEarly.insert(stage); isFirstAfterEarly = true }
                stage = min(max(0, s), lastStage)
                banked = resumed
            }
            if outcome.stageIndex != nil {
                sinceStepBack.append(outcome)
                weekSessions.append((outcome, stage))
            }
            let isManual = outcome.stageIndex == nil
            let check = outcome.checkIn
            if isFirstAfterEarly, let check, check.feeling == .tough || !check.comfortable || check.knee != .none {
                lastHardAfterEarly = outcome.date
            }
            if check?.knee == .painful {
                stage = max(0, stage - 1)
                banked = 0
                sinceStepBack = []
                lastStepBack = outcome.date
                declined = (-1, 0)
                decision = .stepBack
                reason = "You reported pain, so the next session is an easier one. Pain is a signal to back off, not push through."
            } else if check?.knee == .mild {
                decision = .repeatSession
                reason = "A little soreness: repeat this session until it feels fine before adding more."
            } else if isManual {
                // Below the plan: ignored. At its level: a session of the week (M8b). Above: one week up.
                guard let level = outcome.manualLevelEarned, level >= stage else { continue }
                if level == stage, started {
                    weekSessions.append((outcome, stage))
                    bank(outcome, after: previous)
                    continue
                }
                guard level > stage, !started || rested(outcome, after: previous) else { continue }
                beforeStepUp = (stage, banked)
                stage += 1
                banked = 0
                started = true
                decision = .advanceFromManual
                reason = "Your own \(outcome.schedule?.summary ?? "schedule") went well, so the plan moves up "
                    + "a week. Step by step, until it meets the level you ran."
            } else if outcome.isTaste {
                // A good taste offers the normal step-up; a hard one keeps the week, no step-back (M8).
                if outcome.wentWell, stage < lastStage {
                    // Without a full rest before it (J4), the week stays (`rested` gives the reason).
                    guard rested(outcome, after: previous) else { continue }
                    beforeStepUp = (stage, banked)
                    stage += 1
                    banked = 0
                    decision = .advance
                    reason = "The taste of week \(stage + 1) went well. Time to step up to it."
                } else {
                    decision = .maintain
                    reason = "The taste was a big step. Stay with week \(stage + 1) for now; there's no rush."
                }
            } else if check?.feeling == .tough || check?.comfortable == false {
                decision = .repeatSession
                reason = "That one felt hard. Repeating it lets your body catch up."
            } else if !outcome.completedPlannedRounds {
                decision = .repeatSession
                reason = "You stopped before the planned rounds, so this session comes around again."
            } else {
                bank(outcome, after: previous)
            }
        }

        guard started else { return notStarted }

        // Gap handling, measured from the last session of any kind (shared with the watch).
        let gapDays = GapRule.days(since: last.date, now: now)
        if let gap = GapRule.apply(stage: stage, banked: banked, decision: decision, gapDays: gapDays, policy: policy) {
            (stage, banked, decision, reason) = gap
        }

        // J3: an open injury note holds any step-up the fold took: the week stays, its last session comes again.
        // Checked after the gap handling, which already undoes a step-up after a long break.
        if hasOpenInjury, decision == .advance || decision == .advanceFromManual {
            stage = beforeStepUp.stage
            banked = min(beforeStepUp.banked, ProgressionPlan.sessionsPerStage - 1)
            decision = .holdForInjury
            reason = "You mentioned something sore, so the plan stays with week \(stage + 1) for now. The step up "
                + "waits until that has settled; staying steady is the careful choice."
        }

        // Walk breaks that keep running long: offer the week below the one actually run,
        // unless pain or a gap already steps back. Declining falls back to the normal plan.
        if let declined = structuralDeclinedAt { sinceStepBack.removeAll { $0.date <= declined } }
        let ranWeek = min(stage, sessions.last(where: { $0.stageIndex != nil })?.stageIndex ?? 0)
        if ranWeek > 0, decision != .stepBack, decision != .stepBackAfterGap,
           let (hits, window) = StructuralWalking.pattern(sinceStepBack, policy: policy) {
            let normal = Suggestion(stageIndex: stage, sessionInStage: banked + 1, decision: decision, reason: reason)
            let runs = hits == window ? "in your last \(hits) runs" : "in \(hits) of your last \(window) runs"
            var offer = Suggestion(
                stageIndex: ranWeek - 1, sessionInStage: 1, decision: .stepBackStructural,
                reason: "Your walk breaks ran long \(runs). A week back lets the running catch up. "
                    + "Prefer to carry on with week \(stage + 1)? Tap Keep mine.")
            offer.alternative = ActivePlan(normal)
            return offer
        }

        // Two comfortable runs that went long because they felt good: offer the next week now.
        // Checked after the gap handling, so a gap undoes it just like a normal step-up.
        let cooldownStart = now.addingTimeInterval(-Double(policy.earlyCooldownDays) * 86_400)
        if decision == .proceed, banked == ProgressionPlan.sessionsPerStage - 1, stage + 1 < lastStage,
           !hasOpenInjury, !weeksLeftEarly.contains(stage),
           (lastStepBack ?? .distantPast) < cooldownStart, (lastHardAfterEarly ?? .distantPast) < cooldownStart,
           EarlyStepUp.isReady(weekSessions.suffix(policy.earlyWindow), policy: policy) {
            var offer = Suggestion(
                stageIndex: stage + 1, sessionInStage: 1, decision: .advanceEarly,
                reason: "You kept running because it felt good, and nothing hurt. You could start week \(stage + 2) now, "
                    + "or stay steady and finish week \(stage + 1) first.")
            offer.alternative = ActivePlan(Suggestion(stageIndex: stage, sessionInStage: banked + 1,
                                                      decision: decision, reason: reason))
            return offer
        }

        // M8 (a): this week's runs went past halfway to the taste's longer run, and felt good: offer a taste
        // as the suggestion (Try it / Stay steady). The early step-up's careful limits apply too: no trouble
        // in its window, no recent step-back or hard run after an early step-up.
        if decision == .proceed, !hasOpenInjury, let latest = weekSessions.last, latest.outcome.date == last.date,
           latest.stage == stage, !latest.outcome.isTaste, EarlyStepUp.earnsTaste(latest.outcome, stage: stage),
           !weekSessions.suffix(policy.earlyWindow).contains(where: { EarlyStepUp.hadTrouble($0.outcome) }),
           (lastStepBack ?? .distantPast) < cooldownStart, (lastHardAfterEarly ?? .distantPast) < cooldownStart,
           let longer = ProgressionPlan.tasteRun(of: stage) {
            let normal = Suggestion(stageIndex: stage, sessionInStage: banked + 1, decision: decision, reason: reason)
            var offer = Suggestion(
                stageIndex: stage, sessionInStage: banked + 1, decision: .taste,
                reason: "You kept going because it felt good. Try a taste of week \(stage + 2): some runs of "
                    + "\(Format.minutes(longer)), the rest as you know them. Or stay steady with week \(stage + 1).")
            offer.alternative = ActivePlan(normal)
            return offer
        }

        // M8 (b): the step-up to this week was kept off twice in a row. Offer a gentler taste instead,
        // staying steady with the week below as the fallback.
        let week = stage - 1
        if decision == .advance, declined.week == week, declined.count >= 2, !hasOpenInjury,
           let longer = ProgressionPlan.tasteRun(of: week) {
            let stay = Suggestion(stageIndex: week, sessionInStage: ProgressionPlan.sessionsPerStage, decision: .proceed,
                                  reason: "Stay steady with week \(week + 1).")
            var offer = Suggestion(
                stageIndex: week, sessionInStage: ProgressionPlan.sessionsPerStage, decision: .taste,
                reason: "You've kept week \(week + 1) twice instead of stepping up. Maybe just a taste of "
                    + "\(Format.minutes(longer))? Half the runs as you know them, the rest a bit longer.")
            offer.alternative = ActivePlan(stay)
            return offer
        }

        return Suggestion(stageIndex: stage, sessionInStage: banked + 1, decision: decision, reason: reason)
    }

    /// The runner asked for a taste in the chat (M9). The model only detects the request; this checks the
    /// limits: one week ahead at most, never with pain or an open injury note, into week 8 only as the
    /// special 15/5/20 taste. nil when it isn't allowed.
    /// - Parameter position: where the runner stands on the plan (`Suggestion.position`). When the plan just
    ///   stepped up a week, that week is already one ahead of what they ran, so no taste beyond it.
    public static func requestedTaste(position: Suggestion, lastCheckIn: CheckIn?, hasOpenInjury: Bool) -> Suggestion? {
        guard !hasOpenInjury, (lastCheckIn?.knee ?? PainLevel.none) == PainLevel.none,
              position.decision != .advance, position.decision != .advanceFromManual,
              let longer = ProgressionPlan.tasteRun(of: position.stageIndex) else { return nil }
        var offer = Suggestion(
            stageIndex: position.stageIndex, sessionInStage: position.sessionInStage, decision: .taste,
            reason: "A taste of week \(position.stageIndex + 2), as you asked: some runs of \(Format.minutes(longer)), "
                + "the rest as you know them.")
        offer.alternative = ActivePlan(position)
        return offer
    }
}

/// The schedule the watch will run next. `stageIndex == nil` means a manual schedule,
/// which always wins over the automatic progression.
public struct ActivePlan: Codable, Hashable, Sendable {
    public var schedule: Schedule
    public var stageIndex: Int?
    public var sessionInStage: Int?

    public init(schedule: Schedule, stageIndex: Int? = nil, sessionInStage: Int? = nil) {
        self.schedule = schedule
        self.stageIndex = stageIndex
        self.sessionInStage = sessionInStage
    }

    public init(_ suggestion: Suggestion) {
        self.init(schedule: suggestion.schedule, stageIndex: suggestion.stageIndex, sessionInStage: suggestion.sessionInStage)
    }

    public var isManual: Bool { stageIndex == nil }

    /// The taste of its week (M8).
    public var isTaste: Bool { ProgressionPlan.isTaste(schedule, stage: stageIndex) }

    public var title: String {
        guard let stageIndex, let sessionInStage else { return "My schedule" }
        if isTaste { return "Week \(stageIndex + 1) · Taste of week \(stageIndex + 2)" }
        return "Week \(stageIndex + 1) · Session \(sessionInStage)"
    }

    public static let initial = ActivePlan(ProgressionRules.suggestion(history: [], now: .now))
}
