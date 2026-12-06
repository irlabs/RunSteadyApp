import Foundation

/// H6: finished runs the phone hasn't confirmed yet (watch side). WatchConnectivity holds the queued
/// copy of a run while the phone is locked, so the check-in only came on unlock; a live message to a
/// reachable phone gets through while it's locked. The watch resends each run here when the phone comes
/// back in reach, until a reply confirms it. The phone drops copies it already has, so a resend after a
/// lost reply is harmless.
public struct UnconfirmedRuns: Codable, Hashable, Sendable {
    public struct Entry: Codable, Hashable, Sendable {
        public var id: UUID
        /// The encoded message, as first sent.
        public var payload: Data
        public var firstSent: Date
        public var resends: Int
    }

    /// After this long the queued copy has long arrived, or the run is not coming through this way.
    public static let keepFor: TimeInterval = 24 * 3600
    public static let maxResends = 10

    private var entries: [Entry] = []

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    public func contains(_ id: UUID) -> Bool { entries.contains { $0.id == id } }

    /// Sent (again): keeps the first send time.
    public mutating func add(_ id: UUID, payload: Data, at date: Date) {
        if let index = entries.firstIndex(where: { $0.id == id }) {
            entries[index].payload = payload
        } else {
            entries.append(Entry(id: id, payload: payload, firstSent: date, resends: 0))
        }
    }

    public mutating func confirm(_ id: UUID) {
        entries.removeAll { $0.id == id }
    }

    public mutating func resent(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].resends += 1
    }

    /// The runs to resend now, oldest first.
    public func due(now: Date) -> [Entry] {
        entries
            .filter { now.timeIntervalSince($0.firstSent) < Self.keepFor && $0.resends < Self.maxResends }
            .sorted { $0.firstSent < $1.firstSent }
    }

    public mutating func dropExpired(now: Date) {
        entries.removeAll { now.timeIntervalSince($0.firstSent) >= Self.keepFor || $0.resends >= Self.maxResends }
    }
}
