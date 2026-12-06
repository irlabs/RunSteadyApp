import CoreLocation
import Foundation

/// H8: the start of each run in detail, to find out why the 1 km cue is sometimes late (and the
/// 2 km cue then quick). From the start of the workout until the 2 km cue: every location fix (with
/// its accuracy and whether it passed the route filter), every distance update from the live workout
/// builder, and each km cue. About one fix a second would crowd out the 2,000-entry diagnostics log,
/// so each run gets its own JSON-lines file. When it's done the watch queues it for the phone (and
/// "Send log to phone" sends the latest again); there it can be shared from the diagnostics screen.
/// Locations stay on the devices and in the gitignored `logs/`.
///
/// Lines: `{"k":"start"}`, `{"k":"loc","t":…,"lat":…,"lon":…,"acc":…,"spd":…,"used":…}`,
/// `{"k":"dist","t":…,"m":…,"d":…,"gap":…}`, `{"k":"km","t":…,"clock":…,"km":…,"m":…}`, `{"k":"end"}`.
/// `t` is seconds since the workout started (wall clock), `clock` the workout time the engine counts.
@MainActor
final class RunTrace {
    static let shared = RunTrace()
    /// Keep the last few runs on the watch.
    static let keep = 8
    static let untilKilometre = 2

    private var url: URL?
    private var start = Date()
    private var lastDistance = 0.0
    private var lastDistanceAt: Date?
    private var counts = (locations: 0, used: 0, distances: 0)

    var isRecording: Bool { url != nil }

    static var directory: URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("traces", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Newest first.
    static func files() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// - Parameter source: "healthKit" on a real run, "simulated" in the Simulator.
    func begin(source: String) {
        if isRecording { finish(reason: "new run") }
        start = Date()
        lastDistance = 0
        lastDistanceAt = nil
        counts = (0, 0, 0)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let url = Self.directory.appendingPathComponent("RunSteady-trace-\(formatter.string(from: start)).jsonl")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        self.url = url
        write(["k": "start", "ts": Self.timestamp(start), "source": source, "version": Connectivity.ownVersion.label])
        Diag.log("Trace", "Recording the first \(Self.untilKilometre) km (\(source))")
        prune()
    }

    func location(_ location: CLLocation, used: Bool) {
        guard isRecording else { return }
        counts.locations += 1
        if used { counts.used += 1 }
        write(["k": "loc", "t": seconds(location.timestamp), "ts": Self.timestamp(location.timestamp),
               "lat": location.coordinate.latitude, "lon": location.coordinate.longitude,
               "acc": location.horizontalAccuracy, "spd": location.speed, "used": used])
    }

    /// The builder's cumulative distance (or the simulated one). Repeats of the same value are skipped.
    func distance(_ meters: Double) {
        guard isRecording, abs(meters - lastDistance) >= 0.5 else { return }
        let now = Date()
        counts.distances += 1
        write(["k": "dist", "t": seconds(now), "m": Self.round(meters), "d": Self.round(meters - lastDistance),
               "gap": lastDistanceAt.map { Self.round(now.timeIntervalSince($0)) } ?? -1])
        lastDistance = meters
        lastDistanceAt = now
    }

    func kilometre(_ km: Int, distance: Double, clock: Double) {
        guard isRecording else { return }
        write(["k": "km", "t": seconds(Date()), "clock": Self.round(clock), "km": km, "m": Self.round(distance)])
        Diag.log("Trace", "Km \(km) cue at \(Int(clock)) s workout time, \(Int(distance)) m")
        if km >= Self.untilKilometre { finish(reason: "\(km) km") }
    }

    /// Closes the file and queues it for the phone.
    func finish(reason: String) {
        guard let url else { return }
        write(["k": "end", "t": seconds(Date()), "reason": reason, "locations": counts.locations,
               "usedLocations": counts.used, "distanceUpdates": counts.distances])
        self.url = nil
        Diag.log("Trace", "Done (\(reason)): \(counts.locations) fixes (\(counts.used) used), \(counts.distances) distance updates")
        Connectivity.shared.sendTrace(url)
    }

    private func seconds(_ date: Date) -> Double { Self.round(date.timeIntervalSince(start)) }

    private func write(_ fields: [String: Any]) {
        guard let url, var data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else { return }
        data.append(0x0A)
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    private func prune() {
        for old in Self.files().dropFirst(Self.keep) { try? FileManager.default.removeItem(at: old) }
    }

    private static func round(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    private static func timestamp(_ date: Date) -> String { DiagStore.formatter.string(from: date) }
}
