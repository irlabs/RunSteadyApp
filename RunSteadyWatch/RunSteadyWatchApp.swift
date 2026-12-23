import RunSteadyKit
import SwiftData
import SwiftUI

@main
struct RunSteadyWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate
    @StateObject private var model = WatchModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.manager)
                .fontDesign(.rounded)
                .task { model.configure() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        model.refreshPlan()
                        // H6: a run the phone hasn't confirmed goes again while the app is open.
                        Connectivity.shared.resendUnconfirmed(reason: "app active")
                    }
                }
        }
        .modelContainer(model.container)
    }
}

/// Owns the store and looks up which session the start screen offers. The watch has no rules (Phase RF): the phone
/// sends the next session with what days off change about it (`WatchPick`). Heart rate zones from the phone or the
/// watch itself (F9).
@MainActor
final class WatchModel: ObservableObject {
    let container = Store.container(inMemory: UserDefaults.standard.bool(forKey: "inMemory"))
    let manager = WorkoutManager()
    private let defaults = UserDefaults.standard
    private let infoKey = "planInfo"
    private var configured = false
    /// T3: the next session is the optional Easy: its window and what a skip runs instead.
    @Published private(set) var optionalEasy: OptionalEasy?
    /// The last decision written to the log, so a return to the foreground doesn't log it again.
    private var logged = ""
    /// Demo: the plan info the demo args make (never stored).
    private var demoInfo: PlanInfo?

    /// Demo override: -demoStage <index> -demoSession <n>. Ignores what the phone sent.
    private var isDemo: Bool { defaults.object(forKey: "demoStage") != nil }

    func configure() {
        guard !configured else { return }
        configured = true
        let context = container.mainContext
        let stored = Store.storedPlan(in: context)
        if isDemo {
            let stage = min(max(0, defaults.integer(forKey: "demoStage")), ProgressionPlan.lastStage)
            let slot = min(max(1, defaults.integer(forKey: "demoSession")), ProgressionPlan.sessionsPerStage)
            // -demoGapDays <n>: the last run was n days ago. -demoOptional YES on an Easy: that run was this week's step
            // (yesterday without -demoGapDays), so the Easy is optional (T3), or dropped once its 3 days have passed.
            let optional = defaults.bool(forKey: "demoOptional")
            let ago = defaults.object(forKey: "demoGapDays") != nil ? defaults.integer(forKey: "demoGapDays") : optional ? 1 : nil
            let lastRun = ago.map { Date.now.addingTimeInterval(-Double($0) * 86_400) }
            var state = PlanState(at: Position(stage: stage, slot: slot), lastRun: lastRun)
            if optional, let lastRun, ProgressionPlan.session(stage: stage, slot: slot).role == .easy { state.easyFrom = lastRun }
            stored.plan = state.forWatch.plan
            demoInfo = lastRun.map { PlanInfo(state, decidedAt: $0.addingTimeInterval(3600), zones: nil) }
            // -demoMix YES: a short manual mix with an exercise block (M10).
            if defaults.bool(forKey: "demoMix") {
                stored.plan = ActivePlan(schedule: Schedule(name: "My schedule", warmUp: 60, blocks: [
                    .runWalk(rounds: 1, run: 60, walk: 60), .exercise(target: 120), .runWalk(rounds: 1, run: 90, walk: 60),
                ], coolDown: 60))
            }
        }

        manager.onFinish = { record in
            Diag.log("Run", "Finished \(record.shortID): \(record.duration / 60) min, \(record.roundsDone) rounds"
                + (record.role?.isTest == true ? ", done \(record.testDoneOnWatch)" : ""))
            Store.upsert(record, in: context)
            // F10: a message wakes the phone app right away when it's reachable; the queued userInfo
            // arrives in every other case. The phone dedupes by id. Never resend based on the reply.
            Connectivity.shared.send(record, viaMessage: true)
            // K3e: the relay announces the check-in on the phone, also while it's locked.
            Task { await RunEndedUpload.shared.runEnded(record) }
        }
        // G8: a plan that arrived while the app was launching waits in the inbox and lands here.
        Connectivity.shared.plans.handler = { [weak self] received in
            guard let self, !self.isDemo else { return }
            stored.plan = received.plan
            try? context.save()
            self.planInfo = received.info
            self.refreshPlan()
            self.refreshZones()
            // G9: tell the phone which plan the watch holds now.
            Connectivity.shared.report(PlanReceipt(plan: received.plan, decidedAt: received.info?.decidedAt,
                                                   reportedAt: .now))
        }
        manager.onBackToStart = { [weak self] in self?.refreshPlan() }
        Connectivity.shared.activate()
        refreshPlan()
        refreshZones()
    }

    /// What the start screen offers. Runs on launch, on every return to the foreground, after a run and on a
    /// new plan.
    func refreshPlan() {
        guard configured else { return }
        let info = isDemo ? demoInfo : planInfo
        let pick = WatchPick(plan: Store.storedPlan(in: container.mainContext).plan, info: info, lastRun: lastRecord, now: .now)
        optionalEasy = pick.optionalEasy
        let line = "\(pick.plan.title)\(pick.optionalEasy == nil ? "" : " (optional)"), \(pick.source)"
            + (pick.daysOff.map { ", \($0) days off" } ?? "")
        if line != logged {
            logged = line
            Diag.log("Plan", "Next on the watch: \(line)")
        }
        manager.receive(pick)
    }

    /// Zones from the phone win; otherwise the watch's own date of birth (after its own Health grant).
    func refreshZones() {
        if let zones = planInfo?.zones {
            manager.zones = zones
        } else if defaults.integer(forKey: "demoAge") > 0 {
            manager.zones = HeartRateZones(age: defaults.integer(forKey: "demoAge"))
        } else if defaults.bool(forKey: "welcomeDone") {
            manager.zones = WatchHealth.zonesFromDateOfBirth()
        }
    }

    /// The watch's own last run: the gap clock, and the rest note on the start screen (J4).
    var lastSessionDate: Date? { lastRecord?.startedAt }

    private var lastRecord: SessionRecord? {
        var descriptor = FetchDescriptor<StoredSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        return (try? container.mainContext.fetch(descriptor))?.first?.record
    }

    private var planInfo: PlanInfo? {
        get { defaults.data(forKey: infoKey).flatMap { try? JSONDecoder().decode(PlanInfo.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: infoKey) }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: WatchModel
    @EnvironmentObject private var manager: WorkoutManager
    @AppStorage("welcomeDone") private var welcomeDone = false

    var body: some View {
        screen.runEndedNotice()
    }

    @ViewBuilder private var screen: some View {
        if !welcomeDone {
            WelcomeView {
                welcomeDone = true
                model.refreshZones()
            }
        } else {
            switch manager.screen {
            case .start: StartView()
            case .active: WorkoutView()
            case .summary: SummaryView()
            }
        }
    }
}
