import Foundation
import Testing
@testable import RunSteadyKit

/// J4: at least 48 hours between runs, start to start, with T3's 4 hours of grace.
@Suite struct RestRuleTests {
    /// Fixed calendar: Amsterdam, so the clock and the day boundaries don't depend on the machine.
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        return c
    }()

    /// 2026-12-14 is a Monday.
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test func graceCountsDaysFromTwentyHoursOn() {
        #expect(DayCount.passed(2, after: date(14, 7)) == date(16, 3))
        #expect(DayCount.passed(1, after: date(14, 7)) == date(15, 3))
    }

    @Test func restedFromFortyFourHours() {
        let previous = date(14, 7)
        #expect(RestRule.restedAt(after: previous) == date(16, 3))
        #expect(!RestRule.isRested(previous: previous, next: date(16, 2, 59)))
        #expect(RestRule.isRested(previous: previous, next: date(16, 3)))
        // T3's edge: 07:00 → two days later 03:30 is rested.
        #expect(RestRule.isRested(previous: previous, next: date(16, 3, 30)))
        #expect(RestRule.isRested(previous: nil, next: previous))
    }

    @Test func hoursBetweenRunsStartToStart() {
        #expect(RestRule.hours(from: date(17, 7, 20), to: date(18, 7, 0)) == 23)
    }

    // MARK: Rest line

    @Test func noLineOnceRested() {
        #expect(RestRule.line(lastRun: nil, now: date(14, 7), calendar: calendar) == nil)
        #expect(RestRule.line(lastRun: date(14, 7), now: date(16, 3), calendar: calendar) == nil)
        #expect(RestRule.line(lastRun: date(14, 7), now: date(20, 9), calendar: calendar) == nil)
    }

    @Test func onTheRunsDayItNamesTheWeekday() {
        // Ran Monday 07:00, rested Wednesday 03:00 (a Wednesday morning).
        #expect(RestRule.line(lastRun: date(14, 7), now: date(14, 9), calendar: calendar) == "Rest day • wait until Wednesday")
        #expect(RestRule.line(lastRun: date(14, 7), now: date(14, 23, 30), calendar: calendar) == "Rest day • wait until Wednesday")
    }

    @Test func theDayBeforeItSaysTomorrow() {
        #expect(RestRule.line(lastRun: date(14, 7), now: date(15, 12), calendar: calendar) == "Rest day • wait until tomorrow")
        // Across midnight: still Tuesday's evening until 05:00.
        #expect(RestRule.line(lastRun: date(14, 7), now: date(16, 0, 30), calendar: calendar) == "Rest day • wait until tomorrow")
    }

    @Test func openedBeforeFiveCountsAsTheEveningBefore() {
        // Wednesday 01:00 with rested Wednesday 03:00: still Tuesday night, so "tomorrow".
        #expect(RestRule.line(lastRun: date(14, 7), now: date(16, 1), calendar: calendar) == "Rest day • wait until tomorrow")
    }

    @Test func onTheRestedDayItNamesThePartOfTheDay() {
        // Rested Wednesday 11:00, 14:00, 20:00.
        #expect(RestRule.line(lastRun: date(14, 15), now: date(16, 6), calendar: calendar) == "Rest day • wait until this morning")
        #expect(RestRule.line(lastRun: date(14, 18), now: date(16, 6), calendar: calendar) == "Rest day • wait until this afternoon")
        #expect(RestRule.line(lastRun: date(15, 0), now: date(16, 6), calendar: calendar) == "Rest day • wait until this evening")
    }

    @Test func aRestedTimeBeforeFiveIsThatMorning() {
        // Ran Monday 07:00, rested Wednesday 03:00; Wednesday morning is a different day from Tuesday 23:00.
        #expect(RestRule.line(lastRun: date(14, 7), now: date(15, 23), calendar: calendar) == "Rest day • wait until tomorrow")
    }

    @Test func aRunAfterMidnightStillNamesTheDayItIsRestedOn() {
        // Ran Monday 00:30 (Sunday night by the 05:00 day), rested Tuesday 20:30.
        #expect(RestRule.line(lastRun: date(14, 0, 30), now: date(14, 1), calendar: calendar) == "Rest day • wait until Tuesday")
        #expect(RestRule.line(lastRun: date(14, 0, 30), now: date(14, 9), calendar: calendar) == "Rest day • wait until tomorrow")
    }
}

/// J4: the facts about recovery that code gives the coach.
@Suite struct RecoveryFactsTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func run(_ hours: Double, extra: Int = 0) -> RecoveryFacts.Run {
        RecoveryFacts.Run(start: t0.addingTimeInterval(hours * 3600), extraRounds: extra)
    }

    @Test func dirksTwoDaysInARow() {
        let facts = RecoveryFacts(run: run(47), earlier: [run(24, extra: 1), run(0)])
        #expect(facts.hoursSincePrevious == 23)
        #expect(!facts.rested)
        #expect(facts.runsLast7Days == 3)
        #expect(facts.shortRecovery)
        #expect(facts.cause == "two runs 23 hours apart, with 1 extra round")
    }

    @Test func restedRunsAreNoShortRecovery() {
        let facts = RecoveryFacts(run: run(96), earlier: [run(48, extra: 2), run(0)])
        #expect(facts.rested)
        #expect(!facts.shortRecovery)
        #expect(facts.cause == nil)
    }

    @Test func moreThanThreeRunsAWeekAreRunsCloseTogether() {
        let facts = RecoveryFacts(run: run(144), earlier: [run(96), run(48), run(0)])
        #expect(facts.rested)
        #expect(facts.runsLast7Days == 4)
        #expect(facts.shortRecovery)
        #expect(facts.cause == "4 runs in the last 7 days")
    }

    @Test func runsOlderThanAWeekDontCount() {
        let facts = RecoveryFacts(run: run(200), earlier: [run(10)])
        #expect(facts.runsLast7Days == 1)
    }

    @Test func firstRun() {
        let facts = RecoveryFacts(run: run(0), earlier: [])
        #expect(facts.hoursSincePrevious == nil)
        #expect(facts.rested)
        #expect(!facts.shortRecovery)
    }

    @Test func soreAfterAShortRecoveryLinksTheTwo() {
        let facts = RecoveryFacts(run: run(47), earlier: [run(24, extra: 1)])
        let text = facts.prompt(sore: true)
        #expect(text.contains("23 hours after the previous run"))
        #expect(text.contains("two runs 23 hours apart, with 1 extra round"))
        #expect(text.contains("likely"))
        #expect(!facts.prompt(sore: false).contains("Likely link"))
    }

    @Test func soreAfterAGoodRestHasNoLink() {
        let facts = RecoveryFacts(run: run(96), earlier: [run(48)])
        #expect(!facts.prompt(sore: true).contains("Likely link"))
    }
}
