import Foundation

/// The rules up to v0.8.9, which replayed the whole history on every read. Only for the update to the saved plan
/// state: a phone without one runs this once over its runs (`PlanState.init(migrating:)`). Offers and the gap rule
/// are out, they never moved the plan by themselves. Remove it once nobody updates from v0.8.9 or older.
struct LegacyOutcome {
    var date: Date
    var stageIndex: Int?
    /// Which session of its week the watch ran (the role's slot). Places every planned run (H13, T2).
    var sessionInStage: Int?
    var completedPlannedRounds: Bool
    var checkIn: CheckIn?
    /// The schedule that was run: places manual sessions on the plan.
    var schedule: Schedule?
    /// T13: the watch saw the run block finish without a pause, skip or early end.
    var ranWhole: Bool
    /// Actual seconds of every run, extra rounds included.
    var ran: [Int]

    init(_ record: SessionRecord, checkIn: CheckIn?) {
        date = record.startedAt
        stageIndex = record.stageIndex
        sessionInStage = record.sessionInStage
        completedPlannedRounds = record.completedPlannedRounds
        self.checkIn = checkIn
        schedule = record.schedule
        ranWhole = record.ranWhole
        ran = record.runs
    }

    /// The role of the session that ran; nil for a manual run.
    var role: SessionRole? { ProgressionPlan.role(stage: stageIndex, slot: sessionInStage) }

    /// T6: complaints after the run (1 without a check-in).
    var complaint: Int { checkIn?.complaintScore ?? 1 }

    /// Completed, comfortable, not Tough, no complaints worth repeating for.
    var wentWell: Bool {
        guard completedPlannedRounds else { return false }
        guard let checkIn else { return true }
        return checkIn.feeling != .tough && checkIn.comfortable && checkIn.complaintScore <= Complaint.goOn
    }

    /// T13: a test passed when it was run whole, out of breath too: the runner's answer, else what the watch saw.
    var passedTest: Bool { checkIn?.testPassed ?? ranWhole }

    // MARK: Own runs (T14)

    /// An own run good enough to count on the plan: checked in, comfortable, not Tough, complaints 2 or less.
    /// Shortened ones count too, at what was run.
    var isGoodOwnRun: Bool {
        guard stageIndex == nil, schedule != nil, let checkIn else { return false }
        return checkIn.feeling != .tough && checkIn.comfortable && checkIn.complaintScore <= Complaint.goOn
    }

    /// The plan session a good own run scored, on what was run, up to week `limit`.
    func ownPosition(upTo limit: Int) -> Position? {
        guard isGoodOwnRun, let schedule else { return nil }
        return ProgressionPlan.position(of: schedule, ran: ran, upTo: limit)
    }

    /// What was run matches or beats `planned` on both total running and longest run.
    func covers(_ planned: Schedule) -> Bool {
        ran.reduce(0, +) >= planned.totalRunSeconds && (ran.max() ?? 0) >= planned.longestRun
    }

    /// The own run as a run of the session it counts as: done, and run whole.
    var countedAsPlanned: LegacyOutcome {
        var counted = self
        counted.completedPlannedRounds = true
        counted.ranWhole = true
        return counted
    }
}

extension PlanState {
    /// The first saved state of a runner who comes from v0.8.9 or older.
    /// - Parameters:
    ///   - sessions: every run with its check-in; `settled`: the next session was chosen after it.
    ///   - active: the plan they were about to run, and whether they had declined the rules' session for it.
    public init(migrating sessions: [(record: SessionRecord, checkIn: CheckIn?, settled: Bool)], active: ActivePlan,
                declined: Bool, hasOpenInjury: Bool) {
        var history = sessions.sorted { $0.record.startedAt < $1.record.startedAt }
        // Only the latest run can still wait for its check-in; older ones counted without one.
        let latest = history.last.flatMap { $0.checkIn == nil || !$0.settled ? history.removeLast() : nil }
        self.init(folding: history.map { LegacyOutcome($0.record, checkIn: $0.checkIn) }, hasOpenInjury: hasOpenInjury)
        if active.isManual || (declined && history.last.map { active != self.active(at: $0.record.startedAt) } ?? false) { kept = active }
        if let latest { ran(latest.record) }
    }

