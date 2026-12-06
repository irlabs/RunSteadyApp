import Foundation
import Testing
@testable import RunSteadyKit

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// H6: the watch keeps a finished run until the phone confirms it, and resends it as a live message
/// when the phone comes back in reach (WatchConnectivity holds the queued copy while the phone is locked).
@Suite struct UnconfirmedRunsTests {
    private let a = UUID()
    private let b = UUID()

    @Test func aSentRunIsDueUntilConfirmed() {
        var runs = UnconfirmedRuns()
        runs.add(a, payload: Data([1]), at: t0)
        #expect(runs.due(now: t0.addingTimeInterval(60)).map(\.id) == [a])
        #expect(runs.contains(a))
        runs.confirm(a)
        #expect(!runs.contains(a))
        #expect(runs.due(now: t0.addingTimeInterval(60)).isEmpty)
        #expect(runs.isEmpty)
    }

    @Test func addingTheSameRunAgainKeepsOneEntryAndItsFirstSend() {
        var runs = UnconfirmedRuns()
        runs.add(a, payload: Data([1]), at: t0)
        runs.add(a, payload: Data([2]), at: t0.addingTimeInterval(30))
        let due = runs.due(now: t0.addingTimeInterval(60))
        #expect(due.count == 1)
        #expect(due.first?.firstSent == t0)
        #expect(due.first?.payload == Data([2]))
    }

    @Test func oldestFirst() {
        var runs = UnconfirmedRuns()
        runs.add(b, payload: Data(), at: t0.addingTimeInterval(10))
        runs.add(a, payload: Data(), at: t0)
        #expect(runs.due(now: t0.addingTimeInterval(60)).map(\.id) == [a, b])
    }

    @Test func givesUpAfterADay() {
        var runs = UnconfirmedRuns()
        runs.add(a, payload: Data(), at: t0)
        #expect(runs.due(now: t0.addingTimeInterval(UnconfirmedRuns.keepFor - 1)).count == 1)
        #expect(runs.due(now: t0.addingTimeInterval(UnconfirmedRuns.keepFor)).isEmpty)
        runs.dropExpired(now: t0.addingTimeInterval(UnconfirmedRuns.keepFor))
        #expect(runs.isEmpty)
    }

    @Test func givesUpAfterTooManyResends() {
        var runs = UnconfirmedRuns()
        runs.add(a, payload: Data(), at: t0)
        for _ in 0..<UnconfirmedRuns.maxResends { runs.resent(a) }
        #expect(runs.due(now: t0.addingTimeInterval(60)).isEmpty)
    }

    @Test func confirmingAnUnknownRunIsHarmless() {
        var runs = UnconfirmedRuns()
        runs.add(a, payload: Data(), at: t0)
        runs.confirm(b)
        #expect(runs.due(now: t0).map(\.id) == [a])
    }

    @Test func survivesStorage() throws {
        var runs = UnconfirmedRuns()
        runs.add(a, payload: Data([7, 8]), at: t0)
        runs.resent(a)
        let decoded = try JSONDecoder().decode(UnconfirmedRuns.self, from: JSONEncoder().encode(runs))
        #expect(decoded == runs)
    }
}
