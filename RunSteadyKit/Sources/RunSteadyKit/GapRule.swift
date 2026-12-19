import Foundation

/// The plan the watch runs after a break, or after the optional Easy's window (T3), worked out on the watch
/// itself (F15).
public struct GapAdjustment: Hashable, Sendable {
    public var plan: ActivePlan
    public var gapDays: Int
    public var decision: Decision
    public var reason: String

    public init(plan: ActivePlan, gapDays: Int, decision: Decision, reason: String) {
        self.plan = plan
        self.gapDays = gapDays
        self.decision = decision
        self.reason = reason
    }

    /// A break, as opposed to an optional Easy that dropped: "Welcome back" on the watch.
    public var isWelcomeBack: Bool { decision == .repeatAfterGap || decision == .stepBackAfterGap }
}

/// Repeat or step back after days without a run. Shared by the phone (`ProgressionRules`) and the
/// watch, so both reach the same plan from the same inputs.
public enum GapRule {
    /// Whole days from `start` to `now`, with `DayCount`'s 4 hours' grace (T3): "n days" from n × 24 − 4 h.
    /// 0 without a start.
    public static func days(since start: Date?, now: Date) -> Int {
        guard let start else { return 0 }
        return max(0, Int((now.timeIntervalSince(start) + DayCount.grace) / 86_400))
    }

    /// Where the watch starts its gap clock: the last run, or the moment the runner last decided
    /// about the plan on the phone (accepting or declining a step-back), whichever is later.
    /// So a step-back already taken on the phone is not taken twice.
    public static func clockStart(lastSession: Date?, planDecidedAt: Date?) -> Date? {
        [lastSession, planDecidedAt].compactMap { $0 }.max()
    }

    /// "6 days", "2 weeks"
    public static func describe(days: Int) -> String {
        days < 14 ? "\(days) day\(days == 1 ? "" : "s")" : "\(days / 7) weeks"
    }

    /// The place after `gapDays` without a run, or nil when the gap changes nothing.
    static func apply(stage: Int, slot: Int, decision: Decision, gapDays: Int,
                      policy: ProgressionPolicy) -> (stage: Int, slot: Int, decision: Decision, reason: String)? {
        if gapDays >= policy.stepBackTwoAfterDays {
            return (max(0, stage - 2), 1, .stepBackAfterGap,
                    "It's been \(gapDays) days. Stepping back two weeks rebuilds safely.")
        }
        if gapDays >= policy.stepBackAfterDays {
            return (max(0, stage - 1), 1, .stepBackAfterGap,
                    "It's been \(gapDays) days. Stepping back a week keeps your knees happy.")
        }
        if gapDays >= policy.repeatAfterDays, [.proceed, .advance, .advanceFromManual, .easySkipped].contains(decision),
           let previous = ProgressionPlan.previous(Position(stage: stage, slot: slot)) {
            return (previous.stage, previous.slot, .repeatAfterGap,
                    "It's been \(gapDays) days, so repeat the last session before moving on.")
        }
        return nil
    }

    /// The watch's plan after a break or the optional Easy's window. nil when nothing changes, and always nil
    /// for a manual schedule.
    /// - Parameters:
    ///   - decision: why the phone chose `plan`; when missing it is inferred from the position
    ///     (session 1 of a later week = a step-up, later sessions = on track).
    ///   - optionalEasy: the phone's (or the watch's own) optional Easy, when `plan` is one (T3).
    ///   - since: start of the gap clock (`clockStart`).
    public static func adjust(_ plan: ActivePlan, decision: Decision?, optionalEasy: OptionalEasy? = nil,
                              since: Date?, now: Date,
                              policy: ProgressionPolicy = .standard) -> GapAdjustment? {
        guard plan.stageIndex != nil else { return nil }
        let gap = days(since: since, now: now)
        var current = plan
        var known = decision
        var dropped: OptionalEasy?
        if let easy = optionalEasy, plan.role == .easy, easy.next.stageIndex != nil,
           easy.drops(now: now) {
            current = easy.next
            known = .easySkipped
            dropped = easy
        }
        guard let stage = current.stageIndex, let session = current.sessionInStage else { return nil }
        let inferred = known ?? (session > 1 ? .proceed : stage > 0 ? .advance : .start)
        if let result = apply(stage: stage, slot: session, decision: inferred, gapDays: gap, policy: policy) {
            let adjusted = ActivePlan(Suggestion(stageIndex: result.stage, sessionInStage: result.slot,
                                                 decision: result.decision, reason: result.reason))
            guard adjusted != plan else { return nil }
            return GapAdjustment(plan: adjusted, gapDays: gap, decision: result.decision, reason: result.reason)
        }
        guard let dropped, current != plan else { return nil }
        return GapAdjustment(plan: current, gapDays: gap, decision: .easySkipped,
                             reason: dropped.reason)
    }
}
