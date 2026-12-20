import RunSteadyKit
import SwiftData
import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var model: AppModel
    @Query(sort: \StoredSession.startedAt, order: .reverse) private var sessions: [StoredSession]
    @Query private var plans: [StoredPlan]
    @Query(filter: #Predicate<CoachNote> { $0.isOpen }) private var openNotes: [CoachNote]
    @State private var editing = false
    @State private var checkInSession: StoredSession?
    @State private var showDiagnostics = false

    private var plan: ActivePlan { plans.first?.plan ?? .initial }
    private var declinedAt: Date? { plans.first?.structuralDeclinedAt }
    /// An open injury note only ever makes the plan more careful (no early step-up).
    private var hasOpenInjury: Bool { openNotes.contains { $0.kind == .injury } }
    private var suggestion: Suggestion {
        sessions.suggestion(structuralDeclinedAt: declinedAt, hasOpenInjury: hasOpenInjury)
    }

    /// T3: the next session is the optional Easy (with its window and what a skip runs instead).
    private var optionalEasy: OptionalEasy? {
        let normal = suggestion.whenIgnored
        guard pending == nil, let easy = normal.optionalEasy, ActivePlan(normal) == plan else { return nil }
        return easy
    }

    /// T13: the week-6 test's benchmark, and the goal run compared with it.
    private var benchmarks: (test: TestResult?, goal: TestResult?) {
        let runs = sessions.compactMap { stored in stored.record.map { ($0, stored.checkIn) } }
        return (TestResult.latestPassed(.test, in: runs), TestResult.latestPassed(.goal, in: runs))
    }

    /// Where the user stands. A run that still awaits its check-in does not count yet.
    private var position: Suggestion {
        if let placed = PlacedPlan.position(plan: plan, lastRun: sessions.first?.startedAt) { return placed }
        return (pending == nil
            ? suggestion
            : Array(sessions.dropFirst()).suggestion(structuralDeclinedAt: declinedAt, hasOpenInjury: hasOpenInjury))
            .position
    }

    /// The latest run, if it still needs its check-in.
    private var pending: StoredSession? {
        guard let latest = sessions.first, latest.checkIn == nil,
              latest.startedAt > Date().addingTimeInterval(-3 * 86_400) else { return nil }
        return latest
    }

    /// A suggestion worth showing: differs from the active plan, was not dismissed, and doesn't leave an
    /// easier schedule of the runner's own in place while something is sore (J3).
    private var offer: Suggestion? {
        let s = suggestion
        guard pending == nil, ActivePlan(s) != plan, plans.first?.dismissedSuggestion != s.key,
              !s.keepsOwn(plan, hasOpenInjury: hasOpenInjury) else { return nil }
        return s
    }

    /// G11 / H9 / H10: the latest run's check-in was closed before its next session was chosen or
    /// confirmed. Its card stays, and reopens the conversation at its end with the choice (instead of a
    /// separate suggestion card), also when there is nothing to choose but an OK.
    private var awaitingChoice: StoredSession? {
        guard let latest = sessions.first, latest.checkIn != nil, latest.openChoice != nil,
              latest.startedAt > Date().addingTimeInterval(-3 * 86_400) else { return nil }
        return latest
    }

    /// G9: what the watch reported back about the next session. H11: after a minute without a
    /// report it says the watch gets it when opened (`now` comes from the line's timeline).
    private func watchPlanStatus(now: Date = .now) -> WatchPlanStatus {
        .evaluate(plan: plan, decidedAt: plans.first?.updatedAt ?? .distantPast,
                  watch: model.watchPlan, sentAt: model.planSentAt, now: now)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                HeroCard(suggestion: position)
                if let pending { checkInCard(pending) }
                if let session = awaitingChoice { choiceCard(session) }
                // H1: above the next session, also with a schedule of their own (then quiet: F14's compact card).
                if let offer, awaitingChoice == nil {
                    SuggestionCard(suggestion: offer, style: plan.isManual ? .quiet : .full)
                }
                nextSessionCard
                if benchmarks.test != nil || benchmarks.goal != nil { benchmarkCard }
                weekStats
                if let status = model.watchStatus { WatchStatusLine(status: status) }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .animation(.snappy, value: offer?.key)
            .animation(.snappy, value: pending?.id)
            .animation(.snappy, value: awaitingChoice?.id)
            .animation(.snappy, value: watchPlanStatus())
        }
        .background(Color.pageBackground)
        .sheet(isPresented: $editing) { ScheduleEditorView(plan: plan, suggestion: suggestion) }
        .sheet(item: $checkInSession) { CheckInView(session: $0) }
        .sheet(isPresented: $showDiagnostics) { PhoneDiagnosticsView() }
        .task(id: suggestion.key + "\(pending == nil)") { followPlanSilently() }
        .alert("Watch app too old", isPresented: tooOldAlert) {
            Button("Try again") {
                dismissedTooOld = tooOldWatch
                model.recheckWatch()
            }
            Button("Later", role: .cancel) { dismissedTooOld = tooOldWatch }
        } message: {
            Text("Failed to install the latest update \(Connectivity.ownVersion.label) on your watch. "
                 + "Runs and plans won't sync until it updates. Open Run Steady on the watch, "
                 + "or reinstall it from the Watch app on this iPhone.")
        }
    }

    @State private var dismissedTooOld: AppVersion?

    private var tooOldWatch: AppVersion? {
        if case .tooOld(let watch) = model.watchStatus { watch } else { nil }
    }

    /// Shown while the watch is too old, until dismissed for that particular watch build.
    private var tooOldAlert: Binding<Bool> {
        Binding(get: { tooOldWatch != nil && tooOldWatch != dismissedTooOld }, set: { _ in })
    }

    private func followPlanSilently() {
        if pending == nil { model.followSilently(suggestion, source: "Today") }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Text("Run Steady").font(.largeTitle.weight(.heavy))
                    // Hidden diagnostics for device checks.
                    .onLongPressGesture { showDiagnostics = true }
                    .accessibilityIdentifier("appTitle")
            }
            Spacer()
            TortoiseView().frame(width: 76)
        }
        .padding(.top, 8)
    }

    private func checkInCard(_ session: StoredSession) -> some View {
        Card(color: .runColor) {
            HStack(spacing: 12) {
                Image(systemName: "bubble.left.and.bubble.right.fill").font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text("How was your run?").font(.title3.weight(.bold))
                    Text("Three quick questions, then your next step.").font(.subheadline).opacity(0.9)
                }
            }
            .foregroundStyle(.white)
            Button("Check in with Steady") { checkInSession = session }
                .buttonStyle(WhiteButtonStyle(textColor: .runColor))
                .accessibilityIdentifier("checkInButton")
        }
    }

    /// G11: the check-in is answered, the next session not chosen yet.
    private func choiceCard(_ session: StoredSession) -> some View {
        Card(color: .brand) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.branch").font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Choose your next session").font(.title3.weight(.bold))
                    Text(choiceLine(session)).font(.subheadline).opacity(0.9)
                }
            }
            .foregroundStyle(.white)
            Button("Back to the check-in") { checkInSession = session }
                .buttonStyle(WhiteButtonStyle(textColor: .brand))
                .accessibilityIdentifier("chooseNextButton")
        }
    }

    private func choiceLine(_ session: StoredSession) -> String {
        if session.wrapUpPending == true { return "Steady is still wrapping up your check-in." }
        if let offer {
            if offer.decision == .halfStep { return "Steady suggests a half step. Try it or stay steady." }
            if offer.decision == .advanceEarly { return "Steady suggests \(ActivePlan(offer).title) early. Try it or stay steady." }
            return "Steady suggests \(ActivePlan(offer).title). Use it or keep yours."
        }
        return "Next up: \(plan.title). Confirm it to lock it in."
    }

    private var nextSessionCard: some View {
        Card {
            HStack {
                Eyebrow(text: "Next session")
                Spacer()
                if plan.isManual {
                    Chip(text: "Manual", symbol: "hand.raised.fill", color: .coolColor)
                } else if optionalEasy != nil {
                    Chip(text: "Easy · optional", symbol: "leaf.fill", color: .walkColor)
                        .accessibilityIdentifier("optionalEasyChip")
                } else if let role = plan.role {
                    Chip(text: role.title, symbol: role.symbol, color: role.color)
                }
            }
            Text(plan.countsAsTitle).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            ScheduleSummary(schedule: plan.schedule)
            if let easy = optionalEasy { optionalEasyRow(easy) }
            HStack(spacing: 10) {
                watchPlanLine
                Spacer()
                Button {
                    editing = true
                } label: {
                    Label("Edit", systemImage: "slider.horizontal.3").font(.subheadline.weight(.bold))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Color.brand.opacity(0.14), in: Capsule())
                }
                .accessibilityIdentifier("editScheduleButton")
            }
        }
    }

    /// T3: a run within the window is the Easy; after it the plan moves on by itself (no skip button).
    private func optionalEasyRow(_ easy: OptionalEasy) -> some View {
        Text("Lighter, and optional. Run it by \(easy.until.formatted(.dateTime.weekday(.wide).hour().minute())); "
             + "after that it's \(easy.afterward).")
            .font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("optionalEasyLine")
    }

    /// T13: "Week 6 test · 15 min, 1.92 km · 7:49 /km", and after the goal run, the comparison.
    private var benchmarkCard: some View {
        Card {
            HStack {
                Eyebrow(text: benchmarks.goal == nil ? "Your benchmark" : "Goal reached")
                Spacer()
                Image(systemName: benchmarks.goal == nil ? "stopwatch.fill" : "flag.checkered")
                    .foregroundStyle(Color.brand)
            }
            if let goal = benchmarks.goal {
                Text(goal.line).font(.headline)
                if let test = benchmarks.test {
                    Text(goal.compared(with: test)).font(.subheadline).foregroundStyle(.secondary)
                }
            } else if let test = benchmarks.test {
                Text(test.line).font(.headline)
                Text("Fifteen minutes non-stop. The goal run will compare with this.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("benchmarkCard")
    }

    /// G9: only what the watch confirmed; nothing before it has reported. Re-evaluated every few
    /// seconds, so "Sending…" turns into the calmer H11 line without anything else changing.
    /// J4: until the last run is 44 h ago, the rest line takes its place; an older session on the watch
    /// keeps priority, since it needs the Resend button.
    private var watchPlanLine: some View {
        TimelineView(.periodic(from: .now, by: 5)) { timeline in
            let status = watchPlanStatus(now: timeline.date)
            let rest = RestRule.line(lastRun: sessions.first?.startedAt, now: timeline.date)
            Group {
                if case .older = status {
                    watchPlanLine(status)
                } else if let rest {
                    Label(rest, systemImage: "moon.zzz")
                        .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("restLine")
                } else {
                    watchPlanLine(status)
                }
            }
            .animation(.snappy, value: status)
            .animation(.snappy, value: rest)
        }
    }

    @ViewBuilder private func watchPlanLine(_ status: WatchPlanStatus) -> some View {
        switch status {
        case .unknown:
            EmptyView()
        case .onWatch:
            Label("On your watch", systemImage: "applewatch")
                .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                .accessibilityIdentifier("watchPlanLine")
        case .sending:
            Label("Sending to your watch…", systemImage: "applewatch.radiowaves.left.and.right")
                .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                .accessibilityIdentifier("watchPlanLine")
        case .whenOpened:
            Label("Your watch gets it when you open Run Steady", systemImage: "applewatch")
                .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("watchPlanLine")
        case .pickedOnWatch(let held):
            Label("After your run the watch moved on to \(held.title). Check in to confirm.", systemImage: "applewatch")
                .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("watchPlanLine")
        case .older(let held):
            VStack(alignment: .leading, spacing: 6) {
                Label("Watch has an older session: \(held.title)", systemImage: "exclamationmark.applewatch")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("watchPlanLine")
                Button("Resend") { model.resendPlan() }
                    .font(.footnote.weight(.bold))
                    .accessibilityIdentifier("resendPlanButton")
            }
        }
    }

    private var weekStats: some View {
        let week = sessions.filter { $0.startedAt > Date().addingTimeInterval(-7 * 86_400) }.compactMap(\.record)
        let km = week.reduce(0) { $0 + $1.distanceMeters } / 1000
        let minutes = week.reduce(0) { $0 + $1.runSeconds } / 60
        return HStack(spacing: 10) {
            StatTile(title: "Runs this week", value: "\(week.count)", symbol: "calendar", color: .brand)
            StatTile(title: "Distance", value: String(format: "%.1f", km), unit: "km", symbol: "point.topleft.down.to.point.bottomright.curvepath.fill", color: .walkColor)
            StatTile(title: "Running", value: "\(minutes)", unit: "min", symbol: "figure.run", color: .runColor)
        }
    }
}

/// One quiet line at the bottom of Today: does the watch run this phone app's build?
struct WatchStatusLine: View {
    let status: WatchAppStatus
    private let phone = Connectivity.ownVersion

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.footnote)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .accessibilityIdentifier("watchStatusLine")
    }

    private var text: String {
        switch status {
        case .upToDate: "Both apps up to date · \(phone.label)"
        case .differs(let watch): "Watch app differs from this phone's build · phone \(phone.label) · watch \(watch.label)"
        case .tooOld(let watch): "Watch app too old (\(watch.label)) · needs \(phone.label)"
        case .unknown: "Watch app version unknown · open Run Steady on your watch"
        case .notInstalled: "Watch app not installed · \(phone.label)"
        }
    }

    private var symbol: String {
        switch status {
        case .upToDate: "checkmark.circle"
        case .differs, .unknown: "arrow.triangle.2.circlepath"
        case .tooOld: "exclamationmark.triangle.fill"
        case .notInstalled: "applewatch.slash"
        }
    }

    private var color: Color {
        if case .tooOld = status { .orange } else { .secondary }
    }
}

