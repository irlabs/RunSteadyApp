import Foundation
import Testing
@testable import RunSteadyKit

private let amsterdam: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
    return c
}()

/// 2026-06-10 (a Wednesday) at `hour:minute` in Amsterdam, plus `days`.
private func at(_ hour: Int, _ minute: Int = 0, days: Int = 0) -> Date {
    amsterdam.date(from: DateComponents(year: 2026, month: 6, day: 10 + days, hour: hour, minute: minute))!
}

/// K1/K3: one check-in reminder, two hours after the run, never at night.
@Suite struct ReminderRuleTests {
    @Test func twoHoursAfterADaytimeRun() {
        #expect(ReminderRule.remindAt(runEnd: at(10), calendar: amsterdam) == at(12))
    }

    @Test func earlyMorningRunLandsAfterSeven() {
        #expect(ReminderRule.remindAt(runEnd: at(5, 30), calendar: amsterdam) == at(7, 30))
    }

    @Test func sevenIsDaytime() {
        #expect(ReminderRule.remindAt(runEnd: at(5), calendar: amsterdam) == at(7))
    }

    @Test func justBeforeNineIsStillDaytime() {
        #expect(ReminderRule.remindAt(runEnd: at(18, 59), calendar: amsterdam) == at(20, 59))
    }

    @Test func eveningRunMovesToEightNextMorning() {
        #expect(ReminderRule.remindAt(runEnd: at(19), calendar: amsterdam) == at(8, days: 1))
        #expect(ReminderRule.remindAt(runEnd: at(20, 30), calendar: amsterdam) == at(8, days: 1))
    }

    @Test func lateNightRunPastMidnightMovesToEightThatMorning() {
        // 23:30 + 2 h = 01:30 the next day → 08:00 that same (next) day, not a day later.
        #expect(ReminderRule.remindAt(runEnd: at(23, 30), calendar: amsterdam) == at(8, days: 1))
    }

    @Test func nightRunMovesToEightThatMorning() {
        #expect(ReminderRule.remindAt(runEnd: at(3), calendar: amsterdam) == at(8))
    }

    @Test func followsTheCalendarsTimeZone() {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        // 10:00 in Amsterdam (summer) is 17:00 in Tokyo; +2 h = 19:00 there: daytime.
        #expect(ReminderRule.remindAt(runEnd: at(10), calendar: tokyo) == at(12))
        // 13:00 in Amsterdam is 20:00 in Tokyo; +2 h = 22:00 there → 08:00 Tokyo = 01:00 Amsterdam.
        #expect(ReminderRule.remindAt(runEnd: at(13), calendar: tokyo) == at(1, days: 1))
    }

    @Test func acrossDaylightSavingChange() {
        // 2026-10-25: clocks go back at 03:00 in Amsterdam. Run ends 23:00 on the 24th.
        let end = amsterdam.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 23))!
        let eight = amsterdam.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 8))!
        #expect(ReminderRule.remindAt(runEnd: end, calendar: amsterdam) == eight)
    }

    /// Lowercase, as the relay sends them (its apns-collapse-id becomes the identifier, K4): a
    /// local notification and a push for the same run then share an identifier.
    @Test func identifiersPerRunMatchTheRelay() {
        let id = UUID(uuidString: "6E1C2B9A-0000-4000-8000-00000000000A")!
        #expect(ReminderRule.identifier(for: id) == "reminder-6e1c2b9a-0000-4000-8000-00000000000a")
        #expect(ReminderRule.promptIdentifier(for: id) == "6e1c2b9a-0000-4000-8000-00000000000a")
    }

    @Test func runIDFromAnIdentifier() {
        let id = UUID(uuidString: "6E1C2B9A-0000-4000-8000-00000000000A")!
        #expect(ReminderRule.runID(inPromptIdentifier: "6e1c2b9a-0000-4000-8000-00000000000a") == id)
        #expect(ReminderRule.runID(inPromptIdentifier: id.uuidString) == id) // older, uppercase
        #expect(ReminderRule.runID(inPromptIdentifier: "reminder-6e1c2b9a-0000-4000-8000-00000000000a") == nil)
    }
}
