import CryptoKit
import Foundation
import Security

struct APIError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }
}

struct AgentKey: Decodable, Identifiable {
    let id: String
    let label: String
    let createdAt: Double
    let lastUsedAt: Double?
}

struct NewAgentKey: Decodable, Identifiable {
    let id: String
    let label: String
    let key: String
}

struct User: Codable { let id: String; let name: String? }

/// A code the phone shows while an agent signs in, and whether one has.
struct Pairing: Decodable { let id: String; let code: String; let expiresAt: Double }
struct PairingStatus: Decodable { let status: String; let agent: String? }
struct Agents: Decodable { let chatgpt: URL? }

struct API {
    nonisolated static let host = "tours.varunrau.com"
    static let origin: URL = {
        #if DEBUG
        // Lets a simulator build use a server on this Mac.
        if let local = ProcessInfo.processInfo.environment["TG_ORIGIN"].flatMap(URL.init) { return local }
        #endif
        return URL(string: "https://\(host)")!
    }()
    static let sampleTourID = "ZUbnHFDensgjW6"

    var token: String?
    /// Purchases of tours the App Store signed, sent when opening a tour so the server sends all of it.
    var purchases: [String] = []

    private struct Failure: Decodable { let error: String }
    private struct Empty: Decodable {}

    func data(_ method: String = "GET", _ path: String, body: (any Encodable)? = nil) async throws -> Data {
        var request = URLRequest(url: Self.origin.appending(path: path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = method
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if method == "GET", path.hasPrefix("v1/tours/"), !purchases.isEmpty { request.setValue(purchases.joined(separator: ","), forHTTPHeaderField: "X-Purchases") }
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard 200..<300 ~= status else {
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error ?? String(localized: "The server returned an error (\(status)).")
            throw APIError(status: status, message: message)
        }
        return data
    }

    private func call<T: Decodable>(_ method: String = "GET", _ path: String, body: (any Encodable)? = nil) async throws -> T {
        try JSONDecoder.api.decode(T.self, from: await data(method, path, body: body))
    }

    func signIn(identityToken: String, nonce: String, name: String?) async throws -> (token: String, user: User) {
        struct Reply: Decodable { let token: String; let user: User }
        var body = ["identity_token": identityToken, "nonce": nonce]
        body["name"] = name
        let reply: Reply = try await call("POST", "v1/auth/apple", body: body)
        return (reply.token, reply.user)
    }

    func me() async throws -> User { try await call("GET", "v1/me") }
    func tours() async throws -> [Listing] {
        struct Reply: Decodable { let tours: [Listing] }
        let reply: Reply = try await call("GET", "v1/tours")
        return reply.tours
    }
    func tour(_ id: String) async throws -> Tour { try await call("GET", "v1/tours/\(id)") }
    func setAnyoneCanEdit(_ id: String, _ on: Bool) async throws -> Tour { try await call("PATCH", "v1/tours/\(id)", body: ["anyone_can_edit": on]) }
    func invite(_ code: String) async throws -> Invite { try await call("GET", "v1/invites/\(code)") }
    func accept(_ code: String) async throws { let _: Empty = try await call("POST", "v1/invites/\(code)") }
    func recordPurchase(_ transaction: String) async throws { let _: Empty = try await call("POST", "v1/purchases", body: ["transaction": transaction]) }
    func partner() async throws -> PartnerSummary { try await call("GET", "v1/partner") }
    func setPrice(_ id: String, dollars: Double?) async throws -> Tour { try await call("PUT", "v1/tours/\(id)/price", body: PriceChange(priceUsd: dollars)) }
    func payoutsLink() async throws -> URL { let link: Link = try await call("POST", "v1/partner/payouts"); return link.url }
    private struct PriceChange: Encodable {
        let priceUsd: Double?
        enum CodingKeys: String, CodingKey { case priceUsd = "price_usd" }
        func encode(to encoder: any Encoder) throws { var c = encoder.container(keyedBy: CodingKeys.self); try c.encode(priceUsd, forKey: .priceUsd) }
    }
    private struct Link: Decodable { let url: URL }
    func deleteTour(_ id: String) async throws { let _: Empty = try await call("DELETE", "v1/tours/\(id)") }
    func save(_ id: String) async throws { let _: Empty = try await call("PUT", "v1/saved/\(id)") }
    func unsave(_ id: String) async throws { let _: Empty = try await call("DELETE", "v1/saved/\(id)") }
    func agentKeys() async throws -> [AgentKey] {
        struct Reply: Decodable { let keys: [AgentKey] }
        let reply: Reply = try await call("GET", "v1/agent-keys")
        return reply.keys
    }
    func createAgentKey(label: String) async throws -> NewAgentKey { try await call("POST", "v1/agent-keys", body: ["label": label]) }
    func startPairing() async throws -> Pairing { try await call("POST", "v1/connect") }
    func pairingStatus(_ id: String) async throws -> PairingStatus { try await call("GET", "v1/connect/\(id)") }
    func agents() async throws -> Agents { try await call("GET", "v1/agents") }
    func revokeAgentKey(_ id: String) async throws { let _: Empty = try await call("DELETE", "v1/agent-keys/\(id)") }
    func signOut() async throws { let _: Empty = try await call("DELETE", "v1/session") }
    func deleteAccount() async throws { let _: Empty = try await call("DELETE", "v1/me") }
}

enum Keychain {
    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.varunrau.tourguide", kSecAttrAccount: "session"]

    static var token: String? {
        get {
            var out: CFTypeRef?
            let q = query.merging([kSecReturnData: true]) { $1 }
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        set {
            SecItemDelete(query as CFDictionary)
            guard let newValue else { return }
            let q = query.merging([kSecValueData: Data(newValue.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
            SecItemAdd(q as CFDictionary, nil)
        }
    }
}

func sha256(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
}
