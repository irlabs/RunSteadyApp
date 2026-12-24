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
    /// Phase DR: the diagnostics report of every check-in.
    let reports: DiagnosticsReports
    /// Whether the watch runs the same build as this phone app. `nil` in demo mode.
    @Published private(set) var watchStatus: WatchAppStatus?
    /// G9: the plan the watch reports it holds, and when this app last sent its own.
    @Published private(set) var watchPlan: PlanReceipt?
    @Published private(set) var planSentAt: Date?
    /// H10: check-ins whose wrap-up is being written right now, also after their sheet was closed.
    @Published private(set) var wrappingUp: Set<UUID> = []
    /// Check-ins where Steady is answering a chat message, the same way.
    @Published private(set) var replying: Set<UUID> = []

    func wrapUp(_ sessionID: UUID, running: Bool) {
        if running { wrappingUp.insert(sessionID) } else { wrappingUp.remove(sessionID) }
    }

    func reply(_ sessionID: UUID, running: Bool) {
        if running { replying.insert(sessionID) } else { replying.remove(sessionID) }
    }

    // MARK: The coach (Phase PX)

    /// Whether Steady can answer. Asked again each time a check-in opens.
    @Published private(set) var coachAvailability: CoachAvailability = .unknown

    /// PX6: also wakes the server while the runner taps through the questions.
    func checkCoach() async {
        // A yes from a moment ago stands until the new answer; a no may be over.
        if case .unavailable = coachAvailability { coachAvailability = .unknown }
        coachAvailability = await coach.status()
    }

    /// A call was refused. One that failed may work the next time.
    func coachRefused(_ reason: CoachUnavailable) {
        if !reason.canRetry { coachAvailability = .unavailable(reason) }
    }

    init() {
        isDemo = UserDefaults.standard.bool(forKey: "demoSeed")
        container = Store.container(inMemory: isDemo)
        let demoCoach = UserDefaults.standard.string(forKey: "demoCoach")
        coach = if UserDefaults.standard.bool(forKey: "scriptedCoach") { DemoCoach(.notAllowed) }
            else if isDemo, demoCoach != "server" { DemoCoach(demoCoach.flatMap(DemoCoach.Mode.init) ?? .on) }
            else { ProxyCoach() }
        // PX1: made at the first launch, also when no check-in follows, so a tester can mail it.
        if coach is ProxyCoach { _ = CoachCredentials.current() }
        if isDemo { DemoData.seed(into: container.mainContext) }
        #if DEBUG
        if !isDemo, UserDefaults.standard.bool(forKey: "seedHistory") { DemoData.seedHistory(into: container.mainContext) }
        #endif
        reports = DiagnosticsReports(context: container.mainContext, isDemo: isDemo)
        Store.resolveStaleNotes(in: container.mainContext)
        migrate()
        reports.snapshot = { [unowned self] in planSnapshot() }
        reports.settings = { [unowned self] in reportSettings }
        if isDemo { DemoData.seedReports(into: container.mainContext) }
        reports.prune()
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
            watchPlan = PlanReceipt(plan: state.forWatch.plan, decidedAt: stored.updatedAt, reportedAt: .now)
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
        // DR5: unsent diagnostics reports, if switched on.
        reports.flush()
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

    /// Sends the next session, with what days off change about it (RF5) and the zones.
    /// - Parameter viaMessage: also as a live message (the resend button, G9).
    func pushPlan(viaMessage: Bool = false) {
        let stored = storedPlan, plan = state.forWatch.plan
        guard !isDemo else {
            // Demo: the watch confirms a moment later.
            let receipt = PlanReceipt(plan: plan, decidedAt: stored.updatedAt, reportedAt: .now)
            planSentAt = .now
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                watchPlan = receipt
            }
            return
        }
        planSentAt = .now
        Connectivity.shared.send(plan, info: planInfo, viaMessage: viaMessage)
    }

    /// What goes along with it.
    var planInfo: PlanInfo { PlanInfo(state, decidedAt: storedPlan.updatedAt, zones: zones) }

    /// G9: the watch reported an older plan.
    func resendPlan() {
        Diag.log("Plan", "Resend: watch holds \(watchPlan?.plan.title ?? "?"), phone \(storedPlan.plan.title)")
        pushPlan(viaMessage: true)
    }

    // MARK: Plan state (Phase RF)

    /// Where the runner stands. The only thing that decides what comes next.
    var state: PlanState { storedPlan.state ?? PlanState() }

    /// Saves the plan and tells the watch.
    private func save(_ state: PlanState) {
        let stored = storedPlan
        stored.save(state)
        stored.updatedAt = .now
        try? container.mainContext.save()
        pushPlan()
    }

    /// The first launch after v0.8.9: the old rules run once over the stored runs, and their answer is saved.
    private func migrate() {
        let stored = storedPlan
        guard stored.statePayload == nil else { return }
        let sessions = (try? container.mainContext.fetch(FetchDescriptor<StoredSession>(sortBy: [SortDescriptor(\.startedAt)]))) ?? []
        // Only the latest run can still wait for its choice.
        for session in sessions.dropLast() { session.openChoice = nil }
        let active = stored.plan
        let state = PlanState(migrating: sessions.compactMap { s in s.record.map { ($0, s.checkIn, s.openChoice == nil) } },
                              active: active, declined: stored.dismissedSuggestion != nil, hasOpenInjury: hasOpenInjury)
        stored.save(state)
        try? container.mainContext.save()
        Diag.log("Plan", "First plan state from \(sessions.count) runs: \(state.logLabel) (was \(active.title))")
    }

    /// An open injury note: makes the plan more careful (J3), never less.
    var hasOpenInjury: Bool { Store.openNotes(in: container.mainContext).contains(where: \.holdsThePlan) }

    // MARK: Check-ins and choices

    /// A newer run was checked in first: this check-in is saved, and changes nothing else.
    func isLate(_ session: StoredSession) -> Bool {
        let start = session.startedAt
        let newer = (try? container.mainContext.fetchCount(FetchDescriptor<StoredSession>(
            predicate: #Predicate { $0.startedAt > start && $0.checkInPayload != nil }))) ?? 0
        return newer > 0
    }

    /// What the rules make of a check-in that still waits for its choice. Worked out again each time, so a note from
    /// the chat can still make it more careful.
    func proposal(for session: StoredSession) -> Proposal? {
        guard session.openChoice != nil, let record = session.record, let checkIn = session.checkIn else { return nil }
        return isLate(session) ? state.tooLate : state.checkIn(record, checkIn, openInjury: hasOpenInjury)
    }

    /// The card at the end of that check-in.
    func card(for proposal: Proposal) -> NextChoice {
        let suggestion = proposal.suggestion(at: .now), plan = storedPlan.plan
        // "Keep it easier" in this check-in dismissed the proposal.
        if proposal.rule == .olderRun || storedPlan.dismissedSuggestion == suggestion.key { return .confirm(plan) }
        return .after(suggestion, plan: plan, hasOpenInjury: hasOpenInjury)
    }

    /// The check-ins that wait for a choice, oldest first.
    private var openCheckIns: [StoredSession] {
        (try? container.mainContext.fetch(FetchDescriptor<StoredSession>(
            predicate: #Predicate { $0.openChoice != nil }, sortBy: [SortDescriptor(\.startedAt)]))) ?? []
    }

    /// The runner chose their next session: on the check-in's card, on Today or in the editor. With a check-in waiting
    /// for it, this is its one step on the plan, and its diagnostics report (DR3) is recorded.
    /// - Parameter session: the check-in on screen; by default the latest one that still waits.
    func choose(_ choice: PlanChoice, for session: StoredSession? = nil) {
        let session = session ?? openCheckIns.last
        if let session, let proposal = proposal(for: session) {
            settle(session, proposal, choice)
            return
        }
        // No check-in behind it: only what the runner keeps changes.
        var state = state
        switch choice {
        case .use: state.kept = nil
        case .own(let schedule): state.kept = ActivePlan(schedule: schedule)
        case .keep, .ok, .ignored: break
        }
        Diag.log("Plan", "\(choice.logLabel): \(state.logLabel)")
        remember(choice, state)
        save(state)
    }

    private func settle(_ session: StoredSession, _ proposal: Proposal, _ choice: PlanChoice) {
        let now = Date()
        let card = card(for: proposal), suggestion = proposal.suggestion(at: now)
        let offered = planSnapshot(proposal)
        let state = proposal.choosing(choice, at: now)
        Diag.log("Plan", "\(choice.logLabel) for \(session.id.short), rule \(proposal.rule.rawValue), card \(card.logLabel): \(state.logLabel)")
        session.openChoice = nil
        if state == proposal.before {
            // An older run's check-in: the plan and its decision date stay.
            try? container.mainContext.save()
        } else {
            remember(choice, state)
            save(state)
        }
        reports.record(session, offered: offered, proposed: ReportedCard(card, suggestion: suggestion),
                       trace: proposal.trace(at: now), choice: choice.reported, accepted: state.active(at: now))
        // K1b: the check-in is finished at this choice, so its reminder goes now.
        CheckInReminder.cancel(for: session.id)
    }

    /// F14: kept above the plan's session, the runner's own schedule isn't offered that same session again on Today.
    private func remember(_ choice: PlanChoice, _ state: PlanState) {
        if case .own = choice { return }
        storedPlan.dismissedSuggestion = state.kept?.isManual == true ? state.next(at: .now).key : nil
    }

    /// A run without an answer on its card: "Keep mine" on an offer, the normal plan otherwise.
    /// - Parameter date: only runs before it (the check-in being answered now).
    func settleUnanswered(before date: Date = .distantFuture) {
        for session in openCheckIns where session.startedAt < date { choose(.ignored, for: session) }
    }

    /// "One-off or keep it easier?" after an easier run of their own.
    func keepEasier(_ keep: Bool, _ suggestion: Suggestion) {
        if keep {
            storedPlan.dismissedSuggestion = suggestion.key
            try? container.mainContext.save()
        } else {
            var state = state
            state.kept = nil
            save(state)
        }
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
        // The card before this run is answered by running: before it's stored, as it was then.
        settleUnanswered()
        // DR3: a report still open for chat is final now, too.
        reports.finalizeOpen()
        Store.upsert(record, in: container.mainContext)
        var state = state
        state.ran(record)
        Diag.log("Plan", "Run \(record.shortID) (\(record.title), watch had: \(record.planSource ?? "?")): \(state.logLabel)")
        save(state)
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

private extension PlanChoice {
    var logLabel: String {
        switch self {
        case .use: "Use this"
        case .keep: "Keep mine"
        case .ok: "OK"
        case .ignored: "No choice"
        case .own: "Own schedule"
        }
    }

    /// nil: never answered.
    var reported: ReportChoice? {
        switch self {
        case .use: .useThis
        case .keep: .keepMine
        case .ok: .ok
        case .own: .ownSchedule
        case .ignored: nil
        }
    }
}

private extension PlanState {
    /// For the log: "next Week 3 · Easy (proceed), back 0, ahead 1, waiting 1, keeps My schedule".
    var logLabel: String {
        "next \(next(at: .now).logLabel), back \(back), ahead \(ahead), waiting \(waiting.count)"
            + (kept.map { ", keeps \($0.title)" } ?? "")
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
