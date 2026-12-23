import Foundation
import Testing
@testable import RunSteadyKit

private let hour: TimeInterval = 3600
/// A Monday, 07:00 UTC.
private let monday = Date(timeIntervalSince1970: 1_799_996_400)

/// Runs and check-ins one after the other, the way the app makes them. Codes as in the golden set ("4X").
private struct Journey {
    var state: PlanState
    var time = monday
    var openInjury = false

    /// Standing at `code`, the run before it checked in two days before Monday.
    init(at code: String) {
        state = PlanState(at: Position(code: code), lastRun: monday.addingTimeInterval(-48 * hour))
    }

    /// A run `hours` after the last one, without its check-in. `runs` in minutes.
    @discardableResult
    mutating func run(_ code: String, _ runs: [Double]? = nil, own: Schedule? = nil, after hours: Double = 48, paused: Bool = false) -> SessionRecord {
        time = (state.lastRun ?? monday).addingTimeInterval(hours * hour)
        let record = SessionRecord.run(at: time, Position(code: code), runs: runs?.map { Int($0 * 60) }, own: own, paused: paused)
        state.ran(record)
        return record
    }

    func proposal(_ record: SessionRecord, c: Int = 1, feel: Feeling = .okay, passed: Bool? = nil) -> Proposal {
        var check = CheckIn(feeling: feel, comfortable: true, complaint: c)
        check.testPassed = passed
        return state.checkIn(record, check, openInjury: openInjury)
    }

    /// Checks in on `record` and taps. The answer as the golden set writes it.
    @discardableResult
    mutating func check(_ record: SessionRecord, c: Int = 1, feel: Feeling = .okay, passed: Bool? = nil, tap: PlanChoice = .ignored) -> String {
        let proposal = proposal(record, c: c, feel: feel, passed: passed)
        let now = time.addingTimeInterval(hour)
        state = proposal.choosing(tap, at: now)
        return proposal.suggestion(at: now).goldenCode
    }

    @discardableResult
    mutating func good(_ code: String, _ runs: [Double]? = nil, after hours: Double = 48) -> String { check(run(code, runs, after: hours)) }

    /// `days` after the last run.
    func next(days: Double) -> String { state.next(at: state.lastRun!.addingTimeInterval(days * 24 * hour)).goldenCode }
    func active(days: Double) -> String { state.active(at: state.lastRun!.addingTimeInterval(days * 24 * hour)).goldenCode }
}

private extension Position {
    /// The runs of its session, in minutes.
    var minutes: [Double] { session.schedule.runTargets.map { Double($0) / 60 } }
}

@Suite struct PlanStateTests {
    @Test func aNewRunnerStartsAtWeekOne() {
        let state = PlanState()
        #expect(state.active(at: monday) == .initial)
        #expect(state.next(at: monday).decision == .start)
        #expect(state.forWatch.table.isEmpty)
    }

    @Test func itSurvivesStorageAndMissingKeys() throws {
        var journey = Journey(at: "3X")
        journey.good("3X")
        journey.run("3E")
        #expect(try JSONDecoder().decode(PlanState.self, from: JSONEncoder().encode(journey.state)) == journey.state)
        let small = #"{"next":{"place":{"stage":3,"slot":1},"schedule":{"name":"A","warmUp":0,"blocks":[],"coolDown":0}},"fromTheFuture":1}"#
        let state = try JSONDecoder().decode(PlanState.self, from: Data(small.utf8))
        #expect(state.plan == .standard && state.waiting.isEmpty && state.moved)
    }

