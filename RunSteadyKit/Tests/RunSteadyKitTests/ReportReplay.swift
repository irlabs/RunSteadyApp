import Foundation
@testable import RunSteadyKit

/// DR7: runs today's rules again on a diagnostics report and compares them with what the app recorded. A difference
/// means a rule changed since, or a bug (or, with `olderSessions` > 0, that older history mattered).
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
        let run = report.run

        func add(_ what: String, _ recorded: String?, _ replayed: String?) {
            checks.append(Check(what: what, recorded: recorded ?? "none", replayed: replayed ?? "none"))
        }
        func rules(_ what: String, _ snapshot: PlanSnapshot?, on sessions: [ReportedSession]) {
            guard let snapshot else { return }
            let replayed = snapshot.replay(sessions)
            add("\(what): rules", Self.describe(snapshot.suggestion), Self.describe(replayed))
            add("\(what): next session", Self.describe(snapshot.next), Self.describe(ActivePlan(replayed)))
            let position = replayed.position
            add("\(what): progress", snapshot.position.title,
                Position(stage: position.stageIndex, slot: position.sessionInStage).title)
            // Reports from before DR9 don't have it.
            if let complete = snapshot.completePlan {
                add("\(what): complete plan", Self.describe(complete), Self.describe(.standard))
            }
            add("\(what): position(of: plan)", snapshot.planPosition?.title,
                ProgressionPlan.position(of: snapshot.plan.schedule)?.title)
        }

        rules("before", report.before, on: report.history.filter { $0.record.startedAt < run.startedAt })
        let ran = run.schedule.mergingClosingWalk(run.segments).filter { $0.kind == .run }.map(\.actual)
        add("run: position(of:ran:)", report.ranPosition?.title, ProgressionPlan.position(of: run.schedule, ran: ran)?.title)
        rules("offered", report.offered, on: report.allSessions)
        if let offered = report.offered, let proposed = report.proposed {
            let suggestion = offered.replay(report.allSessions)
            add("proposed: rules", Self.describe(proposed.suggestion), Self.describe(suggestion))
            // "Keep it easier" in this check-in dismissed the proposal: the card then confirms the plan.
            let card: NextChoice = offered.dismissedSuggestion == suggestion.key ? .confirm(offered.plan)
                : .after(suggestion, plan: offered.plan, hasOpenInjury: offered.hasOpenInjury)
            let replayed = ReportedCard(card, suggestion: suggestion)
            add("proposed: card", "\(proposed.kind.rawValue) \(Self.describe(proposed.plan))",
                "\(replayed.kind.rawValue) \(Self.describe(replayed.plan))")
            switch report.choice {
            case .useThis: add("accepted plan", report.accepted.map(Self.describe), Self.describe(ActivePlan(suggestion)))
            case .keepMine:
                let kept = offered.plan.isManual ? offered.plan : suggestion.alternative ?? offered.plan
                add("accepted plan", report.accepted.map(Self.describe), Self.describe(kept))
            case .ok: add("accepted plan", report.accepted.map(Self.describe), Self.describe(replayed.plan))
            case .ownSchedule, nil: break
            }
        }
        rules("after", report.after, on: report.allSessions)
        self.checks = checks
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
