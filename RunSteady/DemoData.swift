import Foundation
import RunSteadyKit
import SwiftData

/// Sample history for Simulator demos and UI tests (launch argument `-demoSeed YES`).
///
/// Default: weeks 1 and 2 on the 10-week plan, the latest run (week 2's Easy, with an extra round) waiting for
/// its check-in. Variants:
/// - `-demoSameNext YES` (H9): the latest run is week 2's Settle, cut short, so the same session comes again and the
///   check-in ends with OK.
/// - `-demoOptionalEasy YES` (T3): week 2's Stretch was yesterday, checked in: Today shows the optional Easy
///   and until when it counts.
/// - `-demoAhead YES`: two runs in a row as much as week 3's Stretch, the latest waiting for its check-in: its card
///   offers to skip ahead to week 4.
/// - `-demoBack YES`: two runs in a row far too short: the card offers a week back.
/// - `-demoLate YES`: the run before the latest has no check-in either: once the latest is checked in, the older one
///   (from History) changes nothing.
/// - `-demoGapDays <n>`: the last run, checked in, was n days ago: welcome back (90 or more: after a long time).
/// - `-demoInjury YES`: an open injury note ("Tendons sore"): a 1 closes it at once, a 2 repeats the session once.
/// - `-demoTest YES` (T13): the latest run is week 6's test (14:10 non-stop), waiting for its check-in. With
///   `-demoTestShort YES`: it stopped after 10 minutes.
enum DemoData {
    /// `runs`: what each run took, when it wasn't as planned.
    private typealias Entry = (date: Date, stage: Int, session: Int, checkIn: CheckIn?, extra: Int, runs: [Int]?)