    /// The session to run may differ from the plan session it stands in for (CI5); a run is judged against what it ran.
    @Test func aVariantKeepsItsOwnScheduleAndPlace() {
        var journey = Journey(at: "8X")
        var variant = Position(code: "8X").session.schedule
        variant.blocks = [.runWalk(rounds: 1, run: 1200, walk: 0)]
        journey.state.next.schedule = variant
        let next = journey.state.next(at: monday)
        #expect(next.schedule == variant && next.goldenCode == "8X")
        #expect(journey.state.active(at: monday).schedule == variant)
        let time = monday.addingTimeInterval(48 * hour)
        let ran = SessionRecord(startedAt: time, schedule: variant, stageIndex: 7, sessionInStage: 2,
                                segments: [.init(kind: .run, round: 1, target: 1200, actual: 1200)], distanceMeters: 0, averageHeartRate: nil)
        journey.state.ran(ran)
        let proposal = journey.state.checkIn(ran, CheckIn(feeling: .okay, comfortable: true, complaint: 1), openInjury: false)
        // 20 of 20 minutes, though only two thirds of week 8's Stretch.
        #expect(proposal.rule == .done)
    }

    // MARK: Check-ins

    @Test func withoutACheckInTheRunStays() {
        var journey = Journey(at: "4S")
        let run = journey.run("4S")
        #expect(journey.next(days: 1) == "4S" && journey.next(days: 8) == "4S")
        #expect(journey.state.next(at: journey.time).decision == .awaitingCheckIn)
        #expect(journey.next(days: 12) == "3S" && journey.next(days: 24) == "2S" && journey.next(days: 100) == "1S")
        // However late.
        #expect(journey.check(run) == "4X")
    }

    @Test func theSameRunArrivesTwice() {
        var journey = Journey(at: "4S")
        let run = journey.run("4S")
        journey.state.ran(run)
        #expect(journey.state.waiting.count == 1)
        journey.check(run)
        let after = journey.state
        journey.state.ran(run)
        #expect(journey.state == after)
    }

    /// Two unchecked runs: the older one's check-in, after the newer one's, is saved only.
    @Test func aLateCheckInOnAnOlderRunChangesNothing() {
        var journey = Journey(at: "4S")
        let older = journey.run("4S", [1, 1])
        let newer = journey.run("4S")
        #expect(journey.check(newer) == "4X")
        let state = journey.state
        #expect(state.isTooLate(older.id))
        let proposal = journey.proposal(older, c: 8)
        #expect(proposal.rule == .olderRun && proposal.normal == state && proposal.offer == nil)
        #expect(proposal.suggestion(at: journey.time).reason.contains("newer run"))
        #expect(journey.check(older, c: 8) == "4X")
        #expect(journey.state == state)
    }

    /// In order, both count; the newer one still holds the plan.
    @Test func theOlderRunCheckedInFirstCounts() {
        var journey = Journey(at: "4S")
        let older = journey.run("4S"), newer = journey.run("4S")
        #expect(!journey.state.isTooLate(older.id))
        #expect(journey.check(older) == "4S")
        #expect(journey.state.next(at: journey.time).decision == .awaitingCheckIn)
        #expect(journey.check(newer) == "4X")
    }

    /// A run that was still on the watch when a newer one was checked in.
    @Test func anOlderRunThatArrivesLateDoesntCount() {
        var journey = Journey(at: "4S")
        journey.good("4S")
        let state = journey.state
        journey.state.ran(.run(at: monday.addingTimeInterval(-24 * hour), Position(code: "4S")))
        #expect(journey.state == state)
    }

    @Test func beforeARunIsThePlanAsItBegan() {
        var journey = Journey(at: "4S")
        let state = journey.state
        let run = journey.run("4S")
        #expect(journey.state.before(run.id) == state)
    }

    // MARK: Choices

    @Test func keepMineOnTheStepUpKeepsTheSessionAndTheOffer() {
        var journey = Journey(at: "3E")
        journey.check(journey.run("3E"), tap: .keep)
        #expect(journey.active(days: 1) == "3E" && journey.next(days: 1) == "4S")
        // The kept session goes back after a break too.
        #expect(journey.active(days: 7) == "3E" && journey.active(days: 12) == "2S")
        #expect(journey.check(journey.run("3E"), tap: .use) == "4S")
        #expect(journey.active(days: 1) == "4S")
    }

