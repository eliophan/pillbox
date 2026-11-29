import Foundation

protocol T3HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}
final class T3NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
enum T3LocalSession {
    static let shared = URLSession(configuration: .ephemeral, delegate: T3NoRedirectDelegate(), delegateQueue: nil)
}
struct T3URLSessionHTTP: T3HTTPTransport {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await T3LocalSession.shared.data(for: request)
    }
}
struct T3Grant: Codable, Sendable {
    let token: String
    let expiresAt: Date
    var environmentID: String = ""
}
enum T3PairingError: Error { case invalidCode, invalidResponse, rejected, invalidServer }
struct T3Pairing: Sendable {
    let baseURL: URL
    let transport: any T3HTTPTransport

    static func localURL(dataRoot: URL) throws -> URL {
        struct Runtime: Decodable { let port: Int }
        let data = try Data(contentsOf: dataRoot.appendingPathComponent(".t3/userdata/server-runtime.json"))
        let runtime = try JSONDecoder().decode(Runtime.self, from: data)
        guard (1...65535).contains(runtime.port), let url = URL(string: "http://127.0.0.1:\(runtime.port)") else { throw T3PairingError.invalidServer }
        return url
    }
    func exchange(code: String) async throws -> T3Grant {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count == 12, code.allSatisfy({ "23456789ABCDEFGHJKLMNPQRSTUVWXYZ".contains($0) }) else { throw T3PairingError.invalidCode }
        var request = URLRequest(url: baseURL.appendingPathComponent("oauth/token"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let fields = ["grant_type": "urn:ietf:params:oauth:grant-type:token-exchange", "subject_token": code,
                      "subject_token_type": "urn:t3:params:oauth:token-type:environment-bootstrap",
                      "requested_token_type": "urn:ietf:params:oauth:token-type:access_token", "client_label": "Pillbox",
                      "scope": "orchestration:read diagnostics:read", "client_device_type": "desktop", "client_os": "macos"]
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        request.httpBody = fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)" }.joined(separator: "&").data(using: .utf8)
        let requestedAt = Date()
        let (data, response) = try await transport.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else { throw T3PairingError.rejected }
        struct Token: Decodable { let access_token: String; let token_type: String; let expires_in: Double; let scope: String }
        let token = try JSONDecoder().decode(Token.self, from: data)
        let scopes = Set(token.scope.split(separator: " ").map(String.init))
        guard token.token_type == "Bearer", !token.access_token.isEmpty, token.access_token.utf8.count <= 16384,
              !token.access_token.utf8.contains(where: { $0 < 32 || $0 == 127 }), token.expires_in.isFinite, token.expires_in > 0,
              scopes.contains("orchestration:read"), scopes.isSubset(of: ["orchestration:read", "diagnostics:read"]) else { throw T3PairingError.invalidResponse }
        return T3Grant(token: token.access_token, expiresAt: requestedAt.addingTimeInterval(token.expires_in))
    }
}
