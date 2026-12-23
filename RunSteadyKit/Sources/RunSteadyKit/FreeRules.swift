import Foundation

/// Which of the free rules decided (Phase RF), for the diagnostics reports.
public enum FiredRule: String, Codable, Sendable {
    /// Complaints of 3 or more: the table.
    case complaint
    /// Done, and rested: the plan moves on.
    case done
    /// As much as next week's step: past the Easy, to next week.
    case strong
    /// Twice in a row under two thirds / as much as next week's step: offered.
    case weekBack, skipAhead
    /// Repeats: cut short, tough, too little rest, an open injury note, a test not yet passed.
    case short, tough, notRested, injuryNote, testNotYet
    /// An own run that isn't done changes nothing.
    case ownRunSmaller
    /// The check-in of an older run, when a newer one was already checked in: saved, nothing else.
    case olderRun
}

/// What the rules measured in one run, against the session the plan had.
public struct RunFacts: Codable, Hashable, Sendable {
    /// The session it was judged as.
    public var place: Position
    public var isOwn: Bool
    /// Running seconds and the longest run, extra rounds included; and what the session asked.
    public var ran: Int
    public var longest: Int
    public var plannedRan: Int
    public var plannedLongest: Int
    /// Next week's step, when there is one.
    public var nextRan: Int?
    public var nextLongest: Int?
    public var paused: Bool
    /// The runner's answer after a test.
    public var testAnswer: Bool?
    public var tough: Bool
    public var complaint: Int
    public var openInjury: Bool
    public var hoursSincePrevious: Int?
    public var rested: Bool
    /// The counts after this run, before an offer cleared them.
    public var back: Int
    public var ahead: Int

    /// The smaller and the larger of the two shares (running minutes, longest run).
    var least: Double { min(share(ran, plannedRan), share(longest, plannedLongest)) }
    var most: Double { max(share(ran, plannedRan), share(longest, plannedLongest)) }
    var asMuchAsNextStep: Bool { nextRan.map { ran >= $0 } == true && nextLongest.map { longest >= $0 } == true }

    private func share(_ value: Int, _ of: Int) -> Double { of > 0 ? Double(value) / Double(of) : 1 }
}

/// Who proposed a next session. The coach comes in CI5.
public enum Proposer: String, Codable, Sendable { case rules }

/// How the next session after a check-in came about (DR11), in every diagnostics report.
public struct RuleTrace: Codable, Hashable, Sendable {
    public var proposer: Proposer
    public var rule: FiredRule
    public var facts: RunFacts?
    /// What the rules themselves propose, also when the coach proposed something else.
    public var rulesAnswer: Suggestion
}

/// What the rules propose after a check-in. Nothing is saved until the runner chooses (`choosing`).
public struct Proposal: Hashable, Sendable {
    /// The state before this check-in.
    public var before: PlanState
    /// The state when the normal plan goes on.
    public var normal: PlanState
    /// "A week back" or "skip ahead", on a card next to the normal plan.
    public var offer: Offer?
    public var rule: FiredRule
    public var facts: RunFacts?

    public struct Offer: Codable, Hashable, Sendable {
        public var session: PlannedSession
        public var decision: Decision
        public var reason: String
    }

    /// For the card: the offer with the normal plan behind it, or the normal plan.
    public func suggestion(at now: Date) -> Suggestion {
        var normal = normal.next(at: now)
        if rule == .olderRun { normal.reason = "You already checked in on a newer run, so this one changes nothing in the plan." }
        guard let offer else { return normal }
        var suggestion = Suggestion(offer.session.place, decision: offer.decision, reason: offer.reason)
        if suggestion.schedule != offer.session.schedule { suggestion.sessionToRun = offer.session.schedule }
        suggestion.fallback = normal
        return suggestion
    }

    public func trace(at now: Date) -> RuleTrace {
        RuleTrace(proposer: .rules, rule: rule, facts: facts, rulesAnswer: suggestion(at: now))
    }

