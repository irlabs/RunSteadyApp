import RunSteadyKit
import SwiftData
import SwiftUI
import UserNotifications

@main
struct RunSteadyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .fontDesign(.rounded)
                .tint(.brand)
        }
        .modelContainer(model.container)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.becameActive() }
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    let container: ModelContainer
    let coach: Coach
    let isDemo: Bool
    /// Whether the watch runs the same build as this phone app. `nil` in demo mode.
    @Published private(set) var watchStatus: WatchAppStatus?
    /// G9: the plan the watch reports it holds, and when this app last sent its own.
    @Published private(set) var watchPlan: PlanReceipt?
    @Published private(set) var planSentAt: Date?
    /// H10: check-ins whose wrap-up is being written right now, also after their sheet was closed.
    @Published private(set) var wrappingUp: Set<UUID> = []

    func wrapUp(_ sessionID: UUID, running: Bool) {
        if running { wrappingUp.insert(sessionID) } else { wrappingUp.remove(sessionID) }
    }

    init() {
        isDemo = UserDefaults.standard.bool(forKey: "demoSeed")
        container = Store.container(inMemory: isDemo)
        coach = ClaudeCoach.fromBundledSecrets() ?? ScriptedCoach()
        if isDemo { DemoData.seed(into: container.mainContext) }
        Store.resolveStaleNotes(in: container.mainContext)
        Diag.log("App", "App model ready\(isDemo ? " (demo)" : "")")

        Connectivity.shared.onSession = { [weak self] record in self?.receive(record) }
        if !isDemo {
            Connectivity.shared.onWatchState = { [weak self] watch, installed in
                self?.watchStatus = .evaluate(phone: Connectivity.ownVersion, watch: watch, watchAppInstalled: installed)
            }
            Connectivity.shared.watchPlans.handler = { [weak self] receipt in self?.watchPlan = receipt }
        } else {
            // Demo: the watch holds the seeded plan.
            let stored = storedPlan
            watchPlan = PlanReceipt(plan: stored.plan, decidedAt: stored.updatedAt, reportedAt: .now)
            // -demoOpenRun YES: as if the check-in notification for the latest run was tapped (G4).
            if UserDefaults.standard.bool(forKey: "demoOpenRun"),
               let latest = try? container.mainContext.fetch(
                   FetchDescriptor<StoredSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])).first {
                RunRouter.shared.open(latest.id)
            }
        }
        Connectivity.shared.activate()
        // Push the current plan on every launch; it goes out once the session is active.
        pushPlan()
    }

    private var askingPermissions = false

    /// The app came to the foreground (also on a normal launch; a background launch never gets here).
    func becameActive() {
        guard !isDemo, !askingPermissions else { return }
        askingPermissions = true
        Task {
            await askPermissions()
            askingPermissions = false
        }
    }

    /// F1: Health first (workouts, date of birth, effort score), then notifications. Each only asks
    /// once; later returns are immediate. The phone's grant doesn't cover the watch, which asks itself.
    /// H5: only in the foreground. Asked in a background launch (a WatchConnectivity or HealthKit wake)
    /// the request can't show and hung for 19 hours, holding up everything behind it. Health is asked
    /// again on every return while something is undetermined (R2 lost the workout grant once), since
    /// the workout observer stays stopped until then.
    private func askPermissions() async {
        await HealthObserver.shared.requestIfNeeded() // also registers the observer again
        refreshZones()
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        Diag.log("Notify", "Authorization granted: \(granted)")
        // Effort scores waiting for their workout: on their own, not behind the requests (AppDelegate
        // starts them at launch too).
        Task { await EffortWriter.shared.writePending() }
        // K3d: "received" reports that didn't get through yet.
        Task { await RunReceipts.shared.flush() }
    }

    func recheckWatch() { Connectivity.shared.refreshWatchState() }

    var storedPlan: StoredPlan { Store.storedPlan(in: container.mainContext) }

    // MARK: Heart rate zones (F9)

    private let zonesKey = "heartRateZones"

    /// Worked out here from the phone's date of birth and sent to the watch with the plan.
    var zones: HeartRateZones? {
        UserDefaults.standard.data(forKey: zonesKey).flatMap { try? JSONDecoder().decode(HeartRateZones.self, from: $0) }
    }

    private func refreshZones() {
        guard let birth = HealthObserver.shared.dateOfBirth(), let zones = HeartRateZones(birth: birth) else { return }
        guard zones != self.zones else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(zones), forKey: zonesKey)
        Diag.log("Zones", "Max heart rate \(zones.maxHeartRate), zones from \(zones.lowerBounds.map(String.init).joined(separator: "/")) bpm")
        pushPlan()
    }

    // MARK: Plan

    /// Sends the active plan with what the watch needs to handle a break on its own (F15) and the zones.
    /// - Parameter viaMessage: also as a live message (the resend button, G9).
    func pushPlan(viaMessage: Bool = false) {
        let stored = storedPlan
        guard !isDemo else {
            // Demo: the watch confirms a moment later.
            let receipt = PlanReceipt(plan: stored.plan, decidedAt: stored.updatedAt, reportedAt: .now)
            planSentAt = .now
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                watchPlan = receipt
            }
            return
        }
        let today = suggestionFor(stored.plan)
        let info = PlanInfo(decidedAt: stored.updatedAt, decision: today?.decision.wire, zones: zones,
                            optionalEasy: today?.optionalEasy)
        planSentAt = .now
        Connectivity.shared.send(stored.plan, info: info, viaMessage: viaMessage)
    }

    /// G9: the watch reported an older plan.
    func resendPlan() {
        Diag.log("Plan", "Resend: watch holds \(watchPlan?.plan.title ?? "?"), phone \(storedPlan.plan.title)")
        pushPlan(viaMessage: true)
    }

    /// Today's suggestion from all stored runs, check-ins, notes and choices.
    var currentSuggestion: Suggestion {
        let sessions = (try? container.mainContext.fetch(FetchDescriptor<StoredSession>())) ?? []
        let stored = storedPlan
        return sessions.suggestion(structuralDeclinedAt: stored.structuralDeclinedAt, hasOpenInjury: hasOpenInjury)
    }

    /// Today's suggestion (what applies when its card is ignored), when that is `plan`: its decision (as older
    /// watches know it: J3/J4's holds map to an older decision with the same gap handling) and its optional Easy
    /// window. nil lets the watch infer the decision.
    private func suggestionFor(_ plan: ActivePlan) -> Suggestion? {
        guard !plan.isManual else { return nil }
        let suggestion = currentSuggestion
        return [suggestion, suggestion.whenIgnored].first { ActivePlan($0) == plan }
    }

    /// An open injury note: makes the plan more careful (J3), never less.
    var hasOpenInjury: Bool { Store.openNotes(in: container.mainContext).contains { $0.kind == .injury } }

    /// Make `plan` the active one and push it to the watch.
    func apply(_ plan: ActivePlan) {
        let stored = storedPlan
        Diag.log("Plan", "Apply \(plan.title) (was \(stored.plan.title))")
        stored.plan = plan
        // F14: an ignored suggestion stays ignored while the runner edits their own schedule.
        if !plan.isManual { stored.dismissedSuggestion = nil }
        try? container.mainContext.save()
        pushPlan()
    }

    /// One-off for the move to the 10-week plan (hidden diagnostics): make a plan session the next one by hand.
    /// The rules' current proposal counts as declined, so no card asks again; the fold continues from wherever the
    /// first run of this session sits (it adopts each planned run's position).
    func place(stage: Int, slot: Int) {
        let plan = ActivePlan(Suggestion(stageIndex: stage, sessionInStage: slot, decision: .proceed,
                                         reason: "Set by hand in diagnostics."))
        Diag.log("Plan", "Placed by hand: \(plan.title)")
        UserDefaults.standard.set(Date.now, forKey: PlacedPlan.key)
        apply(plan)
        storedPlan.dismissedSuggestion = currentSuggestion.key
        storedPlan.updatedAt = .now
        try? container.mainContext.save()
        pushPlan()
        objectWillChange.send()
    }

    /// The suggestion still waits for "Use this" / "Keep mine": it differs from the active plan, wasn't
    /// declined, and doesn't leave an easier schedule of the runner's own in place (J3). The same test as
    /// the offer on Today.
    func needsDecision(_ suggestion: Suggestion) -> Bool {
        let plan = storedPlan.plan
        return ActivePlan(suggestion) != plan && storedPlan.dismissedSuggestion != suggestion.key
            && !suggestion.keepsOwn(plan, hasOpenInjury: hasOpenInjury)
    }

    /// "Use this" / "Try it".
    func accept(_ suggestion: Suggestion) {
        Diag.log("Plan", "Use this: \(suggestion.logLabel)")
        apply(ActivePlan(suggestion))
        settleChoice()
    }

    /// "Keep mine" / "Stay steady" / "Ignore". With a schedule of their own, the runner keeps it
    /// even when the offer has a fallback.
    func decline(_ suggestion: Suggestion) {
        Diag.log("Plan", "Keep mine: \(suggestion.logLabel), staying on \(storedPlan.plan.title)")
        keepCurrent(insteadOf: suggestion, staying: storedPlan.plan.isManual)
        settleChoice()
    }

    /// The runner chose their next session (on a card, in the check-in, its OK (H9) or in the editor):
    /// no check-in waits for that choice any more (G11).
    func settleChoice() {
        let open = (try? container.mainContext.fetch(
            FetchDescriptor<StoredSession>(predicate: #Predicate { $0.openChoice != nil }))) ?? []
        guard !open.isEmpty else { return }
        Diag.log("Plan", "Choice settled for \(open.map(\.id.short).joined(separator: ",")) on \(storedPlan.plan.title)")
        open.forEach { $0.openChoice = nil }
        // T4: a decision after the run, also when the plan stays: the watch drops its own pick for it.
        storedPlan.updatedAt = .now
        try? container.mainContext.save()
        pushPlan()
        // K1b: the check-in is finished at this choice, so its reminder goes now.
        open.forEach { CheckInReminder.cancel(for: $0.id) }
    }

    /// - Parameter staying: keep the active plan exactly as it is (e.g. "Keep it easier" after a manual run),
    ///   rather than falling back to the normal plan for an offer.
    func keepCurrent(insteadOf suggestion: Suggestion, staying: Bool = false) {
        // An offer with a fallback: carry on with the normal plan. Declining "Settle in" also restarts its window.
        if !staying, let alternative = suggestion.alternative {
            if suggestion.decision == .stepBackStructural { storedPlan.structuralDeclinedAt = .now }
            if alternative != storedPlan.plan { apply(alternative) }
        }
        storedPlan.dismissedSuggestion = suggestion.key
        // A decision too: the watch's gap clock starts again from here.
        storedPlan.updatedAt = .now
        try? container.mainContext.save()
        pushPlan()
    }

    /// On the automatic plan, moving on with identical intervals needs no decision. For an offer with a
    /// fallback, the fallback is applied quietly, so ignoring the card means "Keep mine" / "Stay steady".
    /// - Returns: whether the suggestion still needs the runner's decision.
    /// - Parameter source: who asks, for the log (H13).
    @discardableResult
    func followSilently(_ suggestion: Suggestion, source: String) -> Bool {
        let current = storedPlan.plan
        let next = ActivePlan(suggestion)
        guard next != current else { return false }
        let what = "Follow (\(source)): rules say \(suggestion.logLabel), plan \(current.title)"
        // T5 one-off: a session placed by hand in diagnostics stays until a run starts after it; nothing silent
        // (an Easy dropped after its 3 days, same intervals) replaces it.
        var latest = FetchDescriptor<StoredSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        latest.fetchLimit = 1
        let lastRun = (try? container.mainContext.fetch(latest))?.first?.startedAt
        if PlacedPlan.position(plan: current, lastRun: lastRun) != nil {
            Diag.log("Plan", "\(what): placed by hand, stays")
            return false
        }
        guard !current.isManual else {
            // J3: with an open injury note, an own schedule no harder than the proposal just stays.
            if suggestion.keepsOwn(current, hasOpenInjury: hasOpenInjury) {
                Diag.log("Plan", "\(what): own schedule no harder, open injury note, stays")
                return false
            }
            Diag.log("Plan", "\(what): own schedule, asks")
            return true
        }
        // T3: the optional Easy dropped (skipped, or its 3 days passed): the watch does the same on its own.
        if suggestion.decision == .easySkipped {
            Diag.log("Plan", "\(what): optional Easy dropped, applied silently")
            apply(next)
            return false
        }
        if next.schedule.sameIntervals(as: current.schedule) {
            Diag.log("Plan", "\(what): same intervals, applied silently")
            apply(next)
            return false
        }
        if let fallback = suggestion.alternative, fallback != current, fallback.schedule.sameIntervals(as: current.schedule) {
            Diag.log("Plan", "\(what): fallback \(fallback.title) has the same intervals, applied silently")
            apply(fallback)
        } else {
            Diag.log("Plan", "\(what): \(needsDecision(suggestion) ? "asks" : "declined before, stays")")
        }
        return true
    }

    /// A session arrived from the watch: store it and prompt the check-in, once. It usually arrives
    /// twice (message, then userInfo a moment later); the second copy is dropped here (F10).
    private func receive(_ record: SessionRecord) {
        guard !record.isTestRun else { return } // Diagnostics test runs never land in History.
        let id = record.id
        let known = (try? container.mainContext.fetchCount(FetchDescriptor<StoredSession>(predicate: #Predicate { $0.id == id }))) ?? 0
        guard known == 0 else {
            Diag.log("Run", "Session \(record.shortID) already stored, no second check-in prompt")
            return
        }
        Store.upsert(record, in: container.mainContext)
        // K3d first: when this reaches the relay before the watch's upload, there's no push at all.
        RunReceipts.shared.report(record.id)
        Task { await announce(record) }
    }

    /// The check-in prompt and its reminder, unless the relay's push already announced the run
    /// (K4: the push's identifier is the run id, lowercase, and so is the local one's).
    private func announce(_ record: SessionRecord) async {
        let center = UNUserNotificationCenter.current()
        let delivered = Set(await center.deliveredNotifications().map(\.request.identifier))
        let id = ReminderRule.promptIdentifier(for: record.id)
        if delivered.contains(id) {
            Diag.log("Notify", "Check-in prompt for \(record.shortID) skipped: the relay's push is already there")
        } else {
            let content = UNMutableNotificationContent()
            // Same keys as the relay's push (K2/K3), so both say the same.
            content.title = NSString.localizedUserNotificationString(forKey: "checkin.prompt.title", arguments: nil)
            content.body = NSString.localizedUserNotificationString(forKey: "checkin.prompt.body", arguments: nil)
            content.sound = .default
            // G4: tapping it opens this run's summary.
            content.userInfo = [RunRouter.sessionKey: record.id.uuidString]
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
                Diag.log("Notify", "Check-in prompt for \(record.shortID) (app \(Diag.phase)): ok")
            } catch {
                Diag.log("Notify", "Check-in prompt for \(record.shortID) (app \(Diag.phase)): failed: \(error.localizedDescription)")
            }
        }
        CheckInReminder.schedule(for: record, delivered: delivered)
        NotificationDelegate.logSettings()
    }
}

/// G4: which run's summary to show full screen, after the check-in notification was tapped.
@MainActor
final class RunRouter: ObservableObject {
    static let shared = RunRouter()
    nonisolated static let sessionKey = "sessionID"

    struct Request: Identifiable, Equatable { let id: UUID }
    @Published var request: Request?

    func open(_ sessionID: UUID) {
        Diag.log("Notify", "Open run \(sessionID.short)")
        request = Request(id: sessionID)
    }

    /// The session id a check-in notification carries. Older ones only had it as their identifier.
    nonisolated static func sessionID(in request: UNNotificationRequest) -> UUID? {
        if let id = (request.content.userInfo[sessionKey] as? String).flatMap(UUID.init(uuidString:)) { return id }
        return ReminderRule.runID(inPromptIdentifier: request.identifier)
    }
}

struct RootView: View {
    @ObservedObject private var router = RunRouter.shared

    var body: some View {
        tabs
            .fullScreenCover(item: $router.request) { RunSummaryCover(sessionID: $0.id) }
    }

    private var tabs: some View {
        TabView {
            TodayView()
                .tabItem { Label("Today", systemImage: "figure.run") }
            PlanView()
                .tabItem { Label("Plan", systemImage: "flag.checkered") }
            HistoryView()
                .tabItem { Label("History", systemImage: "chart.bar.fill") }
        }
    }
}
