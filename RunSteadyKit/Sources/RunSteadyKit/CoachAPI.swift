import Foundation

/// The coach proxy (PX5–PX7, server/README.md "Coach API"): what the app sends and gets back. Instructions, model and
/// effort live on the server; the app sends facts and the chat.
///
/// Why there's no coach right now. The raw values are the server's reasons (coach_proxy/limits.py), up to the last two.
public enum CoachUnavailable: String, Error, Hashable, Sendable, CaseIterable {
    /// This phone's coach id isn't on the server's list.
    case notAllowed = "not_allowed"
    /// Switched off on the server.
    case off
    /// Everyone together used up today's budget.
    case dailyLimit = "daily_limit"
    /// This phone's calls for today.
    case runnerLimit = "runner_limit"
    /// The messages in this check-in.
    case checkInLimit = "check_in_limit"
    case tooLong = "too_long"
    /// The model gave no (usable) answer.
    case modelFailed = "model_failed"
    /// The server knows this id with another secret (401).
    case refused
    /// Offline, too slow, or a server error.
    case unreachable

    /// From an answer that isn't a 200. nil: there was no answer.
    public init(status: Int?, body: Data?) {
        struct Refusal: Decodable { let reason: String? }
        let reason = body.flatMap { try? JSONDecoder().decode(Refusal.self, from: $0) }?.reason
        self = if status == 401 { .refused } else { reason.flatMap(Self.init(rawValue:)) ?? .unreachable }
    }

    /// Asking again may help now.
    public var canRetry: Bool { self == .modelFailed || self == .unreachable }

    /// The runner doesn't have the AI coach: the check-in offers to tell what it is.
    public var needsCoach: Bool { self == .notAllowed }

    /// What the check-in says instead of its text field.
    public var line: String {
        switch self {
        case .notAllowed:
            "Chatting with Steady is part of the AI coach." // the check-in puts "More…" behind it
        case .runnerLimit:
            "That's all the chat for today. Your check-in is saved and your plan works as usual."
        case .checkInLimit, .tooLong:
            "That's all the chat for this check-in. It's saved, and your plan works as usual."
        case .off, .dailyLimit, .modelFailed, .refused, .unreachable:
            "Steady can't chat right now. Your check-in is saved and your plan works as usual."
        }
    }
}

/// `GET /coach/status`.
public enum CoachAvailability: Hashable, Sendable {
    /// Not asked yet, or no answer yet.
    case unknown
    /// `messageChars`: the longest message the server takes.
    case available(messageChars: Int)
    case unavailable(CoachUnavailable)

    public init(status: Int?, body: Data?) {
        struct Answer: Decodable {
            let available: Bool
            let reason: String?
            let message_chars: Int?
        }
        guard status == 200, let answer = body.flatMap({ try? JSONDecoder().decode(Answer.self, from: $0) }) else {
            self = .unavailable(CoachUnavailable(status: status, body: body))
            return
        }
        self = answer.available ? .available(messageChars: answer.message_chars ?? CoachCall.messageChars)
            // A reason from a newer server: not available is all this app needs to know.
            : .unavailable(answer.reason.flatMap(CoachUnavailable.init(rawValue:)) ?? .off)
    }

    /// For the diagnostics screen: is this phone's id on the server's list?
    public var allowedLine: String {
        switch self {
        case .unknown: "Checking…"
        case .available: "Yes"
        case .unavailable(.notAllowed): "No"
        case .unavailable(.refused): "No: the server knows this id with another secret"
        case .unavailable(.unreachable): "Can't reach the server"
        case .unavailable(let reason): "Yes, but not available now (\(reason.rawValue))"
        }
    }
}

/// The body of `POST /coach`.
public struct CoachCall: Encodable, Hashable, Sendable {
    public enum Purpose: String, Encodable, Sendable { case wrapUp = "wrap-up", reply, extract }

    public struct Message: Encodable, Hashable, Sendable {
        public enum Role: String, Encodable, Sendable { case runner, coach }
        public var role: Role
        public var text: String

        public init(_ role: Role, _ text: String) {
            self.role = role
            self.text = text
        }
    }

    /// The server's default, until its status says otherwise.
    public static let messageChars = 1000

    public var purpose: Purpose
    /// Random, one per check-in. Never the session id: the diagnostics reports use that.
    public var checkInID: UUID
    public var facts: String
    public var messages: [Message]

    /// - Parameter messageChars: an older message that's longer (from before the limit) is cut, or it would block the
    ///   chat for good. The last one goes as it is: the check-in doesn't let a longer one be sent.
    public init(_ purpose: Purpose, checkInID: UUID, facts: String, messages: [Message],
                messageChars: Int = CoachCall.messageChars) {
        self.purpose = purpose
        self.checkInID = checkInID
        self.facts = facts
        var messages = messages.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        for index in messages.indices.dropLast() where Self.length(messages[index].text) > messageChars {
            messages[index].text = String(String.UnicodeScalarView(messages[index].text.unicodeScalars.prefix(messageChars)))
        }
        self.messages = messages
    }

    /// Counted as the server does: Unicode scalars, not what looks like one character.
    public static func length(_ text: String) -> Int { text.unicodeScalars.count }

    enum CodingKeys: String, CodingKey {
        case purpose, facts, messages
        case checkInID = "check_in_id"
    }
}

/// A 200 from `POST /coach`: `text`, or `notes` for an extraction, and what it was made with (for the reports).
public struct CoachAnswer: Decodable, Hashable, Sendable {
    public var text: String?
    public var notes: NoteExtraction?
    public var version: Int
    public var model: String

    public init(text: String? = nil, notes: NoteExtraction? = nil, version: Int, model: String) {
        self.text = text
        self.notes = notes
        self.version = version
        self.model = model
    }
}

/// "Something hurts" after the wrap-up (PX8): a second complaint score in the same check-in only counts when it's higher.
/// A lower one would count as another good run on an open injury note, and could close it after a single run.
extension CheckIn {
    /// - Returns: whether it changed.
    public mutating func raiseComplaint(to score: Int) -> Bool {
        guard score > complaintScore else { return false }
        let raised = CheckIn(feeling: feeling, comfortable: comfortable, complaint: score)
        (complaint, knee) = (raised.complaint, raised.knee)
        return true
    }
}
