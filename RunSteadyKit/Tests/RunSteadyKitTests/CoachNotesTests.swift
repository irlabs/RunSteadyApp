import Foundation
import Testing
@testable import RunSteadyKit

@Suite struct CoachNotesTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func notesAgeOutAfterAboutThreeWeeks() {
        #expect(!CoachNotes.isStale(lastMentioned: t0, now: t0.addingTimeInterval(20 * 86_400)))
        #expect(CoachNotes.isStale(lastMentioned: t0, now: t0.addingTimeInterval(21 * 86_400)))
    }

    @Test func decodesTheExtractorJSON() throws {
        let json = #"{"new_notes":[{"text":"Left knee stiff on stairs","kind":"injury"}],"resolve_ids":["a"],"mentioned_ids":[]}"#
        let e = try JSONDecoder().decode(NoteExtraction.self, from: Data(json.utf8))
        #expect(e.newNotes == [.init(text: "Left knee stiff on stairs", kind: .injury)])
        #expect(e.resolveIds == ["a"])
    }

    @Test func modelMayResolveOrdinaryNotes() {
        let r = CoachNotes.apply(NoteExtraction(resolveIds: ["trip"]), openNotes: ["trip": .life])
        #expect(r.resolve == ["trip"])
        #expect(r.mention.isEmpty)
    }

    /// T17: "it's over" from the model neither closes an injury note nor restarts its 21 days.
    @Test func modelResolvingAnInjuryCountsAsNothing() {
        let r = CoachNotes.apply(NoteExtraction(resolveIds: ["knee"]), openNotes: ["knee": .injury])
        #expect(r.resolve.isEmpty)
        #expect(r.mention.isEmpty)
        // Also when the model lists the same note as mentioned.
        let both = CoachNotes.apply(NoteExtraction(resolveIds: ["knee"], mentionedIds: ["knee"]), openNotes: ["knee": .injury])
        #expect(both.resolve.isEmpty)
        #expect(both.mention.isEmpty)
    }

    @Test func aTextMentionOfAnInjuryStillCounts() {
        let r = CoachNotes.apply(NoteExtraction(mentionedIds: ["knee"]), openNotes: ["knee": .injury])
        #expect(r.mention == ["knee"])
    }

    /// A 4 opens a note; a 3 only follows the complaint table.
    @Test func aFourOpensAnInjuryNote() {
        #expect((1...3).allSatisfy { CoachNotes.injuryText(complaint: $0) == nil })
        #expect((4...10).allSatisfy { CoachNotes.injuryText(complaint: $0) != nil })
    }

    /// A 1 closes at once, a 2 the second time in a row, 3 or more starts over.
    @Test func aOneOrTwoGoodRunsInARowCloseAnInjuryNote() {
        func closes(_ scores: [Int]) -> Bool {
            CoachNotes.isOver(goodRuns: scores.reduce(0) { CoachNotes.goodRuns($0, afterComplaint: $1) })
        }
        #expect(!closes([]))
        #expect(closes([1]))
        #expect(!closes([2]))
        #expect(closes([2, 2]))
        #expect(closes([2, 1]))
        #expect(!closes([2, 3, 2]))
        #expect(closes([5, 1]))
        #expect(!closes([1, 4]))
    }

    @Test func onlyTheSlidersOwnNoteReadsAsAScore() throws {
        let text = try #require(CoachNotes.injuryText(complaint: 4))
        #expect(CoachNotes.isSliderText(text))
        #expect(!CoachNotes.isSliderText("Tendons sore"))
        #expect(CoachNotes.short(text) == "4 out of 10")
        #expect(CoachNotes.short(try #require(CoachNotes.injuryText(complaint: 10))) == "10 out of 10")
    }

    @Test func longNotesAreCutAtAWord() {
        #expect(CoachNotes.short(" Tendons sore. ") == "Tendons sore")
        let short = CoachNotes.short("Both shins feel tight on the outside, a bit like last week on the stairs")
        #expect(short == "Both shins feel tight on the outside, a…")
        #expect(short.count <= CoachNotes.shortLength + 1)
        #expect(CoachNotes.short(String(repeating: "x", count: 60)).count == CoachNotes.shortLength + 1)
    }

    @Test func unknownIdsAndBlankNotesAreDropped() {
        let e = NoteExtraction(newNotes: [.init(text: "  ", kind: .other)],
                               resolveIds: ["ghost"], mentionedIds: ["ghost", "trip"])
        let r = CoachNotes.apply(e, openNotes: ["trip": .life])
        #expect(r.new.isEmpty)
        #expect(r.resolve.isEmpty)
        #expect(r.mention == ["trip"])
    }
}
