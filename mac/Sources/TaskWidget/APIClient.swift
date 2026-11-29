// Thin HTTPS client. Never logs URLs, headers or bodies.
import Foundation

enum APIError: Error, LocalizedError {
    case noKey
    case offline
    case http(Int, String, String) // status, error code, message

    var errorDescription: String? {
        switch self {
        case .noKey: return "还没有钥匙"
        case .offline: return "离线中"
        case .http(let code, _, let msg): return "\(code): \(msg)"
        }
    }

    /// 4xx means the request itself is wrong: retrying will not help. Except "in_progress":
    /// the first copy of this write is still running on the server, so keep it queued.
    var isPermanent: Bool {
        if case .http(let code, let error, _) = self {
            return (400..<500).contains(code) && code != 408 && code != 429 && !(code == 409 && error == "in_progress")
        }
        return false
    }
}

struct APIClient {
    static let defaultBaseURL = "http://127.0.0.1:8787"

    var baseURL: String {
        prefs.string(forKey: "apiBaseURL") ?? APIClient.defaultBaseURL
    }

    /// The key only ever travels over HTTPS, or plain HTTP to this Mac itself.
    static func isAllowedBaseURL(_ s: String) -> Bool {
        guard let u = URLComponents(string: s), u.user == nil, u.password == nil, let host = u.host, !host.isEmpty else { return false }
        if u.scheme == "https" { return true }
        return u.scheme == "http" && (host == "127.0.0.1" || host == "localhost")
    }

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    func send(_ method: String, _ path: String, body: Data? = nil, idempotencyKey: String? = nil) async throws -> Data {
        guard let key = Keychain.read() else { throw APIError.noKey }
        guard APIClient.isAllowedBaseURL(baseURL), let url = URL(string: baseURL + path) else {
            throw APIError.http(0, "bad_base_url", "API address must be https")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let idempotencyKey { req.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key") }
        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await session.data(for: req)
        } catch {
            throw APIError.offline
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            throw APIError.http(code, obj?["error"] as? String ?? "error", obj?["message"] as? String ?? "error")
        }
        return data
    }

    func get<T: Decodable>(_ path: String, as: T.Type) async throws -> T {
        try JSON.decoder.decode(T.self, from: try await send("GET", path))
    }
}
