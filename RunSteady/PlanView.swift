import RunSteadyKit
import SwiftData
import SwiftUI

/// The default ten-week progression, each week with its three sessions, and the user's position on it.
struct PlanView: View {
    @Query(sort: \StoredSession.startedAt, order: .reverse) private var sessions: [StoredSession]
    @Query private var plans: [StoredPlan]
    @Query(filter: #Predicate<CoachNote> { $0.isOpen }) private var openNotes: [CoachNote]

    var body: some View {
        let suggestion = sessions.suggestion(structuralDeclinedAt: plans.first?.structuralDeclinedAt,
                                             hasOpenInjury: openNotes.contains { $0.kind == .injury }).position
        let position = plans.first.flatMap { PlacedPlan.position(plan: $0.plan, lastRun: sessions.first?.startedAt) }
            ?? suggestion
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("The plan").font(.largeTitle.weight(.heavy))
                    Text("Ten gentle weeks to 30 minutes of running. Each week: a Settle, a Stretch and an optional Easy, "
                         + "with rest days in between.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.top, 8).padding(.bottom, 18)

                if let manual = plans.first?.plan, manual.isManual {
                    Card(color: Color.coolColor.opacity(0.14)) {
                        HStack {
                            Eyebrow(text: "Your own schedule", color: .coolColor)
                            Spacer()
                            Chip(text: "Manual", symbol: "hand.raised.fill", color: .coolColor)
                        }
                        ScheduleSummary(schedule: manual.schedule)
                        Text("Your next run uses this instead of the plan. The plan stays at \(ActivePlan(suggestion).title) "
                             + "until you switch back.")
                            .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("manualScheduleCard")
                    .padding(.bottom, 18)
                }

                if let half = plans.first?.plan, half.role == .halfStep, let stage = half.stageIndex {
                    Card(color: Color.brand.opacity(0.13)) {
                        HStack {
                            Eyebrow(text: "Next: a half step to week \(stage + 2)", color: .brand)
                            Spacer()
                            Chip(text: Decision.halfStep.title, symbol: Decision.halfStep.symbol)
                        }
                        ScheduleSummary(schedule: half.schedule)
                        Text("Week \(stage + 2)'s Stretch, with shorter long runs. The plan stays at week \(stage + 1) "
                             + "until it goes well.")
                            .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("halfStepCard")
                    .padding(.bottom, 18)
                }

                ForEach(Array(ProgressionPlan.weeks.enumerated()), id: \.offset) { index, stage in
                    StageRow(stage: stage, state: state(index, position.stageIndex),
                             session: position.sessionInStage, isLast: index == ProgressionPlan.weeks.count - 1)
                }

                Card(color: Color.coolColor.opacity(0.14)) {
                    Label("Later: a 10K phase", systemImage: "mountain.2.fill")
                        .font(.headline).foregroundStyle(Color.coolColor)
                    Text("Only once 5K feels easy. No rush.").font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.top, 18)
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .background(Color.pageBackground)
    }

    private func state(_ index: Int, _ current: Int) -> StageRow.State {
        index < current ? .done : index == current ? .current : .upcoming
    }
}

private struct StageRow: View {
    enum State { case done, current, upcoming }
    let stage: Stage
    let state: State
    let session: Int
    let isLast: Bool

    /// The longest session of the plan fills the width; every other bar is drawn to the same scale.
    static let scale = ProgressionPlan.weeks.flatMap(\.sessions).map(\.schedule.totalSeconds).max() ?? 1

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(state == .upcoming ? Color.secondary.opacity(0.18) : Color.brand)
                    if state == .done {
                        Image(systemName: "checkmark").font(.footnote.weight(.heavy)).foregroundStyle(.white)
                    } else {
                        Text("\(stage.week)").font(.subheadline.weight(.heavy))
                            .foregroundStyle(state == .current ? .white : .secondary)
                    }
                }
                .frame(width: 34, height: 34)
                if !isLast {
                    Rectangle().fill(state == .done ? Color.brand : Color.secondary.opacity(0.18)).frame(width: 4)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(stage.focus).font(.headline)
                    Spacer()
                }
                ForEach(Array(stage.sessions.enumerated()), id: \.offset) { index, planned in
                    sessionRow(planned, isNext: state == .current && session == index + 1)
                }
            }
            .padding(14)
            .background(state == .current ? Color.brand.opacity(0.13) : Color.cardBackground,
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .opacity(state == .upcoming ? 0.85 : 1)
            .padding(.bottom, 10)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("week\(stage.week)")
    }

    /// "⌁ Stretch  6-10-6-6 min run / 2-3-2 min walk" on one line (wraps as one text when it must), then the bar.
    private func sessionRow(_ planned: PlanSession, isNext: Bool) -> some View {
        let role = planned.role.title + (planned.role == .easy ? " · optional" : "")
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                (Text(Image(systemName: planned.role.symbol)) + Text(" " + role + "  ").fontWeight(.bold))
                    .foregroundStyle(planned.role.color)
                    + Text(planned.schedule.summary).fontWeight(.medium).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                // Negative padding: the chip may overlap the row's spacing, so the row keeps its text height.
                if isNext { Chip(text: "Next", symbol: "location.fill").padding(.vertical, -8) }
            }
            .font(.caption)
            SegmentTimeline(schedule: planned.schedule, height: 8, scale: Self.scale)
        }
    }
}
