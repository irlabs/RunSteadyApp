import Foundation

/// What a coach note is about. Only `injury` ever touches the plan, and only to make it more careful.
public enum CoachNoteKind: String, Codable, Sendable, CaseIterable {
    case injury, life, goal, preference, other

    public var title: String {
        switch self {
        case .injury: "Injury"
        case .life: "Life"
        case .goal: "Goal"
        case .preference: "Preference"
        case .other: "Note"
        }
    }
}

/// What the note extractor returns for one chat message (see `CoachNotes.apply`).
public struct NoteExtraction: Codable, Hashable, Sendable {
    public struct NewNote: Codable, Hashable, Sendable {
        public var text: String
        public var kind: CoachNoteKind

        public init(text: String, kind: CoachNoteKind) {
            self.text = text
            self.kind = kind
        }
    }

    public var newNotes: [NewNote]
    public var resolveIds: [String]
    public var mentionedIds: [String]

    public init(newNotes: [NewNote] = [], resolveIds: [String] = [], mentionedIds: [String] = []) {
        self.newNotes = newNotes
        self.resolveIds = resolveIds
        self.mentionedIds = mentionedIds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        newNotes = try c.decode([NewNote].self, forKey: .newNotes)
        resolveIds = try c.decode([String].self, forKey: .resolveIds)
        mentionedIds = try c.decodeIfPresent([String].self, forKey: .mentionedIds) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case newNotes = "new_notes"
        case resolveIds = "resolve_ids"
        case mentionedIds = "mentioned_ids"
    }
}

/// The deterministic side of coach notes: when they open, age out, and what the model may change.
public enum CoachNotes {
    /// Notes resolve after about three weeks without a mention.
    public static let resolveAfterDays = 21

    public static func isStale(lastMentioned: Date, now: Date) -> Bool {
        now.timeIntervalSince(lastMentioned) >= Double(resolveAfterDays) * 86_400
    }

    /// T17: an injury note also closes after this many checked-in runs in a row with complaints of 2 or less.
    public static let goodRunsToClose = 3

    /// The good runs in a row on an injury note after a complaint score answered it: 3 or more starts over.
    public static func goodRuns(_ count: Int, afterComplaint score: Int) -> Int {
        score > Complaint.goOn ? 0 : count + 1
    }

    public static func isOver(goodRuns: Int) -> Bool { goodRuns >= goodRunsToClose }

    /// The injury note a check-in knee answer opens, if any.
    public static func injuryText(for knee: PainLevel) -> String? {
        switch knee {
        case .none: nil
        case .mild: "A little sore in the knees or muscles after a run."
        case .painful: "Pain in the knees or muscles after a run."
        }
    }

    /// T6: the injury note a complaint score of 3 or more opens, as "A little sore" did.
    public static func injuryText(complaint score: Int) -> String? {
        score > Complaint.goOn ? "\(sliderPrefix)\(score) out of 10 (\(Complaint.label(score).lowercased()))." : nil
    }

    private static let sliderPrefix = "Complaints after a run: "

    /// The note came from the slider alone (`injuryText(complaint:)`), not from the runner's words.
    public static func isSliderText(_ text: String) -> Bool { text.hasPrefix(sliderPrefix) }

    static let shortLength = 40

    /// T17: a note's text as the complaint question names it: "Tendons sore", "3 out of 10" for the slider's own
    /// note; a long one is cut at a word.
    static func short(_ text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isSliderText(text) {
            text = String(text.dropFirst(sliderPrefix.count).prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces)
        }
        while text.last == "." { text.removeLast() }
        guard text.count > shortLength else { return text }
        let cut = text.prefix(shortLength)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }

    /// The changes to make for an extraction, given the open notes (id → kind).
    /// Unknown ids are dropped. The model may not resolve an injury note: that would make the plan less
    /// careful, so "it's over" counts as nothing (T17), not even as a mention: the complaint slider closes the
    /// note, or it ages out on its own.
    public static func apply(_ extraction: NoteExtraction, openNotes: [String: CoachNoteKind])
        -> (new: [NoteExtraction.NewNote], resolve: Set<String>, mention: Set<String>) {
        let over = Set(extraction.resolveIds.filter { openNotes[$0] != nil })
        let resolve = over.filter { openNotes[$0] != .injury }
        let mention = Set(extraction.mentionedIds.filter { openNotes[$0] != nil }).subtracting(over)
        let new = extraction.newNotes
            .map { NoteExtraction.NewNote(text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), kind: $0.kind) }
            .filter { !$0.text.isEmpty }
        return (new, resolve, mention)
    }
}