    @Test func ownScheduleStaysUntilThePlanIsUsed() {
        let own = Schedule(name: "Own", warmUp: 300, run: 60, walk: 60, rounds: 4, coolDown: 300)
        var journey = Journey(at: "4S")
        journey.state.kept = ActivePlan(schedule: own)
        #expect(journey.active(days: 30) == "own")
        let run = journey.run("4S", own: own)
        #expect(journey.proposal(run).rule == .ownRunSmaller)
        #expect(journey.check(run) == "4S")
        #expect(journey.active(days: 1) == "own")
        #expect(journey.state.forWatch.plan.schedule == own && journey.state.forWatch.table.isEmpty)
        journey.check(journey.run("4S", own: own), tap: .use)
        #expect(journey.active(days: 1) == "4S")
        journey.check(journey.run("4S"), tap: .own(own))
        #expect(journey.active(days: 1) == "own" && journey.next(days: 1) == "4X")
    }

    // MARK: Counts

    private let short: [Double] = [1, 1, 1, 1]

    @Test func aBetterRunBetweenResetsTheCountBack() {
        var journey = Journey(at: "4S")
        #expect(journey.good("4S", short) == "4S")
        #expect(journey.good("4S", [4, 4, 4]) == "4S") // 75 %: not done, but no shorter than two thirds
        #expect(journey.good("4S", short) == "4S")
        #expect(journey.good("4S", short) == "3S/4S")
    }

    @Test func easiesNeitherAddNorReset() {
        var journey = Journey(at: "4X")
        #expect(journey.good("4X", short) == "4E>4X")
        #expect(journey.good("4E") == "4X")
        #expect(journey.good("4X", short) == "3S/4E>4X")
    }

    @Test(arguments: [3, 4]) func aComplaintResetsTheCounts(_ score: Int) {
        var journey = Journey(at: "4S")
        journey.good("4S", short)
        #expect(journey.state.back == 1)
        journey.check(journey.run("4S"), c: score)
        #expect(journey.state.back == 0 && journey.state.ahead == 0)
    }

    @Test func aBreakOfTwelveDaysResetsTheCountsAWeekOffDoesnt() {
        let strong = Position(code: "4X").minutes
        for (days, answer) in [(7.0, "5S/4S"), (12.0, "4S")] {
            var journey = Journey(at: "3S")
            journey.good("3S", strong)
            #expect(journey.state.ahead == 1)
            #expect(journey.good("3X", strong, after: days * 24) == answer, "\(days) days")
        }
    }

    @Test func eitherChoiceResetsTheCounts() {
        for tap in [PlanChoice.use, .keep, .ignored] {
            var journey = Journey(at: "4S")
            journey.good("4S", short)
            #expect(journey.check(journey.run("4S", short), tap: tap) == "3S/4S")
            #expect(journey.state.back == 0)
            #expect(journey.active(days: 1) == (tap == .use ? "3S" : "4S"))
        }
    }

    @Test func aStrongButToughRunResetsAhead() {
        var journey = Journey(at: "3S")
        let strong = Position(code: "4X").minutes
        journey.good("3S", strong)
        journey.check(journey.run("3X", strong), feel: .tough)
        #expect(journey.state.ahead == 0)
    }

    // MARK: Tests and complaints

    @Test func theTestAtNinetyPercent() {
        for (minutes, paused, passed, answer) in [(13.5, false, nil, "6E>7S"), (13.4, false, nil, "6E>6T"), (15, true, nil, "6E>6T"),
                                                  (15, true, true, "6E>7S"), (15, false, false, "6E>7S")] as [(Double, Bool, Bool?, String)] {
            var journey = Journey(at: "6T")
            #expect(journey.check(journey.run("6T", [minutes], paused: paused), feel: .tough, passed: passed) == answer, "\(minutes)")
        }
    }

