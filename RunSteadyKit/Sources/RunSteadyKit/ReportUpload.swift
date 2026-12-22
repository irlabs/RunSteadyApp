import Foundation

/// What the phone does with the server's answer to one report (DR5). One at a time, so progress survives a stop.
public enum UploadVerdict: Equatable, Sendable {
    /// Stored: `sentAt`.
    case sent
    /// The server will never take this one (too big, schema refused): marked, and on with the next.
    case reject
    /// Not about this report (no network, server trouble, not registered, rate limit): try again later.
    case stop

    /// - Parameter status: the HTTP status, nil when there was no answer.
    public init(status: Int?) {
        switch status {
        case .some(200..<300): self = .sent
        case 401, 403, 404, 405, 408, 429: self = .stop
        case .some(400..<500): self = .reject
        default: self = .stop
        }
    }
}

/// The JSON body of an upload: what the server checks (schema version, ids, date), and the report itself, gzipped,
/// which it stores as is. base64 rather than a binary body, so it passes any function gateway unchanged.
public struct ReportEnvelope: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var reporterID: String
    public var sessionID: String
    /// yyyy-MM-dd
    public var day: String
    /// Feedback only: its timestamp in the file name (yyyyMMdd'T'HHmmss'Z'), so a retry overwrites itself.
    public var createdAt: String?
    public var gzip: Data

    private enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version", reporterID = "reporter_id", sessionID = "session_id", day
        case createdAt = "created_at", gzip
    }

    /// The report, stamped with the reporter's id.
    public init(_ report: DiagnosticReport, reporterID: UUID) throws {
        var report = report
        report.reporterID = reporterID
        schemaVersion = report.schemaVersion
        self.reporterID = reporterID.uuidString.lowercased()
        sessionID = report.sessionID.uuidString.lowercased()
        day = report.day
        gzip = try Gzip.compress(JSONEncoder().encode(report))
    }

    public init(_ feedback: ReportFeedback, reporterID: UUID) throws {
        var feedback = feedback
        feedback.reporterID = reporterID
        schemaVersion = feedback.schemaVersion
        self.reporterID = reporterID.uuidString.lowercased()
        sessionID = feedback.sessionID.uuidString.lowercased()
        day = DiagnosticReport.day(feedback.createdAt, timeZone: .gmt)
        createdAt = Self.stamp(feedback.createdAt)
        gzip = try Gzip.compress(JSONEncoder().encode(feedback))
    }

    static func stamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d%02d%02dT%02d%02d%02dZ", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0,
                      c.minute ?? 0, c.second ?? 0)
    }
}

/// A gzip file (RFC 1952) around Foundation's raw deflate.
public enum Gzip {
    public static func compress(_ data: Data) throws -> Data {
        let deflated = try (data as NSData).compressed(using: .zlib) as Data
        var result = Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0xFF])
        result.append(deflated)
        for value in [crc32(data), UInt32(truncatingIfNeeded: data.count)] {
            withUnsafeBytes(of: value.littleEndian) { result.append(contentsOf: $0) }
        }
        return result
    }

    static func crc32(_ data: Data) -> UInt32 {
        ~data.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }

    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? (value >> 1) ^ 0xEDB8_8320 : value >> 1 }
    }
}
