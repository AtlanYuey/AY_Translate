import Combine
import CryptoKit
import Foundation
import Security

/// The ChatGPT sign-in on this device: kept in the Keychain, renewed hourly,
/// and shared by every service that uses the ChatGPT plan.
@MainActor
final class ChatGPTSession: ObservableObject {
    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)

    @Published private(set) var account = ChatGPTAccount()
    private let keys: any APIKeyStoring
    private let defaults: UserDefaults
    private let transport: Transport
    private var renewal: Task<String, Error>?
    /// When another process (the app or its Share extension) stops being
    /// assumed to be renewing. A renewal replaces the token it was made with.
    private static let leaseKey = "chatgpt.renewing.until"

    init(keys: any APIKeyStoring, defaults: UserDefaults, transport: Transport? = nil) {
        self.keys = keys
        self.defaults = defaults
        self.transport = transport ?? Self.live
        reload()
    }

    var isSignedIn: Bool { account.session != nil }

    private static let live: Transport = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration, delegate: RejectAIRedirects(), delegateQueue: nil)
        return { try await session.data(for: $0) }
    }()

    /// The other process may have signed in, out, or renewed.
    func reload() {
        guard let text = try? keys.read(.chatGPT), let saved = try? JSONDecoder().decode(ChatGPTAccount.self, from: Data(text.utf8)), saved != account else { return }
        account = saved
    }

    private func save(_ updated: ChatGPTAccount) throws {
        try keys.save(String(decoding: try JSONEncoder().encode(updated), as: UTF8.self), for: .chatGPT)
        account = updated
    }

    // MARK: Using the plan

    /// A token that is valid for the request about to be made.
    func accessToken() async throws -> String {
        reload()
        guard let session = account.session else { throw AIServiceError.chatGPTSignIn }
        if Self.isFresh(session) { return session.accessToken }
        if let renewal { return try await renewal.value }
        // Not cancelled with the caller: once OpenAI has replaced the renewal
        // token, losing the answer would end the sign-in.
        let task = Task { () throws -> String in
            defer { renewal = nil }
            return try await Self.withoutSuspension { try await renew() }
        }
        renewal = task
        return try await task.value
    }

    private static func isFresh(_ session: ChatGPTAccount.Session) -> Bool { session.expiresAt.timeIntervalSinceNow > 120 }

    private func renew() async throws -> String {
        for _ in 0..<60 where defaults.double(forKey: Self.leaseKey) > Date().timeIntervalSince1970 {
            try await Task.sleep(for: .milliseconds(250))
        }
        reload()
        guard let old = account.session else { throw AIServiceError.chatGPTSignIn }
        if Self.isFresh(old) { return old.accessToken }
        defaults.set(Date().timeIntervalSince1970 + 15, forKey: Self.leaseKey)
        defer { defaults.removeObject(forKey: Self.leaseKey) }
        let (data, status) = try await send(ChatGPTPlan.form(ChatGPTPlan.tokenURL, [("grant_type", "refresh_token"),
            ("client_id", old.registration.clientID), ("refresh_token", old.refreshToken), ("resource", ChatGPTPlan.resource)]))
        var updated = account
        guard updated.session?.refreshToken == old.refreshToken else { throw AIServiceError.chatGPTSignIn }
        if (200..<300).contains(status), let tokens = try? JSONDecoder().decode(ChatGPTTokens.self, from: data) {
            updated.session?.accessToken = tokens.access_token
            updated.session?.expiresAt = Date().addingTimeInterval(tokens.expires_in ?? 3600)
            if let next = tokens.refresh_token { updated.session?.refreshToken = next }
            if let idToken = tokens.id_token { updated.session?.idToken = idToken }
            try save(updated)
            return tokens.access_token
        }
        guard ChatGPTTokens.isFinalRefusal(data) else { throw AIServiceError.http(status) }
        reload()
        if let current = account.session, current.refreshToken != old.refreshToken, Self.isFresh(current) { return current.accessToken }
        updated.session = nil
        try save(updated)
        throw AIServiceError.chatGPTSignIn
    }

    func models() async throws -> [ChatGPTPlan.Model] {
        var request = URLRequest(url: ChatGPTPlan.modelsURL)
        request.setValue("Bearer " + (try await accessToken()), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, status) = try await send(request)
        guard (200..<300).contains(status) else { throw ChatGPTPlan.refusal(code: ChatGPTPlan.errorCode(in: data), status: status) ?? .http(status) }
        return try ChatGPTPlan.models(in: data)
    }

    // MARK: Signing in and out

    func newAttempt(port: UInt16, as registration: ChatGPTAccount.Registration?) throws -> ChatGPTSignIn {
        reload()
        // Kept from the first attempt on: it stands for this installation.
        try save(account)
        func random() -> String { ChatGPTPlan.base64URL(Data((0..<32).map { _ in UInt8.random(in: 0...255) })) }
        let verifier = random()
        return ChatGPTSignIn(hostID: account.hostID, registration: registration, redirectURI: "http://127.0.0.1:\(port)" + ChatGPTPlan.callbackPath,
                             state: random(), nonce: random(), verifier: verifier,
                             challenge: ChatGPTPlan.base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))))
    }

    /// Exchanges the page's answer for the sign-in, and keeps it only after
    /// checking that OpenAI issued it for this very attempt.
    func complete(_ attempt: ChatGPTSignIn, with callback: ChatGPTSignIn.Callback) async throws {
        let (data, status) = try await send(attempt.tokenRequest(callback))
        guard (200..<300).contains(status), let tokens = try? JSONDecoder().decode(ChatGPTTokens.self, from: data),
              let idToken = tokens.id_token else { throw ChatGPTSignInError.failed }
        var registration = try attempt.identity(idToken: idToken, clientID: callback.clientID)
        let (keySet, keyStatus) = try await send(URLRequest(url: ChatGPTPlan.keysURL))
        guard (200..<300).contains(keyStatus), Self.isSigned(idToken, by: keySet) else { throw ChatGPTSignInError.failed }
        var updated = account
        guard tokens.allowsPlanUse, let refresh = tokens.refresh_token else {
            registration.needsConsent = true
            updated.remember(registration)
            try save(updated)
            throw ChatGPTSignInError.planNotAllowed
        }
        updated.session = .init(registration: registration, idToken: idToken, accessToken: tokens.access_token, refreshToken: refresh,
                                expiresAt: Date().addingTimeInterval(tokens.expires_in ?? 3600))
        updated.remember(registration)
        try save(updated)
    }

    /// Forgets the sign-in here at once, then tells OpenAI. False when that
    /// could not be confirmed.
    @discardableResult
    func signOut() async -> Bool {
        reload()
        var updated = account
        guard let session = updated.session else { return true }
        updated.session = nil
        do { try save(updated) } catch { return false }
        let request = ChatGPTPlan.form(ChatGPTPlan.revocationURL, [("token", session.refreshToken), ("token_type_hint", "refresh_token"), ("client_id", session.registration.clientID)])
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(1)) }
            if let (_, status) = try? await send(request), (200..<300).contains(status) { return true }
        }
        return false
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        let data: Data, response: URLResponse
        do { (data, response) = try await transport(request) }
        catch {
            if Task.isCancelled { throw CancellationError() }
            throw AIServiceError.transport
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode, data.count <= 4_000_000 else { throw AIServiceError.invalidResponse }
        return (data, status)
    }

    /// Asks iOS not to suspend the process in the middle of a renewal.
    private static func withoutSuspension<T>(_ work: () async throws -> T) async rethrows -> T {
        let finished = DispatchSemaphore(value: 0)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Renewing the ChatGPT sign-in") { @Sendable expired in
            if expired { finished.signal() } else { finished.wait() }
        }
        defer { finished.signal() }
        return try await work()
    }

    // MARK: Signature of the ID token (RS256)

    nonisolated static func isSigned(_ token: String, by keySet: Data) -> Bool {
        struct Header: Decodable { let alg: String; let kid: String }
        struct Key: Decodable { let kty: String; let kid: String?; let n: String?; let e: String? }
        struct Keys: Decodable { let keys: [Key] }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let head = ChatGPTPlan.data(base64URL: parts[0]), let header = try? JSONDecoder().decode(Header.self, from: head), header.alg == "RS256",
              let signature = ChatGPTPlan.data(base64URL: parts[2]),
              let key = (try? JSONDecoder().decode(Keys.self, from: keySet))?.keys.first(where: { $0.kid == header.kid && $0.kty == "RSA" }),
              let modulus = key.n.flatMap(ChatGPTPlan.data(base64URL:)), let exponent = key.e.flatMap(ChatGPTPlan.data(base64URL:)),
              let publicKey = SecKeyCreateWithData(der(modulus, exponent) as CFData,
                  [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil) else { return false }
        return SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256, Data((parts[0] + "." + parts[1]).utf8) as CFData, signature as CFData, nil)
    }

    /// PKCS #1: SEQUENCE { INTEGER modulus, INTEGER exponent }
    private nonisolated static func der(_ modulus: Data, _ exponent: Data) -> Data {
        func element(_ tag: UInt8, _ content: Data) -> Data {
            var length = Data()
            if content.count < 128 { length.append(UInt8(content.count)) }
            else {
                var bytes: [UInt8] = [], rest = content.count
                while rest > 0 { bytes.insert(UInt8(rest & 0xFF), at: 0); rest >>= 8 }
                length.append(0x80 | UInt8(bytes.count)); length.append(contentsOf: bytes)
            }
            return Data([tag]) + length + content
        }
        // A leading zero keeps a number with its top bit set positive.
        func integer(_ value: Data) -> Data { element(0x02, (value.first ?? 0) & 0x80 != 0 ? Data([0]) + value : value) }
        return element(0x30, integer(modulus) + integer(exponent))
    }
}