    @Test func theGoalRunOnlyWhenRunWhole() {
        for (minutes, passed, decision) in [(30, nil, .maintain), (28, nil, .repeatSession), (28, true, .maintain),
                                            (30, false, .repeatSession)] as [(Double, Bool?, Decision)] {
            var journey = Journey(at: "10G")
            journey.check(journey.run("10G", [minutes]), passed: passed)
            #expect(journey.state.decision == decision, "\(minutes)")
        }
    }

    /// Dirk's table, 2026-12-23.
    @Test(arguments: [
        ("5S", [3: "5S", 4: "4E", 5: "3E", 6: "3E", 7: "1S", 10: "1S"]), ("5X", [3: "5S", 4: "4E", 5: "3E", 6: "3E", 7: "1S"]),
        ("6T", [3: "6S", 4: "5E", 6: "4E", 8: "1S"]), ("5E", [3: "5E", 4: "5E", 5: "4E", 6: "4E", 7: "1S"]),
        ("1S", [3: "1S", 4: "1E", 6: "1E", 7: "1S"]), ("10X", [3: "9X", 4: "9E", 5: "8E"]), ("10G", [3: "10X", 4: "9E", 5: "8E", 9: "1S"]),
        ("10E", [3: "10E", 5: "9E"]),
    ] as [(String, [Int: String])])
    func theComplaintTable(code: String, answers: [Int: String]) {
        for (score, answer) in answers {
            var journey = Journey(at: code)
            journey.openInjury = score >= CoachNotes.opensNote
            #expect(journey.check(journey.run(code), c: score) == answer, "\(code), \(score)")
            // Never optional: it's still there after the Easy's 3 days.
            #expect(journey.next(days: 4) == answer)
        }
    }

    /// Own runs follow the table as a Settle, also in the Easy's place.
    @Test func aComplaintAfterAnOwnRunInTheEasysPlace() {
        let own = Position(code: "3E").session.schedule
        for (score, answer) in [3: "3S", 4: "2E", 5: "1E"] {
            var journey = Journey(at: "3X")
            journey.good("3X")
            #expect(journey.check(journey.run("3E", own: own), c: score) == answer)
        }
    }

    // MARK: Days off

    @Test func theEasyDropsAfterThreeDays() {
        var journey = Journey(at: "3X")
        #expect(journey.good("3X") == "3E>4S")
        #expect(journey.next(days: 3.16) == "3E>4S" && journey.next(days: 3.17) == "4S")
        #expect(journey.next(days: 5.8) == "4S" && journey.next(days: 5.84) == "3X")
        #expect(journey.next(days: 12) == "3S" && journey.next(days: 36) == "1S")
    }

    /// RF5: what the watch looks up is what the phone shows, at every hour.
    @Test func theWatchsTableSaysWhatThePhoneSays() {
        var journeys: [Journey] = []
        for code in ["1S", "1X", "3S", "3X", "3E", "6T", "8X", "9X", "10X", "10E", "10G"] {
            var good = Journey(at: code), sore = Journey(at: code), short = Journey(at: code), unchecked = Journey(at: code), kept = Journey(at: code)
            good.good(code)
            sore.check(sore.run(code), c: 5)
            short.good(code, [2])
            unchecked.run(code)
            kept.check(kept.run(code), tap: .keep)
            journeys += [good, sore, short, unchecked, kept]
        }
        for journey in journeys {
            let state = journey.state
            let (plan, _, _) = state.forWatch
            let info = PlanInfo(state, decidedAt: journey.time.addingTimeInterval(hour), zones: nil)
            for hours in stride(from: 1.0, through: 24 * 130, by: 5) {
                let now = state.lastRun!.addingTimeInterval(hours * hour)
                let pick = WatchPick(plan: plan, info: info, lastRun: nil, now: now)
                let phone = state.active(at: now)
                #expect(pick.plan == phone, "\(plan.title), \(hours) h: \(pick.source)")
                if state.kept == nil { #expect((pick.optionalEasy != nil) == (state.next(at: now).optionalEasy != nil)) }
            }
        }
    }

    @Test func welcomeBackAfterABreak() {
        let own = ActivePlan(schedule: Schedule(name: "Own", warmUp: 0, run: 60, walk: 60, rounds: 3, coolDown: 0))
        var journey = Journey(at: "4S")
        journey.good("4S")
        func after(_ days: Double) -> Suggestion? { journey.state.afterBreak(at: journey.time.addingTimeInterval(days * 24 * hour)) }
        #expect(after(5) == nil)
        #expect(after(7)?.goldenCode == "4S" && after(14)?.reason.contains("2 weeks") == true && after(95)?.goldenCode == "1S")
        // A kept session steps back from its own place.
        journey.state.kept = ActivePlan(Suggestion(Position(code: "3E"), decision: .proceed, reason: ""))
        #expect(after(7) == nil && after(14)?.goldenCode == "2S")
        journey.state.kept = own
        #expect(after(95) == nil)
    }

    @Test func breaksAreNamed() {
        #expect([6, 13, 14, 25, 89, 90, 200].map { GapRule.describe(days: $0) }
            == ["6 days", "13 days", "2 weeks", "3 weeks", "12 weeks", "3 months", "6 months"])
        #expect(GapRule.days(since: monday, now: monday.addingTimeInterval(140 * hour)) == 6)
        #expect(GapRule.days(since: monday, now: monday.addingTimeInterval(139.9 * hour)) == 5)
    }

