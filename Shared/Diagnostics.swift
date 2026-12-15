import Foundation
import os
import RunSteadyKit
import SwiftUI

/// One line of the diagnostics log. Stored as JSON lines in the app container.
struct DiagEntry: Codable, Hashable, Identifiable {
    /// Time, device ("phone"/"watch"), category, message.
    let t: Date
    let d: String
    let c: String
    let m: String
    var id: String { "\(t.timeIntervalSince1970)-\(d)-\(c)-\(m.hashValue)" }
}

/// Device diagnostics for the Phase 0 spike, kept in the app (hidden) for later device checks.
/// Everything goes to `os.Logger` (subsystem "RunSteady", for Console.app when tethered) and to a
/// capped JSON-lines file, so a test can be read back on the device or shared afterwards.
enum Diag {
    #if os(iOS)
    static let device = "phone"
    #else
    static let device = "watch"
    #endif

    private static let phaseLock = NSLock()
    nonisolated(unsafe) private static var _phase = "launching"
    /// Last known app state ("foreground", "background", …), readable from any thread.
    static var phase: String {
        get { phaseLock.withLock { _phase } }
        set { phaseLock.withLock { _phase = newValue } }
    }

    static func log(_ category: String, _ message: String) {
        Logger(subsystem: "RunSteady", category: category).notice("\(message, privacy: .public)")
        // Whole milliseconds, as the file stores them, so the H14 marks compare the same after a relaunch.
        let now = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 * 1000).rounded(.down) / 1000)
        DiagStore.shared.append(DiagEntry(t: now, d: device, c: category, m: message))
    }

    /// "1.4 s" for a delay since `date`, or "?" when the sender gave no time.
    static func delay(since date: Date?, now: Date = .now) -> String {
        guard let date else { return "?" }
        return String(format: "%.1f s", now.timeIntervalSince(date))
    }
}

/// A log file ready to go out, and the time of its newest entry (the mark once it's delivered, H14).
struct LogBatch {
    let url: URL
    let upTo: Date?
    let count: Int
}

/// What a device has sent (H14), stored next to the logs. `log`: own entries and trace names
/// (phone: shared from the share sheet; watch: confirmed by the phone). `watchLog`: phone only, the
/// entries of its copy of the watch log that were shared.
private struct DiagMarks: Codable {
    var log = LogMarks()
    var watchLog = LogMarks()
}

/// The log file (and, on the phone, the entries received from the watch).
///
/// H14: shares and transfers carry only what's new since the last one that got through, in a uniquely
/// named file, so moving an AirDrop into `logs/` never overwrites. Sent entries and traces are dropped
/// once they are older than 2 days (`LogShipping`); unsent ones stay (up to the cap).
final class DiagStore: ObservableObject, @unchecked Sendable {
    static let shared = DiagStore()
    static let cap = 2_000

    @Published private(set) var entries: [DiagEntry] = []
    /// Phone only: the watch's entries, merged from every log it sent.
    @Published private(set) var watchEntries: [DiagEntry] = []

