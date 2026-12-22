import Foundation

/// The runner's settings. ST1 adds the rest (tone, warm-up/cool-down, voice, reminders); a missing key means
/// its default, so older stored values and reports keep loading.
public struct AppSettings: Codable, Hashable, Sendable {
    /// The UserDefaults keys, the same before and after the settings screen (ST3) exists.
    public enum Key {
        public static let diagnosticsReports = "diagnosticsReports"
    }

    /// Phase DR: send diagnostics reports. Off by default (opt-in).
    public var diagnosticsReports: Bool

    public init(diagnosticsReports: Bool = false) {
        self.diagnosticsReports = diagnosticsReports
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        diagnosticsReports = try c.decodeIfPresent(Bool.self, forKey: .diagnosticsReports) ?? false
    }
}