    // MARK: Texts and trace

    @Test func everyAnswerSaysWhy() {
        var journey = Journey(at: "4S")
        let run = journey.run("4S", [4, 4, 4])
        let proposal = journey.proposal(run)
        #expect(proposal.suggestion(at: journey.time).reason == "You ran 12 of the 16 minutes. So this session comes around again.")
        let trace = proposal.trace(at: journey.time)
        #expect(trace.rule == .short && trace.proposer == .rules && trace.facts?.ran == 720 && trace.facts?.plannedRan == 960)
        journey.openInjury = true
        #expect(journey.proposal(run, c: 2).rule == .injuryNote)
        #expect(journey.proposal(run, c: 5).rule == .complaint)
        var soon = Journey(at: "4S")
        let early = soon.run("4S", after: 24)
        #expect(soon.proposal(early).rule == .notRested)
        #expect(soon.proposal(early).normal.reason.contains("24 hours"))
        #expect(soon.proposal(early, feel: .tough).rule == .tough)
    }

    @Test func theTestQuestion() {
        let test = SessionRecord.run(at: monday, Position(code: "6T"), runs: [850])
        #expect(CheckInQuestions.test(test) == "That was the week 6 test. Did you run the 15 minutes non-stop? 13:30 or more is enough. "
            + "Your watch counted 14:10, without a pause.")
        let goal = SessionRecord.run(at: monday, Position(code: "10G"), paused: true)
        #expect(CheckInQuestions.test(goal) == "That was the goal run. Did you run the whole 30 minutes? Your watch counted 30:00, with a pause.")
    }
}

