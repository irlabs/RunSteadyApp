import Foundation
import Testing
@testable import RunSteadyKit

/// The contract with server/src/runsteady_server/coach_proxy (its side: server/tests/test_coach.py).
struct CoachAPITests {
    private func data(_ json: String) -> Data { Data(json.utf8) }

    @Test func statusAvailable() {
        let body = data(#"{"available": true, "reason": null, "version": 3, "message_chars": 800}"#)
        #expect(CoachAvailability(status: 200, body: body) == .available(messageChars: 800))
    }

    @Test(arguments: [
        ("not_allowed", CoachUnavailable.notAllowed), ("off", .off), ("daily_limit", .dailyLimit),
        ("runner_limit", .runnerLimit), ("a_reason_from_later", .off),
    ])
    func statusUnavailable(reason: String, expected: CoachUnavailable) {
        let body = data(#"{"available": false, "reason": "\#(reason)", "version": 3, "message_chars": 1000}"#)
        #expect(CoachAvailability(status: 200, body: body) == .unavailable(expected))
    }

    @Test func statusWithoutAUsableAnswer() {
        #expect(CoachAvailability(status: nil, body: nil) == .unavailable(.unreachable))
        #expect(CoachAvailability(status: 500, body: data("oops")) == .unavailable(.unreachable))
        #expect(CoachAvailability(status: 200, body: data("<html>")) == .unavailable(.unreachable))
        #expect(CoachAvailability(status: 401, body: data(#"{"error": "unauthenticated"}"#)) == .unavailable(.refused))
    }

    @Test(arguments: [
        (403, "not_allowed", CoachUnavailable.notAllowed), (403, "off", .off), (429, "daily_limit", .dailyLimit),
        (429, "runner_limit", .runnerLimit), (429, "check_in_limit", .checkInLimit), (413, "too_long", .tooLong),
        (502, "model_failed", .modelFailed), (502, "a_reason_from_later", .unreachable),
    ])
    func refusals(status: Int, reason: String, expected: CoachUnavailable) {
        #expect(CoachUnavailable(status: status, body: data(#"{"error": "x", "reason": "\#(reason)"}"#)) == expected)
    }

    @Test func onlyAFailureIsWorthARetry() {
        #expect(CoachUnavailable.allCases.filter(\.canRetry) == [.modelFailed, .unreachable])
        // The request-per-hour limit has no reason.
        #expect(CoachUnavailable(status: 429, body: data(#"{"error": "too many requests"}"#)) == .unreachable)
    }

    @Test func theRequest() throws {
        let id = UUID()
        let call = CoachCall(.wrapUp, checkInID: id, facts: "F", messages: [.init(.coach, "How?"), .init(.runner, "Fine")])
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(call)) as? [String: Any])
        #expect(json["purpose"] as? String == "wrap-up")
        #expect(json["check_in_id"] as? String == id.uuidString)
        #expect(json["facts"] as? String == "F")
        #expect(json["messages"] as? [[String: String]] == [["role": "coach", "text": "How?"], ["role": "runner", "text": "Fine"]])
        #expect(json.count == 4)
    }

    @Test func emptyMessagesStayOutAndLongOldOnesAreCut() {
        let long = String(repeating: "é", count: 30)
        let call = CoachCall(.reply, checkInID: UUID(), facts: "F",
                             messages: [.init(.runner, long), .init(.coach, " \n"), .init(.runner, long)], messageChars: 10)
        #expect(call.messages.map(\.text.count) == [10, 30])
    }

    /// Python counts code points; an emoji can be several.
    @Test func lengthAsTheServerCounts() {
        #expect(CoachCall.length("👩‍🦰") == 3)
        #expect(CoachCall.length("knee") == 4)
    }

    @Test func answers() throws {
        let reply = try JSONDecoder().decode(CoachAnswer.self, from: data(#"{"text": "Hi", "version": 3, "model": "m"}"#))
        #expect(reply == CoachAnswer(text: "Hi", version: 3, model: "m"))
        let notes = try JSONDecoder().decode(CoachAnswer.self, from: data("""
            {"notes": {"new_notes": [{"text": "Knee", "kind": "injury"}], "resolve_ids": [], "mentioned_ids": ["a"]},
             "version": 3, "model": "m"}
            """))
        #expect(notes.notes == NoteExtraction(newNotes: [.init(text: "Knee", kind: .injury)], mentionedIds: ["a"]))
    }

    /// The kinds in the server's schema (coach_proxy/prompts.py NOTES_SCHEMA).
    @Test func noteKinds() {
        #expect(CoachNoteKind.allCases.map(\.rawValue) == ["injury", "life", "goal", "preference", "other"])
    }

    @Test func aSecondComplaintOnlyCountsWhenHigher() {
        var checkIn = CheckIn(feeling: .okay, comfortable: true, complaint: 3)
        let changed = [3, 1, 5].map { checkIn.raiseComplaint(to: $0) }
        #expect(changed == [false, false, true])
        #expect(checkIn.complaintScore == 5)
        #expect(checkIn.knee == CheckIn(feeling: .okay, comfortable: true, complaint: 5).knee)
        // From before T6, with only the knee answer.
        var old = CheckIn(feeling: .okay, comfortable: true, knee: .none)
        _ = old.raiseComplaint(to: 2)
        #expect(old.complaintScore == 2)
    }
}
