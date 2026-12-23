import RunSteadyKit
import SwiftData
import SwiftUI

/// Phase DR: the opt-in for diagnostics reports. Shown whenever the switch goes on.
struct ReportsConsentSheet: View {
    @Environment(\.dismiss) private var dismiss
    /// DR6: asked while sending feedback with the switch off.
    var forFeedback = false
    let onAgree: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(forFeedback
                         ? "A diagnostics report is sent with this run's feedback. Turn on coach feedback?"
                         : "Help improve the coach and its suggestions by sending diagnostics after every check-in.")
                        .font(.headline)
                    point("doc.text.fill", "A diagnostics report contains your runs and check-ins of the last 4 weeks (your exercises and the conversations with Steady, the coach), your notes, the plan, the settings, some basic health data (your age and average heart rate during the runs) and your phone and watch model. It is stored under a random number. No name, no locations or route. Turning this on also sends your reports from the last 3 weeks.")
                    point("lock.fill", "This data will be safely stored, encrypted on a European server. It will be automatically deleted after 180 days.")
                    point("trash.fill", "Turning it off will delete everything you sent.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    Button(forFeedback ? "Turn on and send" : "Turn on") {
                        onAgree()
                        dismiss()
                    }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityIdentifier("reportsAgree")
                    Button("Cancel") { dismiss() }
                        .buttonStyle(PillButtonStyle.secondary)
                        .accessibilityIdentifier("reportsCancel")
                }
                .padding(20)
                .background(Color.pageBackground)
            }
            .background(Color.pageBackground)
            .navigationTitle("Coach feedback")
            .navigationBarTitleDisplayMode(.inline)
        }
        .fontDesign(.rounded)
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Color.brand).frame(width: 24)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The switch and the counts, in the hidden diagnostics screen until the settings screen (ST3) has it.
struct ReportsSection: View {
    @ObservedObject var reports: DiagnosticsReports
    @State private var asking = false

    var body: some View {
        Section {
            Toggle("Diagnostics reports", isOn: Binding(get: { reports.isOn }, set: { on in
                if on { asking = true } else { reports.turnOff() }
            }))
            .accessibilityIdentifier("reportsSwitch")
            // On the row: a sheet on the Section itself doesn't show.
            .sheet(isPresented: $asking) { ReportsConsentSheet { reports.turnOn() } }
            Text(status).font(.footnote).accessibilityIdentifier("reportsStatus")
            if let log = reports.demoLog {
                Text(log.isEmpty ? "nothing sent" : log.joined(separator: "\n"))
                    .font(.footnote.monospaced()).accessibilityIdentifier("reportsDemoLog")
            }
        } header: {
            Text("Diagnostics reports (DR)")
        } footer: {
            Text("One replayable report per check-in, kept 3 weeks on this phone. Only sent with the switch on.")
        }
    }

    private var status: String {
        let c = reports.counts
        return "\(c.reports) reports, \(c.unsent) unsent, \(c.rejected) rejected"
            + (c.feedback > 0 ? " · \(c.feedback) feedback, \(c.unsentFeedback) unsent" : "")
    }
}

/// DR6: in History, for a run that still has a report on this phone. Not in the chat: there it would look like it
/// steers the coach.
struct ReportProblemCard: View {
    @ObservedObject var reports: DiagnosticsReports
    let sessionID: UUID
    @Query private var sent: [StoredFeedback]
    @State private var writing = false

    init(reports: DiagnosticsReports, sessionID: UUID) {
        self.reports = reports
        self.sessionID = sessionID
        _sent = Query(filter: #Predicate<StoredFeedback> { $0.sessionID == sessionID })
    }

    var body: some View {
        if reports.hasReport(sessionID) {
            Card {
                Button { writing = true } label: {
                    Label("Report a problem to the developer", systemImage: "exclamationmark.bubble.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .accessibilityIdentifier("reportProblem")
                if !sent.isEmpty {
                    let waiting = sent.contains { $0.sentAt == nil && !$0.rejected }
                    Text(sent.contains(where: \.rejected) ? "Your last report couldn't be sent."
                         : waiting ? "Reported. It's sent when there's a connection." : "Reported. Thank you!")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("reportProblemStatus")
                }
            }
            .sheet(isPresented: $writing) { ReportProblemSheet(reports: reports, sessionID: sessionID) }
        }
    }
}

private struct ReportProblemSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var reports: DiagnosticsReports
    let sessionID: UUID
    @State private var text = ""
    @State private var asking = false
    @FocusState private var typing: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("What went wrong, or what did you expect?", text: $text, axis: .vertical)
                        .lineLimit(5...12)
                        .focused($typing)
                        .padding(16)
                        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .accessibilityIdentifier("problemField")
                    Text("This doesn't change your plan or the coach. It helps us fix the app.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .background(Color.pageBackground)
            .navigationTitle("Report a problem")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { if reports.isOn { send() } else { typing = false; asking = true } }
                        .disabled(trimmed.isEmpty)
                        .accessibilityIdentifier("problemSend")
                }
            }
            .sheet(isPresented: $asking) {
                ReportsConsentSheet(forFeedback: true) {
                    reports.turnOn()
                    send()
                }
            }
            .onAppear { typing = true }
        }
        .fontDesign(.rounded)
    }

    private func send() {
        reports.report(problem: trimmed, sessionID: sessionID)
        dismiss()
    }
}