/// Skip ahead needs no check of its own: it stays within CI4's Middle limits in every week, with and without the Easies.
@Suite struct SkipAheadLimitTests {
    @Test(arguments: 1...9, [true, false]) func staysWithinTheMiddleLimits(week: Int, easies: Bool) throws {
        var history: [(day: Double, runs: [Double])] = []
        func ran(_ runs: [Double]) { history.append(((history.last?.day ?? -2) + 2, runs)) }
        func plan(_ position: Position) -> [Double] { position.minutes }
        let table = TrainingPlan.standard
        for earlier in max(1, week - 2)..<week {
            for slot in 1...3 where easies || !table.isEasy(Position(stage: earlier - 1, slot: slot)) { ran(plan(Position(stage: earlier - 1, slot: slot))) }
        }
        // Twice as much as next week's step, no more.
        var journey = Journey(at: "\(week)S")
        let strong = plan(table.step(week))
        journey.good("\(week)S", strong)
        ran(strong)
        journey.good(table.step(week - 1).goldenCode, strong)
        ran(strong)
        journey.state.lastRun = nil
        let target = try #require(table.skipTarget(from: week - 1))
        let next = plan(target)

        let recent = history.filter { $0.day > history.last!.day + 2 - 14 }
        let longest = recent.flatMap(\.runs).max()!
        #expect(next.max()! <= longest * (longest < 10 ? 1.5 : 1.335), "longest \(longest) → \(next.max()!)")
        let weeks = recent.map { start in recent.filter { $0.day >= start.day && $0.day < start.day + 7 } }
        let busiest = weeks.max { $0.flatMap(\.runs).reduce(0, +) < $1.flatMap(\.runs).reduce(0, +) }!
        let before = busiest.flatMap(\.runs).reduce(0, +)
        let with = recent.suffix(busiest.count - 1).flatMap(\.runs).reduce(0, +) + next.reduce(0, +)
        #expect(with <= before * 1.45, "\(before) → \(with) min a week")
        #expect(next.reduce(0, +) <= 45)
    }

    @Test func theTargets() {
        #expect((0..<9).map { TrainingPlan.standard.skipTarget(from: $0)!.goldenCode }
            == ["3S", "4S", "5S", "6S", "6T", "8S", "9S", "10X", "10G"])
        #expect(TrainingPlan.standard.skipTarget(from: 9) == nil)
    }
}

/// RF5: the watch looks up its session; it has no rules.
@Suite struct WatchPickTests {
    private func pick(_ state: PlanState, decidedAt: Date, lastRun: SessionRecord?, days: Double) -> WatchPick {
        WatchPick(plan: state.forWatch.plan, info: PlanInfo(state, decidedAt: decidedAt, zones: nil), lastRun: lastRun,
                  now: monday.addingTimeInterval(days * 24 * hour))
    }

    @Test func aRunThePhoneDoesntKnowStays() {
        let state = PlanState(at: Position(code: "4S"), lastRun: monday.addingTimeInterval(-14 * 24 * hour))
        // Two weeks off: the table stepped back to week 3, and that ran.
        let decided = monday.addingTimeInterval(-13 * 24 * hour)
        let before = pick(state, decidedAt: decided, lastRun: nil, days: 0)
        #expect(before.plan.goldenCode == "3S" && before.source == "after 12 days" && before.daysOff == 14)
        let run = SessionRecord.run(at: monday, Position(code: "3S"))
        let after = pick(state, decidedAt: decided, lastRun: run, days: 1)
        #expect(after.plan.goldenCode == "3S" && after.source == "last run again" && after.daysOff == nil)
        // The phone has it now, not checked in: its own plan and table.
        var known = state
        known.ran(run)
        #expect(pick(known, decidedAt: monday.addingTimeInterval(2 * hour), lastRun: run, days: 1).source == "plan")
    }

    /// A new phone app without history: what it says goes.
    @Test func aPlanMadeAfterTheRunWins() {
        let run = SessionRecord.run(at: monday, Position(code: "5S"))
        #expect(pick(PlanState(), decidedAt: monday.addingTimeInterval(5 * hour), lastRun: run, days: 1).plan == .initial)
    }

    @Test func theEasyAndItsEnd() {
        var state = PlanState(at: Position(code: "3X"), lastRun: monday.addingTimeInterval(-48 * hour))
        let run = SessionRecord.run(at: monday, Position(code: "3X"))
        state.ran(run)
        state = state.checkIn(run, CheckIn(feeling: .okay, comfortable: true, complaint: 1), openInjury: false).normal
        let decided = monday.addingTimeInterval(hour)
        #expect(pick(state, decidedAt: decided, lastRun: run, days: 2).optionalEasy?.next.goldenCode == "4S")
        let later = pick(state, decidedAt: decided, lastRun: run, days: 4)
        #expect(later.plan.goldenCode == "4S" && later.source == "Easy dropped" && later.daysOff == nil)
    }

