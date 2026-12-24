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
    static let api: URL = config("RUNSTEADY_API_URL").flatMap(URL.init(string:)) ?? defaultAPI

    /// A value from `RelayConfig.plist`; nil without the file or when it's empty.
    static func config(_ key: String) -> String? {
        guard let url = Bundle.main.url(forResource: "RelayConfig", withExtension: "plist"),
              let value = NSDictionary(contentsOf: url)?[key] as? String, !value.isEmpty else { return nil }
        return value
    }

    private static let appVersion = AppVersion(infoDictionary: Bundle.main.infoDictionary).header

    /// A JSON POST to `path` with the install credentials.
    static func request(_ path: String, json: [String: Any], credentials: InstallCredentials) throws -> URLRequest {
        request("POST", path, body: try JSONSerialization.data(withJSONObject: json), credentials: credentials)
    }

    static func request(_ method: String, _ path: String, body: Data?, credentials: InstallCredentials) -> URLRequest {
        request(method, path, body: body, as: credentials.installID, in: "X-Install-Id", secret: credentials.secret)
    }

    /// - Parameter header: which id it is. A request carries one: the server must not learn which install chats (PX2).
    static func request(_ method: String, _ path: String, body: Data?, as id: UUID, in header: String,
                        secret: String) -> URLRequest {
        var request = URLRequest(url: api.appendingPathComponent(path))
        request.httpMethod = method
        // As long as the server function may run (deploy: timeout=90s). A cold call (instance start,
        // then the database wakes) can take ~30 s; the default 60 s would give up on a slow one.
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(id.uuidString, forHTTPHeaderField: header)
        request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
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

/// 32 random bytes, base64url without padding (43 characters).
enum RandomSecret {
    static func generate() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "no random bytes")
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// One Codable value in the Keychain. Readable after the first unlock since boot, so also in a background launch (a
/// WatchConnectivity wake while the phone is locked). Doesn't move to another device.
struct KeychainItem<Value: Codable> {
    let service: String

    enum Found {
        case value(Value)
        /// There is none.
        case missing
        /// There may be one, but it can't be read now (before the first unlock), or not at all.
        case unreadable
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "credentials"]
    }

    func read() -> Found {
        var item: CFTypeRef?
        var search = query
        search[kSecReturnData as String] = true
        let status = SecItemCopyMatching(search as CFDictionary, &item)
        guard status != errSecItemNotFound else { return .missing }
        guard status == errSecSuccess, let data = item as? Data,
              let value = try? JSONDecoder().decode(Value.self, from: data) else { return .unreadable }
        return .value(value)
    }

    /// Fails when there is one already.
    func add(_ value: Value) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func delete() { SecItemDelete(query as CFDictionary) }
}

/// This app install's id and secret (K3b). The server keeps only a hash of the secret.
struct InstallCredentials: Codable, Equatable {
    let installID: UUID
    let secret: String

    static func generate() -> InstallCredentials {
        InstallCredentials(installID: UUID(), secret: RandomSecret.generate())
    }

    var shortID: String { installID.short }

    private static let keychain = KeychainItem<InstallCredentials>(service: "nl.irlabs.runsteady.install")

    /// The stored credentials, if any.
    static func load() -> InstallCredentials? {
        guard case .value(let credentials) = keychain.read() else { return nil }
        return credentials
    }

    @discardableResult
    func save() -> Bool {
        Self.keychain.delete()
        return Self.keychain.add(self)
    }

    static func delete() { keychain.delete() }
}
