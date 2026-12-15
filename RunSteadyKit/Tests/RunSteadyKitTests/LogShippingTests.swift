import Foundation
import Testing
@testable import RunSteadyKit

private struct Entry: Hashable {
    let t: Date
    let m: String
}

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private func ago(hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
private func entry(_ hoursAgo: Double, _ m: String = "x") -> Entry { Entry(t: ago(hours: hoursAgo), m: m) }

/// H14: logs and traces go out once; what went out is dropped once it's older than 2 days.
@Suite struct LogShippingTests {
    @Test func withoutAMarkEverythingIsNew() {
        let entries = [entry(3), entry(2), entry(1)]
        #expect(LogShipping.new(entries, time: \.t, after: nil) == entries)
    }

    @Test func onlyEntriesAfterTheMarkAreNew() {
        let entries = [entry(3, "a"), entry(2, "b"), entry(1, "c")]
        #expect(LogShipping.new(entries, time: \.t, after: ago(hours: 2)) == [entry(1, "c")])
    }

    @Test func newestTimeIsTheMarkForWhatWasSent() {
        #expect(LogShipping.newestTime([entry(3), entry(1), entry(2)], time: \.t) == ago(hours: 1))
        #expect(LogShipping.newestTime([Entry](), time: \.t) == nil)
    }

    @Test func aMarkOnlyMovesForward() {
        #expect(LogShipping.advance(ago(hours: 1), to: ago(hours: 2)) == ago(hours: 1))
        #expect(LogShipping.advance(ago(hours: 2), to: ago(hours: 1)) == ago(hours: 1))
        #expect(LogShipping.advance(nil, to: ago(hours: 2)) == ago(hours: 2))
        #expect(LogShipping.advance(ago(hours: 2), to: nil) == ago(hours: 2))
    }

    @Test func dropsOnlySentEntriesOlderThanTwoDays() {
        let oldSent = entry(72, "old sent")
        let recentSent = entry(24, "recent sent")
        let entries = [oldSent, recentSent, entry(0.5, "new")]
        // Sent up to 12 h ago: the 3-day-old one goes, the 1-day-old one stays (too recent).
        #expect(LogShipping.kept(entries, time: \.t, sentUpTo: ago(hours: 12), now: now) == [recentSent, entry(0.5, "new")])
    }

    @Test func unsentEntriesStayHoweverOld() {
        let entries = [entry(100, "old"), entry(50, "older than 2 days, unsent")]
        // Only sent up to 120 h ago, so nothing here was sent.
        #expect(LogShipping.kept(entries, time: \.t, sentUpTo: ago(hours: 120), now: now) == entries)
        #expect(LogShipping.kept(entries, time: \.t, sentUpTo: nil, now: now) == entries)
    }

    @Test func mergeAppendsAndDropsExactDuplicates() {
        let existing = [entry(3, "a"), entry(2, "b")]
        let received = [entry(2, "b"), entry(1, "c")]
        #expect(LogShipping.merged(existing, received, time: \.t) == [entry(3, "a"), entry(2, "b"), entry(1, "c")])
    }

    @Test func mergeKeepsTimeOrder() {
        let existing = [entry(3, "a"), entry(1, "c")]
        let received = [entry(2, "b")]
        #expect(LogShipping.merged(existing, received, time: \.t).map(\.m) == ["a", "b", "c"])
    }

    @Test func mergeKeepsSameTimeDifferentMessage() {
        let merged = LogShipping.merged([entry(1, "a")], [entry(1, "b")], time: \.t)
        #expect(merged.count == 2)
    }

    @Test func tracesNotSentYetGoOut() {
        let names = ["RunSteady-trace-20261213-081500.jsonl", "RunSteady-trace-20261214-090000.jsonl"]
        #expect(LogShipping.unsentTraces(names, sent: ["RunSteady-trace-20261213-081500.jsonl"])
                == ["RunSteady-trace-20261214-090000.jsonl"])
    }

    @Test func traceStartComesFromItsName() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        let start = LogShipping.traceStart("RunSteady-trace-20261213-081530.jsonl", timeZone: calendar.timeZone)
        #expect(start == calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 8, minute: 15, second: 30)))
        #expect(LogShipping.traceStart("something-else.jsonl", timeZone: calendar.timeZone) == nil)
    }

    @Test func sentTracesOlderThanTwoDaysAreDeleted() {
        let utc = TimeZone(identifier: "UTC")!
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        f.timeZone = utc
        f.locale = Locale(identifier: "en_US_POSIX")
        let old = "RunSteady-trace-\(f.string(from: ago(hours: 60))).jsonl"
        let recent = "RunSteady-trace-\(f.string(from: ago(hours: 30))).jsonl"
        let oldUnsent = "RunSteady-trace-\(f.string(from: ago(hours: 90))).jsonl"
        let toDelete = LogShipping.expiredTraces([old, recent, oldUnsent], sent: [old, recent], now: now, timeZone: utc)
        #expect(toDelete == [old])
    }

    @Test func marksForgetTracesThatAreGone() {
        var marks = LogMarks(sentUpTo: ago(hours: 1), sentTraces: ["a.jsonl", "b.jsonl"])
        marks.forgetTraces(except: ["b.jsonl", "c.jsonl"])
        #expect(marks.sentTraces == ["b.jsonl"])
    }

    @Test func marksDecodeWhenEmpty() throws {
        let marks = try JSONDecoder().decode(LogMarks.self, from: Data("{}".utf8))
        #expect(marks == LogMarks())
    }
}
