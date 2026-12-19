import Foundation

/// Spots a Stretch that went long because it felt good, as a sign the runner is ready to step up early (T2).
public enum EarlyStepUp {
    static func feltGood(_ outcome: SessionOutcome) -> Bool {
        outcome.deviations.contains(.runExtended) && outcome.reason(for: .runExtended) == .feltGood
    }

    /// Any sign the runner should not be pushed: complaints, an uncomfortable pace or a "Tough" rating.
    static func hadTrouble(_ outcome: SessionOutcome) -> Bool {
        guard let check = outcome.checkIn else { return false }
        return check.complaintScore > Complaint.goOn || !check.comfortable || check.feeling == .tough
    }

    /// A session of week `stage` counts toward an early step-up when enough runs (`ProgressionPlan.blocksNeeded`)
    /// reached the longest run of next week's step, with "Felt good".
    static func counts(_ outcome: SessionOutcome, stage: Int) -> Bool {
        guard feltGood(outcome), stage < ProgressionPlan.lastStage else { return false }
        return outcome.reached(ProgressionPlan.weeks[stage + 1].step.schedule.longestRun)
    }

    /// - Parameters:
    ///   - latest: the Stretch just run, with its week.
    ///   - window: the last sessions of the plan's weeks (`policy.earlyWindow`), oldest first: none may have
    ///     had trouble.
    static func isReady<C: Collection<(outcome: SessionOutcome, stage: Int)>>(
        _ latest: (outcome: SessionOutcome, stage: Int), window: C
    ) -> Bool {
        counts(latest.outcome, stage: latest.stage) && !window.contains(where: { hadTrouble($0.outcome) })
    }
}