    @MainActor
    static func seed(into context: ModelContext) {
        let now = Date()
        let defaults = UserDefaults.standard
        let gap = Double(defaults.integer(forKey: "demoGapDays"))
        func ago(days: Double) -> Date { now.addingTimeInterval(-(days + gap) * 86_400) }
        let sameNext = defaults.bool(forKey: "demoSameNext")
        let optionalEasy = defaults.bool(forKey: "demoOptionalEasy")
        let ahead = defaults.bool(forKey: "demoAhead"), back = defaults.bool(forKey: "demoBack")
        let late = defaults.bool(forKey: "demoLate")
        let test = defaults.bool(forKey: "demoTest")
        func fine(_ feeling: Feeling = .okay) -> CheckIn { CheckIn(feeling: feeling, comfortable: true, complaint: 1) }

        // J4: planned runs at least 44 h after the run before them (any run), so each one counts.
        var entries: [Entry] = [
            (ago(days: 13.1), 0, 1, fine(), 0, nil),
            (ago(days: 11.0), 0, 2, CheckIn(feeling: .okay, comfortable: true, complaint: 3, note: "Left knee a bit stiff afterwards."), 0, nil),
            (ago(days: 9.1), 0, 2, fine(), 0, nil),
            (ago(days: 7.0), 0, 3, fine(.great), 0, nil),
            (ago(days: 5.1), 1, 1, fine(), 0, nil),
            (ago(days: 2.2), 1, 2, fine(.great), 0, nil),
            (ago(days: 0.03), 1, 3, gap > 0 ? fine() : nil, 1, nil),
        ]
        if sameNext {
            entries.removeLast(3)
            entries.append((ago(days: 0.03), 1, 1, nil, 0, [120, 120, 120, 120, 45]))
        } else if optionalEasy {
            entries.removeLast(2)
            entries.append((ago(days: 1.0), 1, 2, fine(.great), 0, nil))
        } else if ahead || back {
            // Week 3's Stretch, in week 2's sessions; or a minute here and there.
            let runs = ahead ? ProgressionPlan.weeks[2].step.schedule.runTargets.map { $0 + 5 } : [60, 60, 50]
            entries.removeLast(3)
            entries.append((ago(days: 2.2), 1, 1, fine(.great), 0, runs))
            entries.append((ago(days: 0.03), 1, ahead ? 2 : 1, nil, 0, runs))
        } else if late {
            entries.removeLast(2)
            entries.append((ago(days: 2.2), 1, 2, nil, 0, nil))
            entries.append((ago(days: 0.03), 1, 2, nil, 0, nil))
        } else if test {
            entries = [
                (ago(days: 8.1), 4, 2, fine(), 0, nil),
                (ago(days: 6.0), 4, 3, fine(.great), 0, nil),
                (ago(days: 3.9), 5, 1, fine(), 0, nil),
                (ago(days: 0.03), 5, 2, nil, 0, [defaults.bool(forKey: "demoTestShort") ? 600 : 850]),
            ]
        }
        // The plan at the last runs without a choice yet; the runs before them brought it there.
        let open = entries.firstIndex { $0.checkIn == nil } ?? entries.count - 1
        let first = back || ahead ? open - 1 : open
        var state = PlanState(at: Position(stage: entries[first].stage, slot: entries[first].session), decision: .advance,
                              reason: "That went well. On to the next session.", lastRun: entries[first - 1].date)
        for (index, entry) in entries.enumerated() {
            let record = makeRecord(date: entry.date, stage: entry.stage, session: entry.session, extraRounds: entry.extra, seed: index,
                                    runs: entry.runs)
            var dated = entry.checkIn
            dated?.date = entry.date.addingTimeInterval(3600)
            if index >= first {
                state.ran(record)
                if let dated {
                    state = state.checkIn(record, dated, openInjury: false).choosing(.use, at: entry.date.addingTimeInterval(3600))
                }
            }
            context.insert(StoredSession(record, checkIn: dated))
            // Resolved: an open one would hold the demo's step-ups (J3).
            if (dated?.complaintScore ?? 1) > Complaint.goOn, let note = dated?.note {
                let knee = CoachNote(text: note, kind: .injury, sessionID: record.id,
                                     date: entry.date.addingTimeInterval(3600))
                knee.isOpen = false
                context.insert(knee)
            }
        }
        if !test {
            // M10: a manual mix with an exercise block (playground strength). Below the plan's level (week 1 runs
            // while the plan is at week 2), so the rules ignore it and the demo's next sessions stay the same.
            // At least 44 h before the next planned run, so that one still counts (J4).
            let playground = Schedule(name: "My schedule", warmUp: 300, blocks: [
                .runWalk(rounds: 2, run: 60, walk: 120), .exercise(target: 300), .runWalk(rounds: 2, run: 90, walk: 120),
            ], coolDown: 300)
            let mix = makeRecord(date: ago(days: 4.1), schedule: playground, stage: nil, session: nil, extraRounds: 0, seed: 11)
            context.insert(StoredSession(mix, checkIn: CheckIn(feeling: .great, comfortable: true, complaint: 1,
                                                               date: ago(days: 4.1).addingTimeInterval(3600))))
        }
        // Older than three weeks without a mention: resolved on launch.
        context.insert(CoachNote(text: "Busy month at work, runs may slip.", kind: .life,
                                 sessionID: nil, date: ago(days: 25)))
        if defaults.bool(forKey: "demoInjury") {
            let tendons = CoachNote(text: "Tendons sore", kind: .injury, sessionID: nil, date: ago(days: 11))
            context.insert(tendons)
        }
        context.insert(StoredPlan(state))
        try? context.save()
    }

    /// DR5, UI tests (`-demoReports YES`): reports of the seeded check-ins, as if recorded then with the switch off.
    /// The oldest is just past the three weeks and goes at launch.
    @MainActor
    static func seedReports(into context: ModelContext) {
        guard UserDefaults.standard.bool(forKey: "demoReports") else { return }
        let stored = ((try? context.fetch(FetchDescriptor<StoredSession>(sortBy: [SortDescriptor(\.startedAt)]))) ?? [])
            .filter { $0.checkIn != nil }
        let sessions = stored.compactMap { s in s.record.map { ReportedSession(record: $0, checkIn: s.checkIn) } }
        for (index, session) in sessions.enumerated() {
            let final = index == 0 ? Date().addingTimeInterval(-22 * 86_400) : session.record.startedAt.addingTimeInterval(3700)
            var report = DiagnosticReport(run: session.record, checkIn: session.checkIn, chat: [],
                                          sessions: Array(sessions[...index]), settings: ReportSettings(), before: nil, startedAt: nil)
            report.finalizedAt = final
            let row = StoredReport(report, createdAt: final)
            row.finalizedAt = final
            context.insert(row)
        }
        try? context.save()
    }