    @Test func anOwnScheduleAlwaysStays() {
        let own = ActivePlan(schedule: Schedule(name: "Own", warmUp: 0, run: 60, walk: 60, rounds: 3, coolDown: 0))
        let run = SessionRecord.run(at: monday, Position(code: "5S"))
        #expect(WatchPick(plan: own, info: nil, lastRun: run, now: monday.addingTimeInterval(1e7)).plan == own)
    }
}

/// The update from v0.8.9: the old rules run once over the history, then the state takes over.
@Suite struct FirstStateTests {
    private typealias Past = (record: SessionRecord, checkIn: CheckIn?, settled: Bool)

    private func past(_ code: String, day: Double, c: Int? = 1, feel: Feeling = .okay, settled: Bool = true, runs: [Int]? = nil) -> Past {
        (SessionRecord.run(at: monday.addingTimeInterval(day * 24 * hour), Position(code: code), runs: runs),
         c.map { CheckIn(feeling: feel, comfortable: true, complaint: $0) }, settled)
    }

    private func state(_ sessions: [Past], active: String = "1S", declined: Bool = false, injury: Bool = false) -> PlanState {
        PlanState(migrating: sessions, active: ActivePlan(schedule: Position(code: active).session.schedule, stageIndex: Position(code: active).stage,
                                                          sessionInStage: Position(code: active).slot), declined: declined, hasOpenInjury: injury)
    }

    private func answer(_ state: PlanState, day: Double) -> String { state.next(at: monday.addingTimeInterval(day * 24 * hour)).goldenCode }

    @Test func thePlanGoesOnWhereItWas() {
        let week = [past("3S", day: 0), past("3X", day: 2), past("3E", day: 4)]
        #expect(answer(state([]), day: 0) == "1S")
        #expect(answer(state([week[0]]), day: 1) == "3X")
        let stretch = state(Array(week[...1]))
        #expect(answer(stretch, day: 3) == "3E>4S" && answer(stretch, day: 6) == "4S")
        #expect(answer(state(week), day: 5) == "4S")
        #expect(answer(state(week), day: 17) == "3S")
        #expect(answer(state(week, injury: true), day: 5) == "3E")
        #expect(answer(state([week[0], past("3X", day: 2, feel: .tough)]), day: 3) == "3E>3X")
        #expect(answer(state([past("4S", day: 0, c: 5)]), day: 1) == "2E")
    }

    @Test func onlyTheLatestRunCanStillWait() {
        // Older runs counted without a check-in, and stay counted.
        let waiting = state([past("3S", day: 0, c: nil), past("3X", day: 2, c: nil)])
        #expect(waiting.waiting.count == 1 && answer(waiting, day: 3) == "3X")
        // Answered, but no choice yet: the new rules make the card again.
        let answered = past("3X", day: 2, settled: false)
        let open = state([past("3S", day: 0), answered])
        #expect(open.checkIn(answered.record, answered.checkIn!, openInjury: false).suggestion(at: answered.record.startedAt).goldenCode == "3E>4S")
    }

    @Test func whatTheRunnerKeptStays() {
        let week = [past("3S", day: 0), past("3X", day: 2), past("3E", day: 4)]
        let now = monday.addingTimeInterval(5 * 24 * hour)
        #expect(state(week, active: "3E", declined: true).active(at: now).goldenCode == "3E")
        #expect(state(week, active: "3E").active(at: now).goldenCode == "4S")
        let own = ActivePlan(schedule: Schedule(name: "Own", warmUp: 0, run: 60, walk: 60, rounds: 3, coolDown: 0))
        let manual = PlanState(migrating: week, active: own, declined: false, hasOpenInjury: false)
        #expect(manual.active(at: now) == own && answer(manual, day: 5) == "4S")
    }

    @Test func theCountsStartAtZero() {
        let state = state([past("4S", day: 0, runs: [60]), past("4S", day: 2, runs: [60])])
        #expect(state.back == 0 && state.ahead == 0)
    }
}
