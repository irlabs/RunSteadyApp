import RunSteadyKit
import SwiftUI

/// G5: how hard did it feel, 1–10. Starts empty: only a drag sets a value (a tap alone does nothing),
/// the number and label follow the finger, and "Next" appears once it has been moved (in room kept
/// for it from the start, H2).
struct EffortPicker: View {
    @Binding var effort: Int?
    var onDone: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let score = effort {
                    Text("\(score)").font(.system(size: 34, weight: .heavy)).monospacedDigit()
                        .foregroundStyle(Self.color(score))
                        .contentTransition(.numericText())
                    Text(Effort.label(score)).font(.headline).foregroundStyle(.secondary)
                } else {
                    Label("Slide to rate your effort", systemImage: "hand.point.up.left.fill")
                        .font(.headline).foregroundStyle(.secondary)
                        .frame(height: 41)
                }
                Spacer()
            }
            .animation(.snappy, value: effort)
            ScoreTrack(value: $effort, range: Effort.range, color: Self.color, name: "Effort",
                       valueText: { "\($0), \(Effort.label($0))" }, identifier: "effortSlider")
            // H2: the button's room is there from the start, so the first drag doesn't move the
            // slider up under the finger. It only shows (and counts) once there is a value.
            Button("Next", action: onDone)
                .buttonStyle(ReplyStyle(color: .brand))
                .accessibilityIdentifier("effortDone")
                .opacity(effort == nil ? 0 : 1)
                .disabled(effort == nil)
                .accessibilityHidden(effort == nil)
        }
        .animation(.snappy, value: effort == nil)
    }

    static func color(_ score: Int) -> Color {
        switch Feeling(effort: score) {
        case .great: .brand
        case .okay: .warmColor
        case .tough: .heart
        }
    }
}

/// T6: "Any complaints?" 1–10 with faces (Isala style). "None" answers 1 at once; the slider works like the
/// effort one (only a drag sets a value), with "Next" once it has one.
struct ComplaintPicker: View {
    @Binding var score: Int?
    var onDone: (Int) -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                if let score {
                    Text(Complaint.face(score)).font(.system(size: 30))
                    Text("\(score)").font(.system(size: 34, weight: .heavy)).monospacedDigit()
                        .foregroundStyle(Self.color(score))
                        .contentTransition(.numericText())
                    Text(Complaint.label(score)).font(.headline).foregroundStyle(.secondary)
                } else {
                    Label("Slide if anything holds you back", systemImage: "hand.point.up.left.fill")
                        .font(.headline).foregroundStyle(.secondary)
                        .frame(height: 41)
                }
                Spacer()
            }
            .animation(.snappy, value: score)
            ScoreTrack(value: $score, range: Complaint.range, color: Self.color, name: "Complaints",
                       valueText: { "\($0), \(Complaint.label($0))" }, identifier: "complaintSlider")
            HStack(spacing: 8) {
                Button("None") { onDone(1) }
                    .buttonStyle(ReplyStyle(color: .brand))
                    .accessibilityIdentifier("complaint-none")
                Button("Next") { if let score { onDone(score) } }
                    .buttonStyle(ReplyStyle(color: score.map(Self.color) ?? .secondary))
                    .accessibilityIdentifier("complaintDone")
                    .opacity(score == nil ? 0.35 : 1)
                    .disabled(score == nil)
            }
        }
        .animation(.snappy, value: score == nil)
    }

    static func color(_ score: Int) -> Color {
        score <= Complaint.goOn ? .brand : score == 3 ? .warmColor : .heart
    }
}

/// The track: a tick mark per score, a fill and a thumb once there is a value, a dashed ghost thumb before.
private struct ScoreTrack: View {
    @Binding var value: Int?
    let range: ClosedRange<Int>
    let color: (Int) -> Color
    let name: String
    let valueText: (Int) -> String
    let identifier: String
    private let thumb: CGFloat = 28

    var body: some View {
        GeometryReader { geo in
            let usable = max(1, geo.size.width - thumb)
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.tertiarySystemFill)).frame(height: 8)
                    .padding(.horizontal, thumb / 2)
                HStack(spacing: 0) {
                    ForEach(range, id: \.self) { tick in
                        Circle().fill(Color.secondary.opacity(0.35)).frame(width: 4, height: 4)
                        if tick < range.upperBound { Spacer(minLength: 0) }
                    }
                }
                .padding(.horizontal, thumb / 2 - 2)
                if let value {
                    let x = position(of: value, usable: usable)
                    Capsule().fill(color(value))
                        .frame(width: x + thumb / 2, height: 8)
                    Circle().fill(.white)
                        .overlay(Circle().strokeBorder(color(value), lineWidth: 3))
                        .frame(width: thumb, height: thumb)
                        .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                        .offset(x: x)
                } else {
                    Circle().strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                        .frame(width: thumb, height: thumb)
                        .overlay(Image(systemName: "arrow.left.and.right").font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary))
                        .offset(x: usable / 2)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            // A minimum distance, so a tap alone sets nothing.
            .gesture(DragGesture(minimumDistance: 6).onChanged { drag in
                value = score(at: drag.location.x - thumb / 2, usable: usable)
            })
        }
        .frame(height: 44)
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue(value.map(valueText) ?? "Not rated")
        .accessibilityAdjustableAction { direction in
            let current = value ?? (range.lowerBound + range.upperBound) / 2
            switch direction {
            case .increment: value = min(range.upperBound, current + 1)
            case .decrement: value = max(range.lowerBound, current - 1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier(identifier)
    }

    private func position(of score: Int, usable: CGFloat) -> CGFloat {
        usable * CGFloat(score - range.lowerBound) / CGFloat(range.upperBound - range.lowerBound)
    }

    private func score(at x: CGFloat, usable: CGFloat) -> Int {
        let fraction = min(1, max(0, x / usable))
        return range.lowerBound + Int((fraction * CGFloat(range.upperBound - range.lowerBound)).rounded())
    }
}