    #if DEBUG
    /// `-seedHistory YES`: weeks 1 and 2 as run and checked in, in the real store when it's still empty, so a
    /// Simulator walkthrough of real check-ins can start at week 3. Not a demo: everything after it is real.
    @MainActor
    static func seedHistory(into context: ModelContext) {
        guard (try? context.fetchCount(FetchDescriptor<StoredSession>())) == 0 else { return }
        var last = Date.now
        for (index, days) in [13.0, 11, 9, 7, 5, 3].enumerated() {
            let date = Date().addingTimeInterval(-days * 86_400)
            last = date
            let record = makeRecord(date: date, stage: index / 3, session: index % 3 + 1, extraRounds: 0, seed: 0)
            context.insert(StoredSession(record, checkIn: CheckIn(feeling: .okay, comfortable: true, complaint: 1,
                                                                   date: date.addingTimeInterval(3600))))
        }
        try? context.fetch(FetchDescriptor<StoredPlan>()).forEach(context.delete)
        context.insert(StoredPlan(PlanState(at: Position(stage: 2, slot: 1), decision: .advance,
                                            reason: "Week 2 went well. On to week 3.", lastRun: last)))
        try? context.save()
    }
    #endif

    static func makeRecord(date: Date, stage: Int, session: Int, extraRounds: Int, seed: Int, runs: [Int]? = nil) -> SessionRecord {
        makeRecord(date: date, schedule: ProgressionPlan.session(stage: stage, slot: session).schedule, stage: stage, session: session,
                   extraRounds: extraRounds, seed: seed, runs: runs)
    }

    static func makeRecord(date: Date, schedule: Schedule, stage: Int?, session: Int?, extraRounds: Int,
                           seed: Int, runs: [Int]? = nil) -> SessionRecord {
        var segments: [SegmentRecord] = []
        var distance = 0.0
        var n = seed * 7 + 3
        func jitter(_ range: Int) -> Int { n = (n * 31 + 17) % 97; return n % 3 == 0 ? n % range : 0 }
        func add(_ kind: SegmentKind, _ round: Int, _ target: Int, speed: Double) {
            let actual = target + jitter(kind == .walk ? 40 : 22)
            segments.append(SegmentRecord(kind: kind, round: round, target: target, actual: actual))
            distance += Double(actual) * speed
        }
        func speed(_ kind: SegmentKind) -> Double {
            switch kind {
            case .run: 2.35
            case .walk: 1.55
            case .exercise: 0.15
            case .warmUp: 1.45
            case .coolDown: 1.35
            }
        }
        add(.warmUp, 0, schedule.warmUp, speed: 1.45)
        // The plan's runs, walks and exercise blocks, then (as the watch offers it) a walk after the last run,
        // and any extra rounds of the last run-walk block.
        // With `runs`: exactly those, and walks between them.
        if let runs {
            for (index, seconds) in runs.enumerated() {
                if index > 0 { add(.walk, index, schedule.walkTarget(round: index) ?? schedule.extraWalk, speed: 1.55) }
                segments.append(SegmentRecord(kind: .run, round: index + 1, target: schedule.runTarget(round: index + 1) ?? schedule.extraRun,
                                              actual: seconds))
                distance += Double(seconds) * 2.35
            }
        } else {
            for segment in schedule.intervalSegments { add(segment.kind, segment.round, segment.target, speed: speed(segment.kind)) }
        }
        for round in schedule.rounds...(schedule.rounds + extraRounds) where runs == nil {
            if round > schedule.rounds { add(.run, round, schedule.extraRun, speed: 2.35) }
            if schedule.extraWalk > 0 { add(.walk, round, schedule.extraWalk, speed: 1.55) }
        }
        add(.coolDown, 0, schedule.coolDown, speed: 1.35)
        // As the watch records it (G7): the walk after the last run is cool-down.
        return SessionRecord(startedAt: date, schedule: schedule, stageIndex: stage, sessionInStage: session,
                             segments: schedule.mergingClosingWalk(segments), distanceMeters: distance, averageHeartRate: Double(124 + (seed * 5) % 11))
    }
}
