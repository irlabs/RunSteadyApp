import CoreLocation
import Foundation
import HealthKit
import RunSteadyKit

/// Source of live workout metrics. The HealthKit implementation runs a real workout session;
/// the simulated one produces plausible numbers so the app can be exercised in the Simulator.
@MainActor
protocol WorkoutSensor: AnyObject {
    var distance: Double { get }
    var heartRate: Double? { get }
    var savesToHealth: Bool { get }
    func start() async
    func pause()
    func resume()
    func end() async
    /// Workout time moved forward by `dt` seconds (only the simulated sensor cares).
    func advance(by dt: TimeInterval, kind: SegmentKind)
}

@MainActor
final class HealthKitSensor: NSObject, WorkoutSensor {
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var routeBuilder: HKWorkoutRouteBuilder?
    private var loggedRouteError = false  // once per run: location updates arrive ~1/s
    private let locationManager = CLLocationManager()

    private(set) var distance = 0.0
    private(set) var heartRate: Double?
    let savesToHealth = true

    func start() async {
        do {
            // Normally answered on the welcome screen already; then this returns at once.
            try await store.requestAuthorization(toShare: WatchHealth.shareTypes, read: WatchHealth.readTypes)

            let config = HKWorkoutConfiguration()
            config.activityType = .running
            config.locationType = .outdoor

            let session = try HKWorkoutSession(healthStore: store, configuration: config)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: config)
            builder.delegate = self
            self.session = session
            self.builder = builder

            routeBuilder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
            loggedRouteError = false
            locationManager.delegate = self
            locationManager.activityType = .fitness
            locationManager.requestWhenInUseAuthorization()
            locationManager.startUpdatingLocation()

            let now = Date()
            RunTrace.shared.begin(source: "healthKit")
            session.startActivity(with: now)
            try await builder.beginCollection(at: now)
        } catch {
            Diag.log("HealthKit", "Workout could not start: \(error.localizedDescription)")
        }
    }

    func pause() { session?.pause() }
    func resume() { session?.resume() }
    func advance(by dt: TimeInterval, kind: SegmentKind) {}

    func end() async {
        locationManager.stopUpdatingLocation()
        guard let session, let builder else { return }
        session.end()
        do {
            try await builder.endCollection(at: Date())
            if let workout = try await builder.finishWorkout() {
                try await routeBuilder?.finishRoute(with: workout, metadata: nil)
            }
        } catch {
            Diag.log("HealthKit", "Workout could not be saved: \(error.localizedDescription)")
        }
    }
}

extension HealthKitSensor: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let hr = workoutBuilder.statistics(for: HKQuantityType(.heartRate))?.mostRecentQuantity()?.doubleValue(for: bpm)
        let meters = workoutBuilder.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter())
        Task { @MainActor in
            if let hr { self.heartRate = hr }
            if let meters {
                self.distance = meters
                RunTrace.shared.distance(meters) // H8
            }
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}

extension HealthKitSensor: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let isUsable = { (location: CLLocation) in location.horizontalAccuracy >= 0 && location.horizontalAccuracy <= 50 }
        let usable = locations.filter(isUsable)
        Task { @MainActor in
            // H8: every fix, also those the route filter drops.
            for location in locations { RunTrace.shared.location(location, used: isUsable(location)) }
            guard !usable.isEmpty else { return }
            do {
                try await self.routeBuilder?.insertRouteData(usable)
            } catch {
                guard !self.loggedRouteError else { return }
                self.loggedRouteError = true
                Diag.log("HealthKit", "Route points rejected: \(error.localizedDescription)")
            }
        }
    }
}

/// Fake metrics for the Simulator: jogging and walking speeds with a heart rate that follows effort.
@MainActor
final class SimulatedSensor: WorkoutSensor {
    private(set) var distance = 0.0
    private(set) var heartRate: Double? = 88
    let savesToHealth = false
    private var clock = 0.0

    /// The H8 trace runs here too (distance only), so the whole path can be tried in the Simulator.
    func start() async { RunTrace.shared.begin(source: "simulated") }
    func pause() {}
    func resume() {}
    func end() async {}

    func advance(by dt: TimeInterval, kind: SegmentKind) {
        defer { RunTrace.shared.distance(distance) }
        clock += dt
        let wobble = sin(clock / 17) * 0.08
        let speed: Double
        let targetHR: Double
        switch kind {
        case .warmUp: (speed, targetHR) = (1.45, 104)
        case .run: (speed, targetHR) = (2.35, 146)
        case .walk: (speed, targetHR) = (1.55, 121)
        case .coolDown: (speed, targetHR) = (1.35, 108)
        case .exercise: (speed, targetHR) = (0.15, 128)
        }
        distance += (speed + wobble) * dt
        let current = heartRate ?? 88
        heartRate = current + (targetHR - current) * min(1, dt / 28)
    }
}
