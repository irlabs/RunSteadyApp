import Foundation

/// Spots runs that went long because they felt good, as a sign the runner is ready to step up early.
public enum EarlyStepUp {
    static func feltGood(_ outcome: SessionOutcome) -> Bool {
        outcome.deviations.contains(.runExtended) && outcome.reason(for: .runExtended) == .feltGood
    }

    /// Any sign the runner should not be pushed: soreness, an uncomfortable pace or a "Tough" rating.
    static func hadTrouble(_ outcome: SessionOutcome) -> Bool {
        guard let check = outcome.checkIn else { return false }
        return check.knee != .none || !check.comfortable || check.feeling == .tough
    }

    /// A session counts toward an early step-up (M8a) when enough runs (`ProgressionPlan.blocksNeeded`)
    /// reached next week's full run length with "Felt good". Smaller extensions lead to a taste instead.
    static func counts(_ outcome: SessionOutcome, stage: Int) -> Bool {
        guard feltGood(outcome), stage + 1 < ProgressionPlan.fiveK.count else { return false }
        return outcome.reached(ProgressionPlan.fiveK[stage + 1].schedule.longestRun, stage: stage)
    }

    /// The taste trigger (M8 (a)): enough runs reached halfway to the taste's longer run, with
    /// "Felt good", and nothing sore, uncomfortable or Tough.
    static func earnsTaste(_ outcome: SessionOutcome, stage: Int) -> Bool {
        guard feltGood(outcome), !hadTrouble(outcome), let halfway = ProgressionPlan.halfwayRun(of: stage) else { return false }
        return outcome.reached(halfway, stage: stage)
    }

    /// - Parameter window: the last sessions of the plan's weeks (`policy.earlyWindow`), oldest first,
    ///   each with the week it counted in.
    static func isReady<C: Collection<(outcome: SessionOutcome, stage: Int)>>(_ window: C, policy: ProgressionPolicy) -> Bool {
        window.filter { counts($0.outcome, stage: $0.stage) }.count >= policy.earlyCount
            && !window.contains(where: { hadTrouble($0.outcome) })
    }
}
