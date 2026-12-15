import RunSteadyKit
import SwiftUI

/// Full manual control. Saving here creates a manual schedule, which overrides the automatic plan.
struct ScheduleEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let plan: ActivePlan
    let suggestion: Suggestion
    @State private var schedule: Schedule

    init(plan: ActivePlan, suggestion: Suggestion) {
        self.plan = plan
        self.suggestion = suggestion
        _schedule = State(initialValue: plan.schedule)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Card {
                        Eyebrow(text: "Preview")
                        ScheduleSummary(schedule: schedule)
                            .animation(.snappy, value: schedule)
                    }

                    StepRow(kind: .warmUp, title: "Warm-up", value: Format.minutes(schedule.warmUp), id: "warmUp",
                            onMinus: { schedule.warmUp = max(0, schedule.warmUp - 60) },
                            onPlus: { schedule.warmUp = min(900, schedule.warmUp + 60) })
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))

                    // M6: one card per block, between the fixed warm-up and cool-down.
                    ForEach(Array(schedule.blocks.enumerated()), id: \.offset) { index, block in
                        blockCard(index, block)
                    }

                    HStack(spacing: 10) {
                        Button {
                            withAnimation(.snappy) { schedule.blocks.append(newRunWalk) }
                        } label: {
                            Label("Run-walk block", systemImage: "plus")
                        }
                        .buttonStyle(PillButtonStyle(color: .runColor, filled: false))
                        .accessibilityIdentifier("addRunWalkBlock")
                        Button {
                            withAnimation(.snappy) { schedule.blocks.append(.exercise(target: 300)) }
                        } label: {
                            Label("Exercise", systemImage: "plus")
                        }
                        .buttonStyle(PillButtonStyle(color: .exerciseColor, filled: false))
                        .accessibilityIdentifier("addExerciseBlock")
                    }

                    StepRow(kind: .coolDown, title: "Cool-down", value: Format.minutes(schedule.coolDown), id: "coolDown",
                            onMinus: { schedule.coolDown = max(0, schedule.coolDown - 60) },
                            onPlus: { schedule.coolDown = min(900, schedule.coolDown + 60) })
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))

                    Label("Your own schedule always overrides the automatic plan.", systemImage: "hand.raised.fill")
                        .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)

                    Button("Save as my schedule") {
                        var mine = schedule
                        mine.name = "My schedule"
                        model.apply(ActivePlan(schedule: mine))
                        model.settleChoice()
                        dismiss()
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(!canSave)
                    .opacity(canSave ? 1 : 0.45)
                    .accessibilityIdentifier("saveScheduleButton")

                    if plan.isManual {
                        Button("Back to the automatic plan") {
                            model.accept(suggestion)
                            dismiss()
                        }
                        .buttonStyle(PillButtonStyle(color: .coolColor, filled: false))
                        .accessibilityIdentifier("backToPlanButton")
                    }
                }
                .padding(16)
            }
            .background(Color.pageBackground)
            .navigationTitle("Schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .fontDesign(.rounded)
    }

    /// Changed, and at least one run-walk block with a run in it.
    private var canSave: Bool { schedule != plan.schedule && schedule.rounds > 0 }

    /// A new run-walk block repeats the last one.
    private var newRunWalk: Block {
        let last = schedule.runWalkBlocks.last
        return .runWalk(rounds: 2, run: last?.run ?? 300, walk: last?.walk ?? 120)
    }

    /// The first block keeps the plain ids ("runPlus"), later ones get their position ("run-1Plus").
    private func id(_ name: String, _ index: Int) -> String { index == 0 ? name : "\(name)-\(index)" }

    @ViewBuilder
    private func blockCard(_ index: Int, _ block: Block) -> some View {
        VStack(spacing: 2) {
            HStack {
                Eyebrow(text: block.isExercise ? "Exercise" : "Run-walk block",
                        color: block.isExercise ? .exerciseColor : .runColor)
                Spacer()
                if schedule.blocks.count > 1 {
                    Text("\(index + 1) of \(schedule.blocks.count)").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    Menu {
                        Button("Move up", systemImage: "arrow.up") { move(index, by: -1) }
                            .disabled(index == 0)
                        Button("Move down", systemImage: "arrow.down") { move(index, by: 1) }
                            .disabled(index == schedule.blocks.count - 1)
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            _ = withAnimation(.snappy) { schedule.blocks.remove(at: index) }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(.secondary)
                            .frame(width: 44, height: 32)
                    }
                    .accessibilityIdentifier(id("blockMenu", index))
                }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
            .background(Color.cardBackground)

            switch block {
            case let .runWalk(rounds, run, walk):
                StepRow(kind: .run, title: "Run", value: Format.minutes(run), id: id("run", index),
                        onMinus: { set(index, .runWalk(rounds: rounds, run: max(30, run - 30), walk: walk)) },
                        onPlus: { set(index, .runWalk(rounds: rounds, run: min(3600, run + 30), walk: walk)) })
                StepRow(kind: .walk, title: "Walk", value: walk == 0 ? "None" : Format.minutes(walk), id: id("walk", index),
                        onMinus: { set(index, .runWalk(rounds: rounds, run: run, walk: max(0, walk - 30))) },
                        onPlus: { set(index, .runWalk(rounds: rounds, run: run, walk: min(600, walk + 30))) })
                StepRow(kind: nil, title: "Rounds", value: "\(rounds) ×", id: id("rounds", index),
                        onMinus: { set(index, .runWalk(rounds: max(1, rounds - 1), run: run, walk: walk)) },
                        onPlus: { set(index, .runWalk(rounds: min(15, rounds + 1), run: run, walk: walk)) })
            case let .exercise(target):
                StepRow(kind: .exercise, title: "About", value: Format.minutes(target), id: id("exercise", index),
                        onMinus: { set(index, .exercise(target: max(60, target - 60))) },
                        onPlus: { set(index, .exercise(target: min(1800, target + 60))) })
                Text("Free exercise, like playground strength or tabata. The walk before it drops; running follows. "
                     + "The watch reminds you gently and offers +1 min.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Color.cardBackground)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func set(_ index: Int, _ block: Block) {
        guard schedule.blocks.indices.contains(index) else { return }
        schedule.blocks[index] = block
    }

    private func move(_ index: Int, by offset: Int) {
        let target = index + offset
        guard schedule.blocks.indices.contains(target) else { return }
        withAnimation(.snappy) { schedule.blocks.swapAt(index, target) }
    }
}

private struct StepRow: View {
    let kind: SegmentKind?
    let title: String
    let value: String
    let id: String
    let onMinus: () -> Void
    let onPlus: () -> Void

    private var color: Color { kind?.color ?? .brand }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: kind?.symbol ?? "repeat")
                .font(.headline).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(color, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Text(value).font(.title3.weight(.bold)).monospacedDigit()
                    .contentTransition(.numericText())
            }
            Spacer()
            stepButton("minus", action: onMinus).accessibilityIdentifier(id + "Minus")
            stepButton("plus", action: onPlus).accessibilityIdentifier(id + "Plus")
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Color.cardBackground)
    }

    private func stepButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy) { action() }
        } label: {
            Image(systemName: symbol).font(.headline.weight(.bold)).foregroundStyle(color)
                .frame(width: 44, height: 44)
                .background(color.opacity(0.15), in: Circle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: value)
    }
}
