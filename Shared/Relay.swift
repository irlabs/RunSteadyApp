import Foundation
import RunSteadyKit
import Security

/// The check-in push relay (K3, server/README.md "Relay API"). The phone makes the install
/// credentials and registers; the watch gets them from the phone (application context) and
/// reports the end of a run. Both send them with every request, and their app version (DA2).
enum Relay {
    static let defaultAPI = URL(string: "https://api.runsteady.irlabs.nl")!

    /// The relay to talk to: `RUNSTEADY_API_URL` from the gitignored `Shared/RelayConfig.plist` (copy
    /// the `.example`; e.g. the dev namespace's own URL), else api.runsteady.irlabs.nl.
    static let api: URL = {
        guard let url = Bundle.main.url(forResource: "RelayConfig", withExtension: "plist"),
              let dict = NSDictionary(contentsOf: url) as? [String: Any],
              let string = dict["RUNSTEADY_API_URL"] as? String, !string.isEmpty,
              let api = URL(string: string) else { return defaultAPI }
        return api
    }()

    private static let appVersion = AppVersion(infoDictionary: Bundle.main.infoDictionary).header

    /// A JSON POST to `path` with the install credentials.
    static func request(_ path: String, json: [String: Any], credentials: InstallCredentials) throws -> URLRequest {
        request("POST", path, body: try JSONSerialization.data(withJSONObject: json), credentials: credentials)
    }

    static func request(_ method: String, _ path: String, body: Data?, credentials: InstallCredentials) -> URLRequest {
        var request = URLRequest(url: api.appendingPathComponent(path))
        request.httpMethod = method
        // As long as the server function may run (deploy: timeout=90s). A cold call (instance start,
        // then the database wakes) can take ~30 s; the default 60 s would give up on a slow one.
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(credentials.installID.uuidString, forHTTPHeaderField: "X-Install-Id")
        request.setValue("Bearer \(credentials.secret)", forHTTPHeaderField: "Authorization")
        request.setValue(appVersion, forHTTPHeaderField: "X-App-Version")
        request.httpBody = body
        return request
    }

    static func status(_ response: URLResponse?) -> Int? { (response as? HTTPURLResponse)?.statusCode }

    /// "200 {…}" for the log: status and the start of the body.
    static func describe(_ response: URLResponse?, _ data: Data?) -> String {
        let status = status(response).map(String.init) ?? "no response"
        let body = data.flatMap { String(data: $0.prefix(300), encoding: .utf8) } ?? ""
        return body.isEmpty ? status : "\(status) \(body)"
    }

    static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

/// This app install's id and secret (K3b). The server keeps only a hash of the secret.
struct InstallCredentials: Codable, Equatable {
    let installID: UUID
    /// 32 random bytes, base64url without padding (43 characters).
    let secret: String

    static func generate() -> InstallCredentials {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "no random bytes")
        let secret = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return InstallCredentials(installID: UUID(), secret: secret)
    }

    var shortID: String { installID.short }

    // MARK: Keychain

    private static let service = "nl.irlabs.runsteady.install"
    private static let account = "credentials"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    /// The stored credentials, if any. Readable after the first unlock since boot, so also in a
    /// background launch (a WatchConnectivity wake while the phone is locked).
    static func load() -> InstallCredentials? {
        var item: CFTypeRef?
        var search = query
        search[kSecReturnData as String] = true
        guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(InstallCredentials.self, from: data)
    }

    @discardableResult
    func save() -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        SecItemDelete(Self.query as CFDictionary)
        var item = Self.query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete() { SecItemDelete(query as CFDictionary) }
}