struct WhiteButtonStyle: ButtonStyle {
    let textColor: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(textColor)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Green progress card: the tortoise walks along the road to 5K.
struct HeroCard: View {
    let suggestion: Suggestion

    private var weeks: Int { ProgressionPlan.weeks.count }

    private var progress: Double {
        let total = Double(weeks * ProgressionPlan.sessionsPerStage)
        let done = Double(suggestion.stageIndex * ProgressionPlan.sessionsPerStage + suggestion.sessionInStage - 1)
        return min(1, done / total)
    }

    var body: some View {
        Card(color: .brand) {
            Eyebrow(text: "Your road to 5K", color: .white.opacity(0.8))
            HStack(alignment: .firstTextBaseline) {
                Text("Week \(suggestion.stageIndex + 1)").font(.system(size: 40, weight: .heavy))
                Text("of \(weeks)").font(.title3.weight(.bold)).opacity(0.8)
                Spacer()
                Text("\(Int(progress * 100))%").font(.title3.weight(.heavy))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.white.opacity(0.2), in: Capsule())
            }
            .foregroundStyle(.white)
            // Week 6's focus already names the test: "Test: fifteen minutes non-stop", not "Test · Test: …".
            let focus = suggestion.stage.focus
            Text(focus.hasPrefix(suggestion.role.title) ? focus : "\(suggestion.role.title) · \(focus)")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
                .accessibilityIdentifier("heroRoleLine")

            GeometryReader { geo in
                let width = geo.size.width - 34
                ZStack(alignment: .bottomLeading) {
                    Capsule().fill(.white.opacity(0.25)).frame(height: 10)
                    Capsule().fill(.white).frame(width: max(10, width * progress), height: 10)
                    HStack(spacing: 0) {
                        ForEach(1..<weeks, id: \.self) { index in
                            Spacer()
                            Circle().fill(Color.brandDeep.opacity(0.35)).frame(width: 4, height: 4)
                            if index == weeks - 1 { Spacer() }
                        }
                    }
                    .frame(width: width, height: 10)
                    TortoiseView(shell: .brandDeep, shellDark: Color(hex: 0x064A2D))
                        .frame(width: 50)
                        .offset(x: max(0, width * progress - 30), y: -12)
                    Image(systemName: "flag.checkered")
                        .font(.footnote.weight(.bold)).foregroundStyle(Color.brand)
                        .frame(width: 30, height: 30)
                        .background(.white, in: Circle())
                        .offset(x: width + 4, y: 10)
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .frame(height: 62)
            .padding(.bottom, 10)
        }
    }
}

/// "After a run, the app suggests the next schedule, which the user can accept or ignore."
struct SuggestionCard: View {
    enum Style {
        /// Today, on the automatic plan: schedule, reason and "Keep mine" / "Use this".
        case full
        /// Today, above a manual schedule (F14, H1): reason on tap, "Ignore" keeps the runner's schedule.
        case quiet
        /// Pinned at the bottom of the check-in (H4): reason on tap, the full choice of buttons.
        case pinned
    }

