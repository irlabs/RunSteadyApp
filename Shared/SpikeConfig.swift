import Foundation

/// K2 spike: where the push relay lives and the dev-only spike token. Both apps read the gitignored
/// `Shared/SpikeSecrets.plist` (copy `SpikeSecrets.example.plist`; the token is `RUNSTEADY_SPIKE_TOKEN`
/// in `server/deploy/dev.env`). Without it the spike only logs that it has no token. Goes in K3b
/// (install credentials replace the token).
struct SpikeConfig {
    static let defaultAPI = URL(string: "https://api.runsteady.irlabs.nl")!

    let api: URL
    let token: String

    static let current: SpikeConfig? = {
        guard let url = Bundle.main.url(forResource: "SpikeSecrets", withExtension: "plist"),
              let dict = NSDictionary(contentsOf: url) as? [String: Any],
              let token = dict["RUNSTEADY_SPIKE_TOKEN"] as? String, !token.isEmpty else { return nil }
        let api = (dict["RUNSTEADY_API_URL"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        return SpikeConfig(api: api ?? defaultAPI, token: token)
    }()

    /// A JSON POST to `path` on the relay with the spike token.
    func request(_ path: String, json: [String: Any]) throws -> URLRequest {
        var request = URLRequest(url: api.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: json)
        return request
    }

    /// "200 {…}" for the log: status and the start of the body.
    static func describe(_ response: URLResponse?, _ data: Data?) -> String {
        let status = (response as? HTTPURLResponse).map { "\($0.statusCode)" } ?? "no response"
        let body = data.flatMap { String(data: $0.prefix(300), encoding: .utf8) } ?? ""
        return body.isEmpty ? status : "\(status) \(body)"
    }
}
