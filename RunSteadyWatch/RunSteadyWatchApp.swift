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

/// Owns the store and decides which plan the start screen offers: the phone's plan, adjusted on the watch
/// after a break or when the optional Easy drops (F15, T3); or, after a run the phone hasn't decided on yet, the
/// watch's own pick with the same rules over its own runs (T4). Heart rate zones from the phone or the watch
/// itself (F9).
@MainActor
final class WatchModel: ObservableObject {
    let container = Store.container(inMemory: UserDefaults.standard.bool(forKey: "inMemory"))
    let manager = WorkoutManager()
    private let defaults = UserDefaults.standard
    private let infoKey = "planInfo"
    private var configured = false
    /// T3: the next session is the optional Easy: its window and what a skip runs instead.
    @Published private(set) var optionalEasy: OptionalEasy?
    /// T4: the phone's plan replaced a session the watch had picked itself, until the next run.
    @Published private(set) var updatedFromPhone = false
    /// T4: the session the watch picked itself, while it holds.
    private var picked: ActivePlan?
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
            stored.plan = ActivePlan(Suggestion(stageIndex: stage, sessionInStage: slot, decision: .proceed, reason: ""))
            // -demoOptional YES: this week's step ran yesterday (with -demoGapDays <n>: n days ago), so the Easy is
            // optional (T3), or dropped once its 3 days have passed.
            if defaults.bool(forKey: "demoOptional"), stored.plan.role == .easy {
                let week = ProgressionPlan.weeks[stage]
                let ago = defaults.object(forKey: "demoGapDays") != nil ? defaults.integer(forKey: "demoGapDays") : 1
                let ranAt = Date.now.addingTimeInterval(-Double(ago) * 86_400)
                let step = SessionOutcome(date: ranAt, stageIndex: stage, sessionInStage: week.stepSlot,
                                          completedPlannedRounds: true, checkIn: nil, schedule: week.step.schedule)
                let easy = ProgressionRules.suggestion(history: [step], now: ranAt.addingTimeInterval(3600)).optionalEasy
                demoInfo = PlanInfo(decidedAt: ranAt, decision: .proceed, zones: nil, optionalEasy: easy)
            }
            // -demoMix YES: a short manual mix with an exercise block (M10).
            if defaults.bool(forKey: "demoMix") {
                stored.plan = ActivePlan(schedule: Schedule(name: "My schedule", warmUp: 60, blocks: [
                    .runWalk(rounds: 1, run: 60, walk: 60), .exercise(target: 120), .runWalk(rounds: 1, run: 90, walk: 60),
                ], coolDown: 60))
            }
        }

        manager.onFinish = { [unowned self] record in
            Diag.log("Run", "Finished \(record.shortID): \(record.duration / 60) min, \(record.roundsDone) rounds"
                + (record.role?.isTest == true ? ", ran whole \(record.ranWhole)" : ""))
            Store.upsert(record, in: context)
            self.updatedFromPhone = false
            // F10: a message wakes the phone app right away when it's reachable; the queued userInfo
            // arrives in every other case. The phone dedupes by id. Never resend based on the reply.
            Connectivity.shared.send(record, viaMessage: true)
            // K3e: the relay announces the check-in on the phone, also while it's locked.
            Task { await RunEndedUpload.shared.runEnded(record) }
        }
        // G8: a plan that arrived while the app was launching waits in the inbox and lands here.
        Connectivity.shared.plans.handler = { [weak self] received in
            guard let self, !self.isDemo else { return }
            // T4: the phone (with the check-ins) replaces a session the watch picked itself.
            if let picked = self.picked, WatchPlanSource.replacesPick(picked, with: received.plan, decidedAt: received.info?.decidedAt,
                                                                      lastRunEnd: self.lastRunEnd) {
                Diag.log("Plan", "Updated from iPhone: \(picked.title) → \(received.plan.title)")
                self.updatedFromPhone = true
            }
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
        let base = Store.storedPlan(in: container.mainContext).plan
        let info = isDemo ? demoInfo : planInfo
        let last = lastRecord
        let now = Date()
        var plan = base
        var welcomeBack: GapAdjustment?
        var easy: OptionalEasy?
        var why: String
        if WatchPlanSource.watchDecides(plan: base, lastRunEnd: lastRunEnd, phoneDecidedAt: info?.decidedAt) {
            // T4: the watch ran after the phone last decided: the same rules over the watch's own runs (no
            // check-ins: completed = went well). The phone's plan wins again once it decides.
            let suggestion = ownSuggestion(now: now).whenIgnored
            plan = ActivePlan(suggestion)
            easy = suggestion.optionalEasy
            if suggestion.decision == .repeatAfterGap || suggestion.decision == .stepBackAfterGap {
                welcomeBack = GapAdjustment(plan: plan, gapDays: GapRule.days(since: last?.startedAt, now: now),
                                            decision: suggestion.decision, reason: suggestion.reason)
            }
            picked = plan == base ? nil : plan
            why = "picked on the watch (\(suggestion.decision.rawValue)): \(suggestion.reason)"
        } else {
            var since = GapRule.clockStart(lastSession: last?.startedAt, planDecidedAt: info?.decidedAt)
            // Demo: -demoGapDays <n> pretends the last run was n days ago.
            if defaults.object(forKey: "demoGapDays") != nil {
                since = now.addingTimeInterval(-Double(defaults.integer(forKey: "demoGapDays")) * 86_400)
            }
            let adjustment = GapRule.adjust(base, decision: info?.decision, optionalEasy: info?.optionalEasy,
                                            since: since, now: now)
            plan = adjustment?.plan ?? base
            if adjustment?.isWelcomeBack == true { welcomeBack = adjustment }
            if adjustment == nil, base.role == .easy, let optional = info?.optionalEasy, !optional.drops(now: now) {
                easy = optional
            }
            picked = nil
            why = adjustment.map { "\($0.decision.rawValue) after \($0.gapDays) days: \($0.reason)" } ?? "the phone's plan"
        }
        optionalEasy = easy
        let line = "\(plan.title)\(easy == nil ? "" : " (optional)"), \(why)"
        if line != logged {
            logged = line
            Diag.log("Plan", "Next on the watch: \(line)")
            // G9 / T4: the phone shows what the watch picked itself.
            if picked != nil, !isDemo {
                Connectivity.shared.report(PlanReceipt(plan: plan, decidedAt: info?.decidedAt, reportedAt: now, pickedOnWatch: true))
            }
        }
        manager.receive(plan, welcomeBack: welcomeBack)
    }

    /// The rules over the watch's own runs, without check-ins (T4). Same code as the phone's fold.
    private func ownSuggestion(now: Date) -> Suggestion {
        let sessions = (try? container.mainContext.fetch(FetchDescriptor<StoredSession>())) ?? []
        let outcomes = sessions.compactMap { $0.record.map { SessionOutcome($0, checkIn: nil) } }
        return ProgressionRules.suggestion(history: outcomes, now: now)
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

    private var lastRunEnd: Date? { lastRecord.map { $0.startedAt.addingTimeInterval(Double($0.duration)) } }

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