    @EnvironmentObject private var model: AppModel
    let suggestion: Suggestion
    var style = Style.full
    var onDecided: () -> Void = {}
    @State private var showReason = false

    private var collapsed: Bool { style != .full }

    var body: some View {
        Card {
            HStack {
                Eyebrow(text: "Steady suggests")
                Spacer()
                Chip(text: suggestion.decision.title, symbol: suggestion.decision.symbol, color: suggestion.decision.color)
            }
            Text(ActivePlan(suggestion).title)
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            if collapsed {
                Text(suggestion.schedule.summary).font(.headline)
                SegmentTimeline(schedule: suggestion.schedule, height: 14)
                if showReason {
                    Text(suggestion.reason).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .accessibilityIdentifier("suggestionReason")
                } else {
                    Label("Why?", systemImage: "info.circle")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Color.brand)
                }
            } else {
                ScheduleSummary(schedule: suggestion.schedule)
                Text(suggestion.reason).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            buttons
        }
        .contentShape(Rectangle())
        .onTapGesture { if collapsed { withAnimation(.snappy) { showReason.toggle() } } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(style == .quiet ? "compactSuggestion" : style == .pinned ? "pinnedSuggestion" : "suggestionCard")
    }

    @ViewBuilder private var buttons: some View {
        // An early step-up or a half step defaults to staying steady, so that button gets the emphasis.
        let early = (suggestion.decision == .advanceEarly || suggestion.decision == .halfStep) && style != .quiet
        HStack(spacing: 10) {
            Button(style == .quiet ? "Ignore" : early ? "Stay steady" : "Keep mine") {
                // Ignoring under a manual schedule keeps that schedule, offer or not.
                model.decline(suggestion)
                onDecided()
            }
            .buttonStyle(early ? PillButtonStyle() : PillButtonStyle.secondary)
            .accessibilityIdentifier("keepMineButton")
            Button(early ? "Try it" : "Use this") {
                model.accept(suggestion)
                onDecided()
            }
            .buttonStyle(early ? PillButtonStyle.secondary : PillButtonStyle())
            .accessibilityIdentifier("useSuggestionButton")
        }
    }
}

/// H9: the end of a check-in whose next session needs no choice (the plan moved on with the same
/// intervals, or nothing changed). One "OK" locks it in.
struct NextSessionConfirmCard: View {
    let plan: ActivePlan
    var onOK: () -> Void

    var body: some View {
        Card {
            HStack {
                Eyebrow(text: "Next session")
                Spacer()
                if plan.isManual {
                    Chip(text: "Manual", symbol: "hand.raised.fill", color: .coolColor)
                } else {
                    Chip(text: "Plan", symbol: "sparkles", color: .brand)
                }
            }
            Text(plan.countsAsTitle).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Text(plan.schedule.summary).font(.headline)
            SegmentTimeline(schedule: plan.schedule, height: 14)
            Button("OK", action: onOK)
                .buttonStyle(PillButtonStyle())
                .accessibilityIdentifier("confirmNextButton")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("confirmNextCard")
    }
}
