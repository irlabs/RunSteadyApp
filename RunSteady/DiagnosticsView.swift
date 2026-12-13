import SwiftUI
import WatchConnectivity

/// Hidden device-check screen (long-press the title on Today). Phase 0 spike, kept for later checks.
struct PhoneDiagnosticsView: View {
    @ObservedObject private var store = DiagStore.shared
    @ObservedObject private var push = PushRegistration.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showWatchLog = false
    @State private var sharing: [URL]?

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
                    if store.traces.isEmpty {
                        Text("None yet").foregroundStyle(.secondary)
                    }
                    ForEach(store.traces.prefix(5), id: \.self) { url in
                        Text(url.lastPathComponent).font(.footnote.monospaced())
                    }
                } header: {
                    Text("Watch run traces (H8)")
                } footer: {
                    Text("The first 2 km of each run: GPS fixes, distance updates and km cues. Shared with the logs.")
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
                    Button { sharing = shareItems } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityIdentifier("shareLogs")
                }
            }
            .onAppear { checkStatus() }
            .sheet(isPresented: Binding(get: { sharing != nil }, set: { if !$0 { sharing = nil } })) {
                ShareSheet(items: sharing ?? [])
            }
        }
    }

    private var shareItems: [URL] {
        [store.snapshot(), FileManager.default.fileExists(atPath: store.watchFileURL.path) ? store.watchFileURL : nil]
            .compactMap { $0 } + store.traces.prefix(5)
    }

    private func checkStatus() {
        HealthObserver.shared.logStatus()
        NotificationDelegate.logSettings()
        if WCSession.isSupported() { Diag.log("WC", "Now: \(Connectivity.describe(.default))") }
    }
}

/// AirDrop the log files to the Mac.
private struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
