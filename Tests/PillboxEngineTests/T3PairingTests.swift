import Foundation
import Testing
@testable import PillboxEngine

private struct FakeHTTP: T3HTTPTransport {
    let response: Data
    let check: @Sendable (URLRequest) -> Void
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        check(request)
        return (response, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

struct T3PairingTests {
    @Test func exchangeRequestsReadOnlyScopes() async throws {
        let transport = FakeHTTP(response: Data(#"{"access_token":"secret","token_type":"Bearer","expires_in":3600,"scope":"orchestration:read diagnostics:read"}"#.utf8)) { request in
            #expect(request.url?.absoluteString == "http://127.0.0.1:3773/oauth/token")
            #expect(request.httpMethod == "POST")
            let body = String(data: request.httpBody!, encoding: .utf8)!
            #expect(body.contains("subject_token=ABCDEFGH2345"))
            #expect(body.contains("orchestration%3Aread"))
            #expect(body.contains("diagnostics%3Aread"))
        }
        let client = T3Pairing(baseURL: URL(string: "http://127.0.0.1:3773")!, transport: transport)
        let grant = try await client.exchange(code: "abcdefgh2345")
        #expect(grant.token == "secret")
    }
}

private final class MemoryCredentials: CredentialStore, @unchecked Sendable {
    var value: Data?
    func load() throws -> Data? { value }
    func save(_ data: Data) throws { value = data }
}

@Test func credentialRoundTrip() throws {
    let store = MemoryCredentials()
    let grant = T3Grant(token: "secret", expiresAt: Date(timeIntervalSince1970: 100))
    try store.saveGrant(grant)
    #expect(try store.loadGrant()?.token == "secret")
}
