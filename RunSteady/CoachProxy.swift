import Foundation
import RunSteadyKit

/// PX1: this phone's id at the coach proxy, and its secret. Not the push install's (`InstallCredentials`): the server must
/// not know which install chats, and that one is replaced after a 401. This one never is: the server's allowlist names it,
/// so a new one would silently cost the runner their coach. One per phone; a new phone gets a new id.
struct CoachCredentials: Codable, Equatable {
    let coachID: UUID
    let secret: String

    private static let keychain = KeychainItem<CoachCredentials>(service: "nl.irlabs.runsteady.coach")

    /// The stored ones, made the first time. nil when the Keychain can't be read now (a background launch before the
    /// first unlock): then there may be one, so none is made.
    static func current() -> CoachCredentials? {
        #if targetEnvironment(simulator)
        if let fixed { return fixed }
        #endif
        switch keychain.read() {
        case .value(let credentials): return credentials
        case .unreadable:
            Diag.log("Coach", "Coach id can't be read from the Keychain")
            return nil
        case .missing:
            let new = CoachCredentials(coachID: UUID(), secret: RandomSecret.generate())
            guard keychain.add(new) else {
                Diag.log("Coach", "Keychain save of the coach id failed")
                return nil
            }
            Diag.log("Coach", "New coach id")
            return new
        }
    }

    #if targetEnvironment(simulator)
    /// Fixed ones from the gitignored `Shared/RelayConfig.plist`: erasing a Simulator makes a new id.
    private static var fixed: CoachCredentials? {
        guard let id = Relay.config("COACH_ID").flatMap(UUID.init(uuidString:)),
              let secret = Relay.config("COACH_SECRET") else { return nil }
        return CoachCredentials(coachID: id, secret: secret)
    }
    #endif
}

/// The coach behind our own server (PX5–PX7). Chat and facts go in the request only: never in a log line.
struct ProxyCoach: Coach {
    func status() async -> CoachAvailability {
        // As long as the function may run: a cold start and a sleeping database can take most of a minute.
        let (status, body) = await send("GET", "coach/status", timeout: 90)
        return CoachAvailability(status: status, body: body)
    }

    func ask(_ call: CoachCall) async throws -> CoachAnswer {
        // The server gives the model a minute at most.
        let (status, body) = await send("POST", "coach", body: try JSONEncoder().encode(call), timeout: 75)
        guard status == 200, let body, let answer = try? JSONDecoder().decode(CoachAnswer.self, from: body) else {
            throw CoachUnavailable(status: status, body: body)
        }
        return answer
    }

    private func send(_ method: String, _ path: String, body: Data? = nil, timeout: TimeInterval) async -> (Int?, Data?) {
        guard let credentials = CoachCredentials.current() else { return (nil, nil) }
        var request = Relay.request(method, path, body: body, as: credentials.coachID, in: "X-Coach-Id",
                                    secret: credentials.secret)
        request.timeoutInterval = timeout
        let start = Date()
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = Relay.status(response)
            // Only a refusal says why; an answer's body is the chat.
            let why = status == 200 ? "" : " (\(CoachUnavailable(status: status, body: data).rawValue))"
            Diag.log("Coach", "\(method) /\(path): \(status ?? 0)\(why) in \(String(format: "%.1f", -start.timeIntervalSinceNow)) s")
            return (status, data)
        } catch {
            Diag.log("Coach", "\(method) /\(path) failed: \(error.localizedDescription)")
            return (nil, nil)
        }
    }
}

/// Fails with `.unreachable` when `work` takes longer than `seconds`, and cancels it.
func withDeadline<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask(operation: work)
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw CoachUnavailable.unreachable
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}
