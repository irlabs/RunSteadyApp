import Foundation
import RunSteadyKit
import SwiftData

/// Sample history for Simulator demos and UI tests (launch argument `-demoSeed YES`).
enum DemoData {
    @MainActor
    static func seed(into context: ModelContext) {
        let now = Date()
        func ago(days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

        // J4: planned runs at least 44 h after the run before them (any run), so each one counts.
        var entries: [(Date, Int, Int, CheckIn?, Int)] = [
            (ago(days: 13.1), 0, 1, CheckIn(feeling: .okay, comfortable: true, knee: .none), 0),
            (ago(days: 11.0), 0, 2, CheckIn(feeling: .okay, comfortable: true, knee: .mild, note: "Left knee a bit stiff afterwards."), 0),
            (ago(days: 9.1), 0, 2, CheckIn(feeling: .okay, comfortable: true, knee: .none), 0),
            (ago(days: 7.0), 0, 3, CheckIn(feeling: .great, comfortable: true, knee: .none), 0),
            (ago(days: 5.1), 1, 1, CheckIn(feeling: .okay, comfortable: true, knee: .none), 0),
            (ago(days: 2.2), 1, 2, CheckIn(feeling: .great, comfortable: true, knee: .none), 0),
            (ago(days: 0.03), 1, 3, nil, 1),
        ]
        // -demoSameNext YES (H9): the latest run is week 2 session 2 as planned, so the next session has
        // the same intervals and the check-in ends with an OK instead of a choice.
        let sameNext = UserDefaults.standard.bool(forKey: "demoSameNext")
        // -demoTasteOffer YES (M8): the latest run is week 2 session 2, checked in, with two runs kept going
        // to 2:40 because they felt good (past halfway to week 3's 3 min). Today offers a taste of week 3.
        let tasteOffer = UserDefaults.standard.bool(forKey: "demoTasteOffer")
        if sameNext || tasteOffer {
            entries.remove(at: entries.count - 2)
            entries[entries.count - 1] = (ago(days: 0.03), 1, 2,
                                          tasteOffer ? CheckIn(feeling: .great, comfortable: true, knee: .none) : nil, 0)
        }
        for (index, entry) in entries.enumerated() {
            let (date, stage, session, checkIn, extra) = entry
            var record = makeRecord(date: date, stage: stage, session: session, extraRounds: extra, seed: index)
            var dated = checkIn
            dated?.date = date.addingTimeInterval(3600)
            if tasteOffer, index == entries.count - 1 {
                for i in record.segments.indices where record.segments[i].kind == .run && record.segments[i].round <= 2 {
                    record.segments[i].actual = 160
                }
                dated?.reasons = [Deviation.Kind.runExtended.rawValue: .feltGood]
            }
            context.insert(StoredSession(record, checkIn: dated))
            // The taste needs no open injury note, so that demo leaves the old knee note out. Elsewhere it's
            // resolved: an open one would hold the demo's step-up to week 3 (J3).
            if !tasteOffer, checkIn?.knee == .mild, let note = checkIn?.note {
                let knee = CoachNote(text: note, kind: .injury, followUp: false, sessionID: record.id,
                                     date: date.addingTimeInterval(3600))
                knee.isOpen = false
                context.insert(knee)
            }
        }
        // M10: a manual mix with an exercise block (playground strength). Below the plan's level (week 1 runs
        // while the plan is at week 2), so the rules ignore it and the demo's next sessions stay the same.
        // At least 44 h before the next planned run, so that one still counts (J4).
        let playground = Schedule(name: "My schedule", warmUp: 300, blocks: [
            .runWalk(rounds: 2, run: 60, walk: 120), .exercise(target: 300), .runWalk(rounds: 2, run: 90, walk: 120),
        ], coolDown: 300)
        let mix = makeRecord(date: ago(days: 4.1), schedule: playground, stage: nil, session: nil, extraRounds: 0, seed: 11)
        context.insert(StoredSession(mix, checkIn: CheckIn(feeling: .great, comfortable: true, knee: .none,
                                                           date: ago(days: 4.1).addingTimeInterval(3600))))
        // Older than three weeks without a mention: resolved on launch.
        context.insert(CoachNote(text: "Busy month at work, runs may slip.", kind: .life, followUp: false,
                                 sessionID: nil, date: ago(days: 25)))
        context.insert(StoredPlan(ActivePlan(schedule: ProgressionPlan.fiveK[1].schedule, stageIndex: 1,
                                             sessionInStage: sameNext ? 2 : 3)))
        try? context.save()
    }

    static func makeRecord(date: Date, stage: Int, session: Int, extraRounds: Int, seed: Int) -> SessionRecord {
        makeRecord(date: date, schedule: ProgressionPlan.fiveK[stage].schedule, stage: stage, session: session,
                   extraRounds: extraRounds, seed: seed)
    }

    static func makeRecord(date: Date, schedule: Schedule, stage: Int?, session: Int?, extraRounds: Int,
                           seed: Int) -> SessionRecord {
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
        for segment in schedule.intervalSegments { add(segment.kind, segment.round, segment.target, speed: speed(segment.kind)) }
        for round in schedule.rounds...(schedule.rounds + extraRounds) {
            if round > schedule.rounds { add(.run, round, schedule.extraRun, speed: 2.35) }
            if schedule.extraWalk > 0 { add(.walk, round, schedule.extraWalk, speed: 1.55) }
        }
        add(.coolDown, 0, schedule.coolDown, speed: 1.35)
        // As the watch records it (G7): the walk after the last run is cool-down.
        return SessionRecord(startedAt: date, schedule: schedule, stageIndex: stage, sessionInStage: session,
                             segments: schedule.mergingClosingWalk(segments), distanceMeters: distance, averageHeartRate: Double(124 + (seed * 5) % 11))
    }
}
