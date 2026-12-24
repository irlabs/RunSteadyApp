import RunSteadyKit
import SwiftUI
import WatchConnectivity

/// Hidden device-check screen (long-press the title on Today). Phase 0 spike, kept for later checks.
struct PhoneDiagnosticsView: View {
    @ObservedObject private var store = DiagStore.shared
    @ObservedObject private var push = PushRegistration.shared
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showWatchLog = false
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

                CoachSection(credentials: model.coach is ProxyCoach ? CoachCredentials.current() : nil)

                ReportsSection(reports: model.reports)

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

/// PX1: the id a tester mails to get the coach, and whether the server has it on its list. Never the secret.
private struct CoachSection: View {
    @EnvironmentObject private var model: AppModel
    let credentials: CoachCredentials?
    @State private var copied = false

    var body: some View {
        Section {
            if let id = credentials?.coachID.uuidString.lowercased() {
                HStack {
                    Text(id).font(.footnote.monospaced()).textSelection(.enabled)
                        .accessibilityIdentifier("coachID")
                    Spacer()
                    Button(copied ? "Copied" : "Copy") {
                        UIPasteboard.general.string = id
                        copied = true
                    }
                    .accessibilityIdentifier("copyCoachID")
                }
            } else {
                Text(model.coach is ProxyCoach ? "No coach id: the Keychain can't be read" : "Demo coach, no id")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            LabeledContent("Coach allowed", value: model.coachAvailability.allowedLine)
                .accessibilityIdentifier("coachAllowed")
            Button("Check again") { Task { await model.checkCoach() } }
        } header: {
            Text("Coach (PX1)")
        } footer: {
            Text("The AI coach answers phones whose id is on the server's list. To get on it, copy the id and mail it to the developer. A new phone has a new id.")
        }
        .task { await model.checkCoach() }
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
