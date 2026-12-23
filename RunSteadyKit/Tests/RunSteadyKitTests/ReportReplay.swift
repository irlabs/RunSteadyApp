import Foundation
@testable import RunSteadyKit

/// DR7: runs today's rules again on a diagnostics report and compares them with what the app recorded. A difference
/// means a rule changed since, or a bug. It starts from the plan state saved in the report, never from the history.
///
/// On real reports, after `server/scripts/reports pull`:
///     REPORTS_DIR=$PWD/../reports swift test --filter ReportReplayFiles
struct ReportReplay {
    struct Check: Equatable {
        let what: String
        let recorded: String
        let replayed: String
        var same: Bool { recorded == replayed }
    }

    let report: DiagnosticReport
    let checks: [Check]
    var differences: [Check] { checks.filter { !$0.same } }

    init(_ report: DiagnosticReport) {
        self.report = report
        var checks: [Check] = []

        func add(_ what: String, _ recorded: String?, _ replayed: String?) {
            checks.append(Check(what: what, recorded: recorded ?? "none", replayed: replayed ?? "none"))
        }
        /// The rules again on the state as it was saved. Reports from before Phase RF have none: only the plan is checked.
        func rules(_ what: String, _ snapshot: PlanSnapshot?, _ proposal: Proposal? = nil) {
            guard let snapshot else { return }
            if let state = snapshot.fullState {
                let suggestion = proposal?.suggestion(at: snapshot.rulesNow) ?? state.next(at: snapshot.rulesNow)
                add("\(what): rules", Self.describe(snapshot.suggestion), Self.describe(suggestion))
                add("\(what): progress", snapshot.position.title, suggestion.whenIgnored.place.title)
                add("\(what): active session", Self.describe(snapshot.plan), Self.describe(state.active(at: snapshot.rulesNow)))
            }
            // Reports from before DR9 don't have it.
            if let complete = snapshot.completePlan {
                add("\(what): complete plan", Self.describe(complete), Self.describe(.standard))
            }
            add("\(what): position(of: plan)", snapshot.planPosition?.title,
                ProgressionPlan.position(of: snapshot.plan.schedule)?.title)
        }

        rules("before", report.before)
        add("run: position(of:ran:)", report.ranPosition?.title,
            ProgressionPlan.position(of: report.run.schedule, ran: report.run.runs)?.title)
        let proposal = report.checkIn.flatMap { checkIn in
            // The app also counts it as late while the newer run's card is still open.
            report.history.contains { $0.record.startedAt > report.run.startedAt && $0.checkIn != nil }
                ? report.offered?.fullState?.tooLate
                : report.offered?.fullState?.checkIn(report.run, checkIn, openInjury: report.offered?.hasOpenInjury ?? false)
        }
        rules("offered", report.offered, proposal)
        if let offered = report.offered, let proposal, let proposed = report.proposed {
            let suggestion = proposal.suggestion(at: offered.rulesNow)
            add("rule", report.trace.map(Self.describe), Self.describe(proposal.trace(at: offered.rulesNow)))
            // "Keep it easier" in this check-in dismissed the proposal: the card then confirms the plan. So does the
            // check-in of an older run.
            let card: NextChoice = offered.dismissedSuggestion == suggestion.key || proposal.rule == .olderRun ? .confirm(offered.plan)
                : .after(suggestion, plan: offered.plan, hasOpenInjury: offered.hasOpenInjury)
            let replayed = ReportedCard(card, suggestion: suggestion)
            add("proposed: card", "\(proposed.kind.rawValue) \(Self.describe(proposed.plan))",
                "\(replayed.kind.rawValue) \(Self.describe(replayed.plan))")
            let choice: PlanChoice? = switch report.choice {
            case .useThis: .use
            case .keepMine: .keep
            case .ok: .ok(replayed.plan)
            case .ownSchedule: report.accepted.map { .own($0.schedule) }
            case nil: report.accepted == nil ? nil : .ignored
            }
            if let choice {
                let state = proposal.choosing(choice, at: offered.rulesNow)
                add("accepted plan", report.accepted.map(Self.describe), Self.describe(state.active(at: offered.rulesNow)))
                add("state after", (report.after?.fullState).map(Self.describe), Self.describe(state))
            }
        }
        rules("after", report.after)
        self.checks = checks
    }

    static func describe(_ trace: RuleTrace) -> String {
        "\(trace.rule.rawValue) by \(trace.proposer.rawValue)" + (trace.facts.map { facts in
            " (\(facts.place.title), \(facts.ran)/\(facts.plannedRan) s, longest \(facts.longest)/\(facts.plannedLongest) s"
                + ", complaint \(facts.complaint)\(facts.tough ? ", tough" : "")\(facts.rested ? "" : ", not rested")"
                + "\(facts.openInjury ? ", injury note" : "")\(facts.paused ? ", paused" : ""), back \(facts.back), ahead \(facts.ahead))"
        } ?? "")
    }

    static func describe(_ state: PlanState) -> String {
        "\(state.next.place.title), \(state.next.schedule.summary) (\(state.decision.rawValue)\(state.moved ? ", moved" : ""))"
            + (state.easyFrom.map { ", Easy from \(Int($0.timeIntervalSince1970))" } ?? "") + (state.retry.map { ", then \($0.title) again" } ?? "")
            + ", back \(state.back), ahead \(state.ahead), \(state.waiting.count) waiting" + (state.kept.map { ", kept \(describe($0))" } ?? "")
    }

    static func describe(_ suggestion: Suggestion) -> String {
        let next = ActivePlan(suggestion)
        return "\(next.title) (\(suggestion.decision.rawValue))"
            + (suggestion.optionalEasy.map { ", optional until \(Int($0.until.timeIntervalSince1970)), then \($0.next.title)" } ?? "")
            + (suggestion.fallback.map { ", else \(describe($0))" } ?? "") + ": \(suggestion.reason)"
    }

    /// Every session, so any change shows; on one line.
    static func describe(_ plan: TrainingPlan) -> String {
        "version \(plan.version), \(plan.weeks.count) weeks: " + plan.weeks.map { week in
            "W\(week.week) " + week.sessions.map {
                "\($0.role.title) \($0.schedule.warmUp / 60)+[\($0.schedule.summary)]+\($0.schedule.coolDown / 60)"
            }.joined(separator: ", ")
        }.joined(separator: "; ")
    }

    static func describe(_ plan: ActivePlan) -> String { "\(plan.title), \(plan.schedule.summary)" }

    var text: String {
        var lines = ["\(report.day) \(report.sessionID.uuidString.lowercased().prefix(8)) \(report.run.role?.title ?? "own schedule"): "
            + (differences.isEmpty ? "same, \(checks.count) checks" : "\(differences.count) of \(checks.count) checks differ")]
        if report.olderSessions > 0 { lines.append("  \(report.olderSessions) older session(s) not in the report") }
        for check in checks {
            lines.append("  \(check.same ? "=" : "≠") \(check.what): \(check.recorded)")
            if !check.same { lines.append("      now \(check.replayed)") }
        }
        return lines.joined(separator: "\n")
    }
}