    /// The state after the runner's choice. An ignored card counts as "Keep mine" on an offer and as the normal
    /// plan otherwise. After an older run's check-in only the editor still changes something.
    public func choosing(_ choice: PlanChoice, at now: Date) -> PlanState {
        var state = normal
        if rule == .olderRun {
            if case .own(let schedule) = choice { state.kept = ActivePlan(schedule: schedule) }
            return state
        }
        let current = before.active(at: now)
        switch choice {
        case .use:
            state.kept = nil
            if let offer { state.go(to: offer.session, offer.decision, offer.reason, moved: false) }
        case .keep:
            // Off an offer, the normal plan goes on. Else the runner stays on the session they had, and the plan
            // keeps the step it proposed for after the next run.
            state.kept = current.isManual || offer == nil ? current : nil
        case .ok(let plan): state.kept = plan.isManual ? plan : nil
        case .ignored: state.kept = current.isManual ? current : nil
        case .own(let schedule): state.kept = ActivePlan(schedule: schedule)
        }
        return state
    }
}

public enum PlanChoice: Hashable, Sendable {
    /// "Use this", "Keep mine".
    case use, keep
    /// "OK" on the session the card confirmed.
    case ok(ActivePlan)
    /// Never answered: the next run came first.
    case ignored
    /// A schedule from the editor.
    case own(Schedule)
}

// MARK: - The rules

extension PlanState {
    /// Enough to move on: this share of both the running minutes and the longest run. Week 1: 7 of 8 minutes.
    static let doneShare = 0.9
    static let doneShareWeekOne = 0.875
    /// Under this share of both counts toward a week back.
    static let backShare = 2.0 / 3
    static let inARow = 2

    /// A run arrived. The plan now waits for its check-in.
    public mutating func ran(_ record: SessionRecord) {
        let start = record.startedAt
        guard !waiting.contains(where: { $0.id == record.id }) else { return }
        // Already judged, or older than a run that is (it was still on the watch): it doesn't count any more.
        if let judgedUpTo, start <= judgedUpTo { return }
        let session: PlannedSession = if let stage = record.stageIndex {
            PlannedSession(place: Position(stage: min(max(0, stage), plan.lastStage), slot: record.sessionInStage ?? 1),
                           schedule: record.schedule)
        } else {
            planned(next(at: start).place)
        }
        let earlier = waiting.last { $0.start < start }?.start ?? judgedUpTo
        let run = WaitingRun(id: record.id, start: start, previous: earlier ?? (lastRun.flatMap { $0 < start ? $0 : nil }),
                             session: session, isOwn: record.stageIndex == nil)
        if let index = waiting.firstIndex(where: { $0.start > start }) {
            waiting[index].previous = start
            waiting.insert(run, at: index)
        } else {
            waiting.append(run)
        }
        lastRun = max(lastRun ?? start, start)
    }

    /// The check-in no longer moves the plan: a newer run was checked in first.
    public func isTooLate(_ id: UUID) -> Bool { !waiting.contains { $0.id == id } }

    /// The check-in of a run when a newer one was checked in already: it's saved, and the plan, its counts and the
    /// runner's choices stay as they are.
    public var tooLate: Proposal { Proposal(before: self, normal: self, offer: nil, rule: .olderRun, facts: nil) }