    let fileURL: URL
    let watchFileURL: URL
    private let marksURL: URL
    /// Run traces: on the phone the ones the watch sent, on the watch its own (`RunTrace`).
    let traceDirectory: URL
    private let queue = DispatchQueue(label: "RunSteady.diagnostics")
    private var buffer: [DiagEntry] = []
    private var watchBuffer: [DiagEntry] = []
    private var marks = DiagMarks()

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(DiagStore.formatter.string(from: date))
        }
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            return DiagStore.formatter.date(from: s) ?? .distantPast
        }
        return d
    }()
    nonisolated(unsafe) static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private init() {
        let dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        fileURL = dir.appendingPathComponent("diagnostics-\(Diag.device).jsonl")
        watchFileURL = dir.appendingPathComponent("diagnostics-watch-received.jsonl")
        marksURL = dir.appendingPathComponent("diagnostics-marks.json")
        #if os(iOS)
        traceDirectory = dir.appendingPathComponent("watch-traces", isDirectory: true)
        #else
        traceDirectory = dir.appendingPathComponent("traces", isDirectory: true)
        #endif
        try? FileManager.default.createDirectory(at: traceDirectory, withIntermediateDirectories: true)
        buffer = Self.read(fileURL)
        watchBuffer = Self.read(watchFileURL)
        if let data = try? Data(contentsOf: marksURL), let saved = try? JSONDecoder().decode(DiagMarks.self, from: data) {
            marks = saved
        }
        queue.sync { pruneSent(now: .now) }
        entries = buffer
        watchEntries = watchBuffer
    }

    func append(_ entry: DiagEntry) {
        queue.async { [self] in
            buffer.append(entry)
            if buffer.count > Self.cap + 200 {
                buffer.removeFirst(buffer.count - Self.cap)
                Self.write(buffer, to: fileURL)
            } else if let line = Self.line(entry) {
                Self.appendLine(line, to: fileURL)
            }
            publish(buffer)
        }
    }

    func clear() {
        queue.async { [self] in
            buffer = []
            try? FileManager.default.removeItem(at: fileURL)
            publish(buffer)
        }
    }

    // MARK: Sending only what's new (H14)

    /// This device's entries since the last batch that got through, in a new file; nil when there are none.
    /// Phone: `RunSteady-phone-log-<epoch>.jsonl`, watch: `RunSteady-watch-log-<epoch>.jsonl`.
    func newLog() -> LogBatch? {
        queue.sync { batch(LogShipping.new(buffer, time: \.t, after: marks.log.sentUpTo), device: Diag.device) }
    }

    /// The device's own entries up to `upTo` went out (share completed / transfer confirmed).
    func markLogSent(upTo: Date?) {
        queue.async { [self] in
            marks.log.sentUpTo = LogShipping.advance(marks.log.sentUpTo, to: upTo)
            pruneSent(now: .now)
            publish(buffer)
        }
    }

    /// Traces that haven't gone out yet, newest first.
    var unsentTraces: [URL] {
        let sent = queue.sync { marks.log.sentTraces }
        let all = traces
        let names = Set(LogShipping.unsentTraces(all.map(\.lastPathComponent), sent: sent))
        return all.filter { names.contains($0.lastPathComponent) }
    }

    func markTracesSent(_ names: [String]) {
        guard !names.isEmpty else { return }
        queue.async { [self] in
            marks.log.sentTraces.formUnion(names)
            pruneSent(now: .now)
            DispatchQueue.main.async { self.objectWillChange.send() }
        }
    }

    /// Run traces, newest first.
    var traces: [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: traceDirectory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Drops sent entries and traces older than 2 days, and saves the marks. On `queue`.
    private func pruneSent(now: Date) {
        let keptOwn = LogShipping.kept(buffer, time: \.t, sentUpTo: marks.log.sentUpTo, now: now)
        if keptOwn.count != buffer.count {
            buffer = keptOwn
            Self.write(buffer, to: fileURL)
        }
        let keptWatch = LogShipping.kept(watchBuffer, time: \.t, sentUpTo: marks.watchLog.sentUpTo, now: now)
        if keptWatch.count != watchBuffer.count {
            watchBuffer = keptWatch
            Self.write(watchBuffer, to: watchFileURL)
            let snapshot = watchBuffer
            DispatchQueue.main.async { self.watchEntries = snapshot }
        }
        let names = traces.map(\.lastPathComponent)
        for name in LogShipping.expiredTraces(names, sent: marks.log.sentTraces, now: now) {
            try? FileManager.default.removeItem(at: traceDirectory.appendingPathComponent(name))
        }
        marks.log.forgetTraces(except: traces.map(\.lastPathComponent))
        if let data = try? JSONEncoder().encode(marks) { try? data.write(to: marksURL, options: .atomic) }
    }

    /// Writes `entries` to a new uniquely named file in the temporary directory.
    private func batch(_ entries: [DiagEntry], device: String) -> LogBatch? {
        guard !entries.isEmpty else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("RunSteady-\(device)-log-\(Int(Date().timeIntervalSince1970)).jsonl")
        Self.write(entries, to: url)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return LogBatch(url: url, upTo: LogShipping.newestTime(entries, time: \.t), count: entries.count)
    }

    #if os(iOS)
    /// Phone: the watch entries not shared yet, as `RunSteady-watch-log-<epoch>.jsonl`.
    func newWatchLog() -> LogBatch? {
        queue.sync { batch(LogShipping.new(watchBuffer, time: \.t, after: marks.watchLog.sentUpTo), device: "watch") }
    }

    func markWatchLogShared(upTo: Date?) {
        queue.async { [self] in
            marks.watchLog.sentUpTo = LogShipping.advance(marks.watchLog.sentUpTo, to: upTo)
            pruneSent(now: .now)
        }
    }

    /// Phone: adds the entries the watch sent to its copy (exact duplicates dropped). Must run before
    /// the delegate callback returns. Returns how many were new.
    func importWatchLog(from url: URL) -> Int {
        let received = Self.read(url)
        return queue.sync {
            let before = watchBuffer.count
            var merged = LogShipping.merged(watchBuffer, received, time: \.t)
            if merged.count > Self.cap { merged.removeFirst(merged.count - Self.cap) }
            let added = merged.count - before
            watchBuffer = merged
            Self.write(watchBuffer, to: watchFileURL)
            let snapshot = watchBuffer
            DispatchQueue.main.async { self.watchEntries = snapshot }
            return added
        }
    }

    /// Phone: keep a run trace from the watch (the same run sent again replaces it). Must run before the
    /// delegate callback returns.
    func importTrace(from url: URL, name: String) {
        let target = traceDirectory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.copyItem(at: url, to: target)
        for old in traces.dropFirst(20) { try? FileManager.default.removeItem(at: old) }
        DispatchQueue.main.async { self.objectWillChange.send() }
    }
    #endif

    private func publish(_ snapshot: [DiagEntry]) {
        DispatchQueue.main.async { self.entries = snapshot }
    }

    private static func line(_ entry: DiagEntry) -> Data? {
        guard var data = try? encoder.encode(entry) else { return nil }
        data.append(0x0A)
        return data
    }

    private static func appendLine(_ line: Data, to url: URL) {
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else {
            try? line.write(to: url, options: .atomic)
        }
    }

    private static func write(_ entries: [DiagEntry], to url: URL) {
        var data = Data()
        for entry in entries { if let line = line(entry) { data.append(line) } }
        try? data.write(to: url, options: .atomic)
    }

    private static func read(_ url: URL) -> [DiagEntry] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? decoder.decode(DiagEntry.self, from: Data($0.utf8)) }
    }
}

/// The log as a list, newest first.
struct DiagLogList: View {
    let entries: [DiagEntry]
    var limit = 300

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    var body: some View {
        if entries.isEmpty {
            Text("No entries yet").foregroundStyle(.secondary)
        }
        ForEach(entries.suffix(limit).reversed()) { entry in
            VStack(alignment: .leading, spacing: 1) {
                Text("\(Self.time.string(from: entry.t)) · \(entry.c)")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).monospacedDigit()
                Text(entry.m).font(.system(size: 12))
            }
            .accessibilityIdentifier("logEntry")
        }
    }
}
