import Foundation

/// What a device has already sent of its diagnostics (H14): log entries up to a time, and trace files
/// by name. Phone: what the share sheet completed. Watch: what the phone confirmed receiving.
/// Stored next to the log files.
public struct LogMarks: Codable, Equatable, Sendable {
    /// Time of the newest entry that went out.
    public var sentUpTo: Date?
    /// Trace file names that went out.
    public var sentTraces: Set<String>

    public init(sentUpTo: Date? = nil, sentTraces: Set<String> = []) {
        self.sentUpTo = sentUpTo
        self.sentTraces = sentTraces
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sentUpTo = try c.decodeIfPresent(Date.self, forKey: .sentUpTo)
        sentTraces = try c.decodeIfPresent(Set<String>.self, forKey: .sentTraces) ?? []
    }

    /// Drops names of traces that no longer exist, so the set doesn't grow forever.
    public mutating func forgetTraces(except existing: some Sequence<String>) {
        sentTraces.formIntersection(existing)
    }
}

/// H14: every file a share or transfer brings is new. Pure rules; the apps store the marks and files.
public enum LogShipping {
    /// Sent entries and traces stay this long on the device, for its own diagnostics view.
    public static let keepSeconds: TimeInterval = 2 * 86_400

    /// Entries after `mark` (all of them without one).
    public static func new<E>(_ entries: [E], time: (E) -> Date, after mark: Date?) -> [E] {
        guard let mark else { return entries }
        return entries.filter { time($0) > mark }
    }

    /// The mark for a batch that went out: its newest entry time.
    public static func newestTime<E>(_ entries: [E], time: (E) -> Date) -> Date? {
        entries.map(time).max()
    }

    /// Marks only move forward: a late confirmation of an older batch must not resend newer entries.
    public static func advance(_ mark: Date?, to sent: Date?) -> Date? {
        [mark, sent].compactMap { $0 }.max()
    }

    /// The entries a device keeps: everything not yet sent, and sent ones from the last 2 days.
    public static func kept<E>(_ entries: [E], time: (E) -> Date, sentUpTo: Date?, now: Date) -> [E] {
        guard let sentUpTo else { return entries }
        let cutoff = now.addingTimeInterval(-keepSeconds)
        return entries.filter { time($0) > sentUpTo || time($0) >= cutoff }
    }

    /// `received` added to `existing`, exact duplicates dropped, in time order (stable for equal times).
    public static func merged<E: Hashable>(_ existing: [E], _ received: [E], time: (E) -> Date) -> [E] {
        var seen = Set(existing)
        var result = existing
        for entry in received where seen.insert(entry).inserted { result.append(entry) }
        return result.enumerated()
            .sorted { (time($0.element), $0.offset) < (time($1.element), $1.offset) }
            .map(\.element)
    }

    /// Trace names that haven't gone out yet, in the given order.
    public static func unsentTraces(_ names: [String], sent: Set<String>) -> [String] {
        names.filter { !sent.contains($0) }
    }

    /// The run's start, from a trace name like `RunSteady-trace-20261213-081530.jsonl` (device time zone).
    public static func traceStart(_ name: String, timeZone: TimeZone = .current) -> Date? {
        let prefix = "RunSteady-trace-", suffix = ".jsonl"
        guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return nil }
        let stamp = String(name.dropFirst(prefix.count).dropLast(suffix.count))
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        return formatter.date(from: stamp)
    }

    /// Traces that went out and started more than 2 days ago: safe to delete.
    public static func expiredTraces(_ names: [String], sent: Set<String>, now: Date,
                                     timeZone: TimeZone = .current) -> [String] {
        let cutoff = now.addingTimeInterval(-keepSeconds)
        return names.filter { name in
            guard sent.contains(name), let start = traceStart(name, timeZone: timeZone) else { return false }
            return start < cutoff
        }
    }
}