    init(folding sessions: [LegacyOutcome], hasOpenInjury: Bool = false) {
        let table = TrainingPlan.standard
        let plan = table.weeks
        let lastStage = table.lastStage
        self.init(plan: table)
        // Only a planned session, or a manual one that steps the plan up, starts the plan.
        var started = sessions.contains { $0.stageIndex != nil }

        var pos = Position(stage: 0, slot: 1)
        var decision = Decision.start
        var reason = ""
        // After a hard Stretch (or a test "not yet"): the step to run again once the Easy is done.
        var retry: Int?
        // `pos` is an Easy that isn't optional: a complaint sent the runner there (T6).
        var recovery = false
        // Start of the step run that made `pos` an optional Easy, for its 3-day window (T3).
        var easyFrom: Date?
        // The session the latest step up left, while that step up stands: the injury hold goes back to it (J3).
        var stepUpFrom: Position?
        // Good own runs so far, for catching up (T14).
        var ownRuns: [LegacyOutcome] = []

        func set(_ position: Position, _ newDecision: Decision, _ newReason: String, stepUp: Bool = false, from: Position? = nil) {
            stepUpFrom = stepUp ? from : nil
            pos = position
            decision = newDecision
            reason = newReason
        }

        /// J4: whether `outcome` started a full rest after the run before it (any kind of run, start to start).
        /// Without it a good run doesn't count toward stepping up.
        func rested(_ outcome: LegacyOutcome, after previous: Date?) -> Bool {
            guard !RestRule.isRested(previous: previous, next: outcome.date), let previous else { return true }
            decision = .restFirst
            reason = "Good run, but it came \(RestRule.hours(from: previous, to: outcome.date)) hours after the one "
                + "before, so it doesn't count toward stepping up yet. A rest day between runs gives tendons and "
                + "muscles the time they need to recover."
            return false
        }

        /// A session at `ran` with its role, complaints 2 or less: where it leads.
        func progress(_ outcome: LegacyOutcome, at ran: Position, role: SessionRole, previous: Date?) {
            let week = plan[ran.stage]
            switch role {
            case .settle:
                guard outcome.wentWell else {
                    easyFrom = nil
                    let tough = outcome.checkIn.map { $0.feeling == .tough || !$0.comfortable } ?? false
                    set(ran, .repeatSession, tough ? "That one felt hard. Repeating it lets your body catch up."
                        : "You stopped before the planned rounds, so this session comes around again.")
                    return
                }
                guard rested(outcome, after: previous) else { easyFrom = nil; set(ran, decision, reason); return }
                let next = Position(stage: ran.stage, slot: week.stepSlot)
                set(next, .proceed, "Settle done, nice and steady. Next: this week's \(week.step.role.title.lowercased()), "
                    + "\(week.step.schedule.summary).", stepUp: true, from: ran)
            case .easy, .halfStep:
                let target = retry.map { Position(stage: ran.stage, slot: $0) } ?? table.afterEasy(ran.stage)
                let again = retry != nil
                (retry, recovery, easyFrom) = (nil, false, nil)
                if target.stage > ran.stage {
                    set(target, .advance, "Week \(ran.stage + 1) done. On to week \(target.stage + 1): "
                        + "\(plan[target.stage].focus.lowercased()).", stepUp: true, from: ran)
                } else if again {
                    set(target, .proceed, "Easy done. Now the \(ProgressionPlan.session(target).role.title.lowercased()) "
                        + "again, with fresh legs.", stepUp: true, from: ran)
                } else {
                    set(target, .proceed, "Easy done. Next: the goal run, 30 minutes non-stop.", stepUp: true, from: ran)
                }
            case .stretch, .test, .goal:
                let passed = role.isTest ? outcome.passedTest : outcome.wentWell
                guard passed else {
                    // Not yet: an Easy first, then the step again.
                    let easy = Position(stage: ran.stage, slot: week.easySlot)
                    let tough = outcome.checkIn.map { $0.feeling == .tough || !$0.comfortable } ?? false
                    set(easy, .repeatSession, role.isTest
                        ? "Not yet, and that's fine: it's a big step. An Easy run first, then the \(role.title.lowercased()) again."
                        : tough ? "That \(role.title.lowercased()) felt hard. An Easy run first, then try it again."
                        : "You stopped before the end. An Easy run first, then the \(role.title.lowercased()) again.")
                    retry = ran.slot
                    recovery = false
                    easyFrom = outcome.date
                    return
                }
                guard rested(outcome, after: previous) else { easyFrom = nil; set(ran, decision, reason); return }
                switch role {
                case .goal:
                    easyFrom = nil
                    set(ran, .maintain, "30 minutes non-stop. You did it! Keep running it, steady and easy, and enjoy it.")
                default:
                    let then = ran.stage < lastStage ? "start week \(ran.stage + 2)" : "go on to the goal run"
                    set(Position(stage: ran.stage, slot: week.easySlot), .proceed, (role == .test
                        ? "Test passed: 15 minutes non-stop! " : "Stretch done! ")
                        + "An Easy run next if you like, within \(OptionalEasy.days) days. Run later, and you \(then).")
                    retry = nil
                    recovery = false
                    easyFrom = outcome.date
                }
            }
        }

        for (index, outcome) in sessions.enumerated() {
            let previous = index > 0 ? sessions[index - 1].date : nil
            if let s = outcome.stageIndex {
                let stage = min(max(0, s), lastStage)
                let ran = Position(stage: stage, slot: min(max(1, outcome.sessionInStage ?? 1), plan[stage].sessions.count))
                let expected = pos
                // The watch dropped an optional Easy (skipped, or too late): no deviation (T3).
                let skipped = easyFrom != nil && !recovery && expected.slot == plan[expected.stage].easySlot
                    && ran == (retry.map { Position(stage: expected.stage, slot: $0) } ?? table.afterEasy(expected.stage))
                if ran != expected { (retry, recovery) = (skipped ? retry : nil, false) }
                if ran != expected, !skipped { easyFrom = nil }
                pos = ran
            }
            let isManual = outcome.stageIndex == nil
            let complaint = outcome.complaint
            if complaint >= 3 {
                // T6: complaints come first, also after a manual run (as a Settle at the plan's week).
                let role = isManual ? .settle : outcome.role ?? .settle
                easyFrom = nil
                if let target = Self.afterComplaint(complaint, role: role, stage: pos.stage, in: table) {
                    retry = nil
                    recovery = ProgressionPlan.session(target).role == .easy
                    set(target, .stepBack, complaint >= 7
                        ? "Complaints of \(complaint) out of 10: back to week 1 to rebuild. Easy does it, and see a "
                            + "professional if it doesn't settle."
                        : "Complaints of \(complaint) out of 10, so the next run is week \(target.stage + 1)'s Easy. "
                            + "Back off now, build up again once it's settled.")
                } else {
                    if role == .easy { recovery = true }
                    set(pos, .repeatSession, "Some complaints (3 out of 10): the same session again until it feels fine.")
                }
            } else if isManual {
                // T14: a good own run scores a plan session on what was run. Beyond the current session: that
                // session, at most one week further, once 2 of the last 3 good own runs reach it (and rested).
                // Covering the current session: run instead of it (never a recovery Easy). Below: ignored.
                guard outcome.isGoodOwnRun else { continue }
                ownRuns.append(outcome)
                let limit = min(pos.stage + 1, lastStage)
                let scores = ownRuns.suffix(3).compactMap { $0.ownPosition(upTo: limit) }
                    .sorted { ProgressionPlan.order($0) > ProgressionPlan.order($1) }
                if let this = outcome.ownPosition(upTo: limit), scores.count >= 2,
                   RestRule.isRested(previous: started ? previous : nil, next: outcome.date) {
                    let reached = ProgressionPlan.order(this) <= ProgressionPlan.order(scores[1]) ? this : scores[1]
                    if ProgressionPlan.order(reached) > ProgressionPlan.order(pos) {
                        let from = pos
                        started = true
                        (retry, recovery, easyFrom) = (nil, false, nil)
                        progress(outcome.countedAsPlanned, at: reached, role: reached.session.role, previous: nil)
                        let why = "Your own runs reached \(reached.title), so the plan catches up. "
                        if decision == .proceed || decision == .advance {
                            set(pos, .advance, why + reason, stepUp: true, from: from)
                        } else {
                            reason = why + reason
                        }
                        continue
                    }
                }
                guard !recovery, outcome.covers(ProgressionPlan.session(pos).schedule) else { continue }
                started = true
                progress(outcome.countedAsPlanned, at: pos, role: ProgressionPlan.session(pos).role, previous: previous)
            } else {
                progress(outcome, at: pos, role: outcome.role ?? .settle, previous: previous)
            }
        }

        lastRun = sessions.last?.date
        judgedUpTo = lastRun
        guard started else { return }

        // J3: an open injury note holds the latest step up: the session just run comes again.
        if hasOpenInjury, let from = stepUpFrom {
            set(from, .holdForInjury, "You mentioned something sore, so \(from.inWords) comes again until that has settled.")
        }
        // T3: an Easy right after the step run that led to it is optional, unless something is sore.
        let isOptional = easyFrom != nil && easyFrom == lastRun && !recovery && !hasOpenInjury && pos.slot == plan[pos.stage].easySlot
        go(to: planned(pos), decision, reason, moved: [.proceed, .advance].contains(decision),
           easyFrom: isOptional ? easyFrom : nil, retry: retry.map { Position(stage: pos.stage, slot: $0) })
    }

    /// Where a complaint score of 4 or more sent the runner (T6).
    private static func afterComplaint(_ score: Int, role: SessionRole, stage: Int, in plan: TrainingPlan) -> Position? {
        guard score >= 4 else { return nil }
        guard score < 7 else { return plan.first(0) }
        return plan.easy(stage - (role == .settle ? 1 : 0) - (score >= 5 ? 1 : 0))
    }
}
