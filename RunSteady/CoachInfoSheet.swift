import SwiftUI

/// Behind "More…" in the check-in without the AI coach (PX8): what the coach adds, and what works without it. Only
/// claims what is built. The subscription (LAUNCH P2) gets its place here, instead of `availability`.
struct CoachInfoSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 14) {
                        TortoiseView().frame(width: 64)
                        Text("The AI coach").font(.title.weight(.heavy))
                    }
                    Text("With the AI coach, you can talk to Steady after a run, in your own words.")
                    VStack(alignment: .leading, spacing: 16) {
                        point("bubble.left.and.bubble.right.fill", "Ask anything about your run", "Steady answers from your runs and your plan.")
                        point("text.bubble.fill", "Tell it your way", "Type your answers instead of tapping them. Mention a sore knee, and your plan takes it easier.")
                        point("brain.head.profile", "Steady remembers", "What you mentioned last time still counts at your next check-in.")
                    }
                    card("Without it", "Your training plan, the watch app, your history and this check-in all work without the AI coach. Your plan still listens to how a run felt and to anything that hurts.")
                    card("What it uses", "Steady is an AI, not a person. To answer, it sends your chat, a summary of your runs and its notes about you to an AI model. Our server doesn't keep them.")
                    availability
                }
                .padding(20)
            }
            .background(Color.pageBackground)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("coachInfoClose")
                }
            }
        }
        .fontDesign(.rounded)
        .presentationDragIndicator(.visible)
    }

    private var availability: some View {
        Text("In this version, only a few testers have the AI coach.")
            .font(.footnote).foregroundStyle(.secondary)
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Color.brand).frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func card(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
