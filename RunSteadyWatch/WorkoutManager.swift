import Foundation
import RunSteadyKit
import SwiftUI

/// Drives the pure `WorkoutEngine` with wall-clock time and glues it to sensors and cues.
@MainActor
final class WorkoutManager: ObservableObject {
    enum Screen { case start, active, summary }

    @Published var screen = Screen.start
    @Published var plan = ActivePlan.initial
    @Published private(set) var engine: WorkoutEngine?
    @Published private(set) var distance = 0.0
    @Published private(set) var heartRate: Double?
    @Published private(set) var pace: Double?
    @Published private(set) var lastRecord: SessionRecord?
    @Published private(set) var savedToHealth = false
    /// Days without a run that changed the session (F15); shown on the start screen.
    @Published private(set) var daysOff: Int?
    /// Where the session came from, for the record (DR11).
    private var planSource: String?
    /// F9: from the phone, or from the watch's own date of birth.
    @Published var zones: HeartRateZones?

    /// F4: chime + haptic again every this many seconds (workout time) until next is tapped; every 30 s in
    /// an exercise block (M2). Global, not per block.
    static let reminderInterval = WorkoutEngine.reminderInterval
    static let softReminderInterval = WorkoutEngine.softReminderInterval

    var onFinish: ((SessionRecord) -> Void)?
    /// Back on the start screen after a run: time to work out the next plan again.
    var onBackToStart: (() -> Void)?
    private var queued: WatchPick?

    /// > 1 fast-forwards workout time (Simulator demos only).
    private let timeScale: Double
    private var sensor: WorkoutSensor
    private let cues = Cues()
    private var timer: Timer?
    private var lastTick = Date()
    private var startedAt = Date()
    private var clock = 0.0
    private var paceSamples: [(time: Double, distance: Double)] = []
    private var heartRateSum = 0.0
    private var heartRateTime = 0.0
    private var nextKilometre = 1
    /// T13: paused while running a planned run, and the distance covered while running.
    private var pausedInRun = false
    private var runDistance = 0.0

    init() {
        let scale = UserDefaults.standard.double(forKey: "timeScale")
        timeScale = scale > 0 ? scale : 1
        sensor = Self.makeSensor()
    }

    private static func makeSensor() -> WorkoutSensor {
        #if targetEnvironment(simulator)
        if !UserDefaults.standard.bool(forKey: "useHealthKit") { return SimulatedSensor() }
        #endif
        return HealthKitSensor()
    }

    var announceKilometres: Bool {
        UserDefaults.standard.object(forKey: "announceKm") as? Bool ?? true
    }

    func start() {
        sensor = Self.makeSensor()
        engine = WorkoutEngine(schedule: plan.schedule, reminderEvery: Self.reminderInterval,
                               softReminderEvery: Self.softReminderInterval)
        distance = 0; heartRate = nil; pace = nil
        clock = 0; paceSamples = []; heartRateSum = 0; heartRateTime = 0; nextKilometre = 1
        pausedInRun = false; runDistance = 0
        startedAt = Date()
        lastTick = Date()
        screen = .active
        Task { await sensor.start() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func next() {
        cues.acknowledged()
        engine?.next()
        finishIfNeeded()
    }

    /// "+1 min" on an exercise block or the cool-down (M7): the reminders wait until the new target.
    func extendByOneMinute() {
        cues.acknowledged()
        engine?.extendTarget()
    }

    func beginCoolDown() {
        cues.acknowledged()
        engine?.beginCoolDown()
        finishIfNeeded()
    }

    func togglePause() {
        guard var engine else { return }
        if engine.isPaused {
            engine.resume(); sensor.resume()
        } else {
            engine.pause(); sensor.pause()
            if engine.current.kind == .run, engine.current.round <= plan.schedule.rounds { pausedInRun = true }
        }
        self.engine = engine
    }

    func finish() {
        cues.acknowledged()
        engine?.finish()
        finishIfNeeded()
    }

    func dismissSummary() {
        engine = nil
        screen = .start
        // The run just finished, so any break is over.
        daysOff = nil
        if let queued { (plan, planSource) = (queued.plan, queued.source) }
        queued = nil
        onBackToStart?()
    }

    /// The session to run, from what the phone sent. Mid-run (or on the summary) the
    /// current plan stays, since the session record still needs it; the new one takes over back on
    /// the start screen.
    func receive(_ pick: WatchPick) {
        if screen == .start {
            (plan, planSource, daysOff) = (pick.plan, pick.source, pick.daysOff)
        } else {
            queued = pick
        }
    }

    /// Zone 1–5 of the current heart rate, if zones are known.
    var heartRateZone: Int? {
        guard let zones, let heartRate else { return nil }
        return zones.zone(for: heartRate)
    }

    private func tick() {
        guard var engine, !engine.isFinished else { return }
        let now = Date()
        let dt = now.timeIntervalSince(lastTick) * timeScale
        lastTick = now
        guard !engine.isPaused else { return }

        let events = engine.tick(dt)
        clock += dt
        sensor.advance(by: dt, kind: engine.current.kind)
        if engine.current.kind == .run { runDistance += max(0, sensor.distance - distance) }
        distance = sensor.distance
        heartRate = sensor.heartRate
        if let hr = sensor.heartRate { heartRateSum += hr * dt; heartRateTime += dt }
        updatePace()
        self.engine = engine

        for event in events {
            switch event {
            case .targetReached: cues.targetReached()
            case .reminder: cues.reminder()
            }
        }
        if distance >= Double(nextKilometre) * 1000 {
            RunTrace.shared.kilometre(nextKilometre, distance: distance, clock: clock) // H8
            if announceKilometres {
                cues.announce(kilometre: nextKilometre, paceSecondsPerKm: clock / (distance / 1000))
            }
            nextKilometre += 1
        }
    }

    /// Rolling pace over roughly the last 45 seconds of workout time.
    private func updatePace() {
        paceSamples.append((clock, distance))
        while let first = paceSamples.first, clock - first.time > 45, paceSamples.count > 2 { paceSamples.removeFirst() }
        guard let first = paceSamples.first, distance - first.distance > 8 else { return }
        pace = (clock - first.time) / ((distance - first.distance) / 1000)
    }

    private func finishIfNeeded() {
        guard let engine, engine.isFinished, screen == .active else { return }
        timer?.invalidate()
        timer = nil
        let record = SessionRecord(
            startedAt: startedAt, schedule: plan.schedule, stageIndex: plan.stageIndex, sessionInStage: plan.sessionInStage,
            // G7: the walk after the last run counts as cool-down.
            segments: plan.schedule.mergingClosingWalk(engine.completed), distanceMeters: distance,
            averageHeartRate: heartRateTime > 0 ? heartRateSum / heartRateTime : nil,
            pausedInRun: pausedInRun, runDistanceMeters: runDistance, planSource: planSource)
        lastRecord = record
        RunTrace.shared.finish(reason: "run ended") // a run shorter than the trace
        savedToHealth = sensor.savesToHealth
        let sensor = sensor
        Task { await sensor.end() }
        onFinish?(record)
        screen = .summary
    }
}