    /// As the run began: without it, and at that time (the reports' "before").
    public func before(_ id: UUID) -> PlanState {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return self }
        var state = self
        state.lastRun = waiting[index].previous
        state.waiting.removeSubrange(index...)
        return state
    }

    /// The free rules on one check-in.
    /// - Parameter openInjury: an injury note is open, with this check-in's complaints counted (`CoachNotes`).
    public func checkIn(_ record: SessionRecord, _ checkIn: CheckIn, openInjury: Bool) -> Proposal {
        guard let index = waiting.firstIndex(where: { $0.id == record.id }) else { return tooLate }
        var state = self
        let run = waiting[index]
        state.waiting.removeSubrange(...index)
        state.judgedUpTo = run.start
        // A break of 12 days or more starts the counts over.
        if GapRule.weeksBack(days: GapRule.days(since: run.previous, now: run.start)) > 0 { (state.back, state.ahead) = (0, 0) }
        var facts = state.measure(run, record, checkIn, openInjury: openInjury)
        let (rule, offer) = state.judge(run, record, &facts)
        return Proposal(before: self, normal: state, offer: offer, rule: rule, facts: facts)
    }

    private func measure(_ run: WaitingRun, _ record: SessionRecord, _ checkIn: CheckIn, openInjury: Bool) -> RunFacts {
        let runs = record.runs, stage = run.session.place.stage
        let nextStep = stage < plan.lastStage ? plan.session(plan.step(stage + 1)).schedule : nil
        return RunFacts(
            place: run.session.place, isOwn: run.isOwn, ran: runs.reduce(0, +), longest: runs.max() ?? 0,
            plannedRan: run.session.schedule.totalRunSeconds, plannedLongest: run.session.schedule.longestRun,
            nextRan: nextStep?.totalRunSeconds, nextLongest: nextStep?.longestRun,
            paused: record.pausedInRun ?? false, testAnswer: checkIn.testPassed,
            tough: checkIn.feeling == .tough || !checkIn.comfortable, complaint: checkIn.complaintScore, openInjury: openInjury,
            hoursSincePrevious: run.previous.map { RestRule.hours(from: $0, to: run.start) },
            rested: RestRule.isRested(previous: run.previous, next: run.start), back: back, ahead: ahead)
    }

    mutating func go(to session: PlannedSession, _ decision: Decision, _ reason: String, moved: Bool,
                     easyFrom: Date? = nil, retry: Position? = nil) {
        next = session
        (self.decision, self.reason, self.moved, self.easyFrom, self.retry) = (decision, reason, moved, easyFrom, retry)
    }

    private mutating func go(to place: Position, _ decision: Decision, _ reason: String, moved: Bool,
                             easyFrom: Date? = nil, retry: Position? = nil) {
        go(to: planned(place), decision, reason, moved: moved, easyFrom: easyFrom, retry: retry)
    }

    /// Where one run leads, in this order: complaints, done, a week back, skip ahead, repeat.
    private mutating func judge(_ run: WaitingRun, _ record: SessionRecord, _ facts: inout RunFacts) -> (FiredRule, Proposal.Offer?) {
        let place = run.session.place, stage = place.stage, role = plan.session(place).role
        // The runner keeps going back to the same session (a kept or repeated Easy): what follows it stays.
        let retry = role == .easy && next.place == place ? self.retry : nil
        kept = kept?.isManual == true ? kept : nil

        if facts.complaint > Complaint.goOn {
            (back, ahead, facts.back, facts.ahead) = (0, 0, 0, 0)
            complain(facts.complaint, at: place, role: role, isOwn: run.isOwn, retry: retry)
            return (.complaint, nil)
        }

        let enough = facts.least >= (stage == 0 ? Self.doneShareWeekOne : Self.doneShare)

        if role == .easy {
            if enough, !facts.tough, !facts.openInjury {
                let then = retry ?? plan.afterEasy(stage)
                let (decision, reason) = afterEasy(then, from: stage, isRetry: retry != nil)
                go(to: then, decision, reason, moved: true)
                return (.done, nil)
            }
            guard !run.isOwn else { return (.ownRunSmaller, nil) }
            let (rule, decision, reason) = again(role, facts, ranEnough: enough)
            go(to: place, decision, reason + " So this Easy comes once more.", moved: false, retry: retry)
            return (rule, nil)
        }

        let strong = facts.asMuchAsNextStep && !facts.tough && facts.rested && !facts.openInjury
        let ranEnough: Bool = switch role {
        // The goal run only when run whole; the test at 90 %, unless the watch saw a pause and the runner doesn't confirm.
        case .goal: facts.testAnswer ?? (!facts.paused && facts.least >= 1)
        case .test: facts.testAnswer == true || (enough && !facts.paused)
        default: (enough || strong) && !facts.tough
        }
        let done = ranEnough && facts.rested && !facts.openInjury
        guard done || !run.isOwn else { return (.ownRunSmaller, nil) }

        back = facts.most < Self.backShare ? back + 1 : 0
        ahead = strong ? ahead + 1 : 0
        (facts.back, facts.ahead) = (back, ahead)

        var rule: FiredRule
        if done {
            rule = moveOn(from: place, role: role, facts, run: run, strong: strong)
        } else {
            let (why, decision, reason) = again(role, facts, ranEnough: role.isTest ? ranEnough : enough || strong)
            rule = why
            if role == .settle {
                go(to: place, decision, reason + " So this session comes around again.", moved: false)
            } else {
                go(to: plan.easy(stage), decision, reason + " An Easy run first if you like, then the \(role.name) again.",
                   moved: false, easyFrom: run.start, retry: place)
            }
        }

        // A newer run is still waiting for its check-in: that one makes the offer, if any.
        guard waiting.isEmpty else { return (rule, nil) }
        var offer: Proposal.Offer?
        if back >= Self.inARow, stage > 0 {
            let target = plan.first(stage - 1)
            rule = .weekBack
            offer = .init(session: planned(target), decision: .weekBack,
                          reason: "Twice in a row you ran less than two thirds of the session. Going back to week \(target.stage + 1) "
                              + "gives you room to build up again. Rather try this one again? Tap Keep mine.")
        }
        if ahead >= Self.inARow, let target = plan.skipTarget(from: stage) {
            rule = .skipAhead
            offer = .init(session: planned(target), decision: .skipAhead,
                          reason: "Twice in a row you ran as much as the next week asks, and it felt fine. You can skip ahead to "
                              + "\(target.inWords). Rather take it step by step? Tap Keep mine.")
        }
        if offer != nil { (back, ahead) = (0, 0) }
        return (rule, offer)
    }

    /// Done, rested and nothing sore.
    private mutating func moveOn(from place: Position, role: SessionRole, _ facts: RunFacts, run: WaitingRun, strong: Bool) -> FiredRule {
        let stage = place.stage, week = plan.weeks[stage]
        let own = run.isOwn ? "Your own run counts for the plan. " : ""
        switch role {
        case .settle:
            let step = plan.session(plan.step(stage))
            go(to: plan.step(stage), .proceed, own + "Settle done, nice and steady. Next: this week's \(step.role.name), "
                + "\(step.schedule.summary).", moved: true)
        case .goal:
            go(to: place, .maintain, own + "30 minutes non-stop. You did it! Keep running it, steady and easy, and enjoy it.", moved: false)
        case .stretch where strong:
            let then = plan.afterEasy(stage)
            go(to: then, .advance, own + "That was as much as week \(stage + 2) asks! No Easy needed: on to \(then.inWords).", moved: true)
            return .strong
        default:
            let then = stage < plan.lastStage ? "start week \(stage + 2)" : "go on to the goal run"
            let praise = role != .test ? "Stretch done!" : facts.longest >= week.step.schedule.longestRun && !facts.paused
                ? "Test passed: \(week.step.schedule.longestRun / 60) minutes non-stop!" : "Test passed!"
            go(to: plan.easy(stage), .proceed, own + praise + " An Easy run next if you like, within \(OptionalEasy.days) days. "
                + "Run later, and you \(then).", moved: true, easyFrom: run.start)
        }
        return .done
    }

    private func afterEasy(_ then: Position, from stage: Int, isRetry: Bool) -> (Decision, String) {
        if isRetry { return (.proceed, "Easy done. Now the \(plan.session(then).role.name) again, with fresh legs.") }
        guard then.stage > stage else { return (.proceed, "Easy done. Next: the goal run, 30 minutes non-stop.") }
        return (.advance, "Week \(stage + 1) done. On to week \(then.stage + 1): \(plan.weeks[then.stage].focus.lowercased()).")
    }

    /// Why a session comes again, without a complaint.
    private func again(_ role: SessionRole, _ facts: RunFacts, ranEnough: Bool) -> (FiredRule, Decision, String) {
        if facts.openInjury {
            return (.injuryNote, .holdForInjury, "You mentioned something sore, so the step up waits until that has settled.")
        }
        guard ranEnough else {
            if role.isTest { return (.testNotYet, .repeatSession, "Not yet, and that's fine: it's a big step.") }
            let shortInAll = Double(facts.ran) * Double(facts.plannedLongest) <= Double(facts.longest) * Double(facts.plannedRan)
            return (.short, .repeatSession, shortInAll
                ? "You ran \(Self.minutes(facts.ran)) of the \(Self.minutes(facts.plannedRan)) minutes."
                : "Your longest run was \(Self.minutes(facts.longest)) of the \(Self.minutes(facts.plannedLongest)) minutes.")
        }
        if facts.tough, !role.isTest {
            return (.tough, .repeatSession, "That one felt hard. Repeating it lets your body catch up.")
        }
        return (.notRested, .restFirst, "Good run, but it came \(facts.hoursSincePrevious ?? 0) hours after the one before, and "
            + "tendons and muscles need about two days to recover.")
    }

    /// 960 → "16", 890 → "14:50"
    private static func minutes(_ seconds: Int) -> String {
        seconds % 60 == 0 ? "\(seconds / 60)" : Format.clock(seconds)
    }

    // MARK: Complaints

    /// Dirk, 2026-12-23. After a Settle, Stretch, test or own run: 3 = this week's Settle, 4 = the Easy of a week
    /// earlier, 5–6 = of two weeks earlier, 7+ = week 1. After an Easy: 3–4 = the same Easy, 5–6 = a week earlier,
    /// 7+ = week 1. Never optional.
    private mutating func complain(_ score: Int, at place: Position, role: SessionRole, isOwn: Bool, retry: Position?) {
        let asEasy = role == .easy && !isOwn
        let said = "Complaints of \(score) out of 10"
        if score >= 7 {
            return go(to: plan.first(0), .stepBack, said + ": back to week 1 to rebuild. Easy does it, and see a professional "
                + "if it doesn't settle.", moved: false)
        }
        if score == 3 {
            if asEasy {
                return go(to: place, .repeatSession, said + ": the same Easy again until it feels fine.", moved: false, retry: retry)
            }
            let target = afterThree(place, role: role)
            return go(to: target, .repeatSession, said + ", so \(target.inWords) next, until it feels fine.", moved: false)
        }
        let target = plan.easy(place.stage - (asEasy ? 0 : 1) - (score >= 5 ? 1 : 0))
        go(to: target, .stepBack, said + ", so the next run is week \(target.stage + 1)'s Easy. Back off now, build up again "
            + "once it's settled.", moved: false)
    }

    /// This week's Settle. Week 10 has none: week 9's Stretch, and after the goal run week 10's Stretch.
    private func afterThree(_ place: Position, role: SessionRole) -> Position {
        if let slot = plan.weeks[place.stage].slot(of: .settle) { return Position(stage: place.stage, slot: slot) }
        return role == .goal ? plan.step(place.stage) : plan.step(place.stage - 1)
    }
}

extension SessionRole {
    /// In a sentence: "the stretch", "the goal run".
    var name: String { self == .goal ? "goal run" : title.lowercased() }
}

extension Position {
    /// In a sentence: "week 5's Settle", "the goal run".
    var inWords: String { session.role == .goal ? "the goal run" : "week \(stage + 1)'s \(session.role.title)" }
}

extension SessionRecord {
    /// Seconds of every run, extra rounds included; exercise and walks never count.
    public var runs: [Int] { schedule.mergingClosingWalk(segments).filter { $0.kind == .run }.map(\.actual) }

    /// Whether the watch alone counts this test as done: 90 % of the week 6 test, all of the goal run, no pause.
    public var testDoneOnWatch: Bool {
        guard role == .test else { return ranWhole }
        return pausedInRun != true && Double(runs.max() ?? 0) >= PlanState.doneShare * Double(schedule.longestRun)
    }
}
