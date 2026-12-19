import RunSteadyKit
import SwiftUI
import WatchConnectivity

/// Hidden device-check screen (long-press the title on Today). Phase 0 spike, kept for later checks.
struct PhoneDiagnosticsView: View {
    @ObservedObject private var store = DiagStore.shared
    @ObservedObject private var push = PushRegistration.shared
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    @State private var showWatchLog = false
    @State private var placeWeek = 5
    @State private var placeSlot = 1
    @State private var placed: String?
    @State private var sharing: PendingShare?
    @State private var nothingNew = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Request Health") { Task { await HealthObserver.shared.requestAuthorization() } }
                        .accessibilityIdentifier("requestHealth")
                    Button("Check status") { checkStatus() }
                        .accessibilityIdentifier("checkStatus")
                } header: {
                    Text("Permissions (F1)")
                } footer: {
                    Text("Asks for workouts, date of birth and effort score. Then recheck on the watch.")
                }

                Section {
                    Text(push.status).font(.footnote)
                        .accessibilityIdentifier("pushStatus")
                    Button("Register again") { push.registerAgain() }
                    Button("Log delivered notifications") { PushRegistration.logDelivered() }
                } header: {
                    Text("Push relay (K3)")
                } footer: {
                    Text("Install credentials and the APNs token (\(PushRegistration.environment)) to \(Relay.api.host() ?? "?"); the watch gets the credentials with the plan. Test push: \"Run ended upload\" in the watch's diagnostics. Log lines under Push and Notify.")
                }

                Section {
                    Stepper("Week \(placeWeek)", value: $placeWeek, in: 1...ProgressionPlan.weeks.count)
                        .onChange(of: placeWeek) { placeSlot = 1 }
                    Picker("Session", selection: $placeSlot) {
                        ForEach(Array(ProgressionPlan.weeks[placeWeek - 1].sessions.enumerated()), id: \.offset) { index, session in
                            Text("\(session.role.title) · \(session.schedule.summary)").tag(index + 1)
                        }
                    }
                    Button("Make it the next session") {
                        model.place(stage: placeWeek - 1, slot: placeSlot)
                        placed = model.storedPlan.plan.title
                    }
                    .accessibilityIdentifier("placePlan")
                    if let placed { Text("Next: \(placed)").font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("Plan position (T5)")
                } footer: {
                    Text("One-off for the move to 10 weeks: the plan continues from this session once you've run it. Sent to the watch.")
                }

                Section {
                    if store.traces.isEmpty {
                        Text("None yet").foregroundStyle(.secondary)
                    }
                    ForEach(store.traces.prefix(5), id: \.self) { url in
                        Text(url.lastPathComponent).font(.footnote.monospaced())
                    }
                } header: {
                    Text("Watch run traces (H8)")
                } footer: {
                    Text("The first 2 km of each run: GPS fixes, distance updates and km cues. Shared with the logs, each once.")
                }

                Section("Log") {
                    Picker("Log", selection: $showWatchLog) {
                        Text("Phone (\(store.entries.count))").tag(false)
                        Text("Watch (\(store.watchEntries.count))").tag(true)
                    }
                    .pickerStyle(.segmented)
                    DiagLogList(entries: showWatchLog ? store.watchEntries : store.entries)
                }
            }
            .navigationTitle("Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Button("Clear phone log", role: .destructive) { store.clear() }
                    } label: { Image(systemName: "ellipsis.circle") }
                    Button { share() } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityIdentifier("shareLogs")
                }
            }
            .onAppear { checkStatus() }
            .sheet(isPresented: Binding(get: { sharing != nil }, set: { if !$0 { sharing = nil } })) {
                if let pending = sharing {
                    ShareSheet(items: pending.items) { completed in
                        if completed { pending.markShared(in: store) }
                        Diag.log("Share", "Logs share \(completed ? "completed" : "not completed"): \(pending.items.count) file(s)")
                    }
                }
            }
            .alert("Nothing new to share", isPresented: $nothingNew) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Everything was shared already.")
            }
        }
    }

    /// H14: only what no earlier completed share carried.
    private func share() {
        let pending = PendingShare(phone: store.newLog(), watch: store.newWatchLog(), traces: store.unsentTraces)
        if pending.items.isEmpty { nothingNew = true } else { sharing = pending }
    }

    private func checkStatus() {
        HealthObserver.shared.logStatus()
        NotificationDelegate.logSettings()
        if WCSession.isSupported() { Diag.log("WC", "Now: \(Connectivity.describe(.default))") }
    }
}

/// The files of one share, and what to mark once it completes (H14). A cancelled or failed share
/// marks nothing, so the next one carries the same entries again.
private struct PendingShare {
    let phone: LogBatch?
    let watch: LogBatch?
    let traces: [URL]

    var items: [URL] { [phone?.url, watch?.url].compactMap { $0 } + traces }

    func markShared(in store: DiagStore) {
        if let phone { store.markLogSent(upTo: phone.upTo) }
        if let watch { store.markWatchLogShared(upTo: watch.upTo) }
        store.markTracesSent(traces.map(\.lastPathComponent))
    }
}

/// AirDrop the log files to the Mac.
private struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]
    let onFinish: (_ completed: Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in onFinish(completed) }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
