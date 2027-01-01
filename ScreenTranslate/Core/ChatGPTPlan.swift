import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// "Sign in with ChatGPT" for open-source apps: the user's own ChatGPT plan
/// answers requests, without an API key. OpenAI documents the flow at
/// https://developers.openai.com/siwc/token-sharing-open-source
nonisolated enum ChatGPTPlan {
    /// The only address the sign-in is ever sent to for AI requests.
    static let responsesURL = "https://api.openai.com/v1/responses"
    static let resource = "https://api.openai.com/v1"
    static let modelsURL = URL(string: "https://api.openai.com/v1/models")!
    static let issuer = "https://auth.openai.com"
    static let authorizationURL = "https://auth.openai.com/api/accounts/authorize"
    static let tokenURL = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!
    static let revocationURL = URL(string: "https://auth.openai.com/api/accounts/oauth/revoke")!
    static let keysURL = URL(string: "https://auth.openai.com/.well-known/jwks.json")!
    static let usagePage = URL(string: "https://chatgpt.com/settings/usage")!
    static let callbackPath = "/auth/callback"
    static let planScope = "chatgpt.tokens.use.direct"
    static let scope = "openid profile email offline_access resource.invoke " + planScope
    /// Not an ID to keep: it asks OpenAI to register this copy of the app.
    static let newClient = "dynamic_agent_client"

    struct Model: Equatable, Identifiable, Sendable {
        let id: String
        let name: String
    }

    /// The account's models in OpenAI's own order, without hidden ones.
    static func models(in data: Data) throws -> [Model] {
        struct Entry: Decodable { let slug: String?; let display_name: String?; let visibility: String? }
        struct List: Decodable { let models: [Entry] }
        guard let list = try? JSONDecoder().decode(List.self, from: data) else { throw AIServiceError.invalidResponse }
        let models = list.models.compactMap { entry -> Model? in
            guard let slug = entry.slug, !slug.isEmpty, slug.count <= 256, entry.visibility == nil || entry.visibility == "list" else { return nil }
            return Model(id: slug, name: entry.display_name ?? slug)
        }
        guard !models.isEmpty else { throw AIServiceError.invalidResponse }
        return models
    }

    static func form(_ url: URL, _ fields: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(encoded(fields).utf8)
        return request
    }

    /// Strict encoding: URLComponents leaves "+" alone, and a server reads
    /// that as a space (an e-mail address may contain one).
    static func encoded(_ fields: [(String, String)]) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return fields.map { $0.0 + "=" + ($0.1.addingPercentEncoding(withAllowedCharacters: plain) ?? "") }.joined(separator: "&")
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func data(base64URL text: String) -> Data? {
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}

/// What this device keeps (in its Keychain only) about the ChatGPT sign-in.
nonisolated struct ChatGPTAccount: Codable, Equatable, Sendable {
    /// This app as registered for one ChatGPT account and workspace. Reused
    /// for later sign-ins, so ChatGPT lists the app once.
    struct Registration: Codable, Equatable, Identifiable, Sendable {
        var clientID: String
        var subject: String
        var email: String
        /// Signed in before without allowing plan usage: ask for it again.
        var needsConsent: Bool? = nil
        var id: String { clientID }
    }
    struct Session: Codable, Equatable, Sendable {
        var registration: Registration
        var idToken: String
        var accessToken: String
        var refreshToken: String
        var expiresAt: Date
    }

    /// A random identifier of this installation; says nothing about the user.
    var hostID = "urn:uuid:" + UUID().uuidString.lowercased()
    var session: Session?
    var registrations: [Registration] = []

    mutating func remember(_ registration: Registration) {
        registrations.removeAll { $0.clientID == registration.clientID || $0.subject == registration.subject && $0.email == registration.email }
        registrations.insert(registration, at: 0)
        registrations = Array(registrations.prefix(5))
    }
}

nonisolated struct ChatGPTTokens: Decodable, Sendable {
    let access_token: String
    let refresh_token: String?
    let id_token: String?
    let expires_in: Double?
    let scope: String?

    var allowsPlanUse: Bool { scope?.split(separator: " ").contains(Substring(ChatGPTPlan.planScope)) == true }

    /// Why a refused renewal can never work again (the user disconnected the
    /// app, or the sign-in ran out), as opposed to a passing problem.
    static func isFinalRefusal(_ data: Data) -> Bool {
        ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused", "invalid_client"]
            .contains(ChatGPTPlan.errorCode(in: data) ?? "")
    }
}

/// One attempt to sign in, from opening the page to the token request.
nonisolated struct ChatGPTSignIn: Sendable {
    struct Callback: Equatable, Sendable { let code: String; let clientID: String }

    let hostID: String
    /// nil registers this app for whichever account the user picks.
    var registration: ChatGPTAccount.Registration?
    var idTokenHint: String?
    let redirectURI: String
    let state: String
    let nonce: String
    let verifier: String
    let challenge: String

    var authorizationURL: URL {
        var fields = [("client_id", registration?.clientID ?? ChatGPTPlan.newClient), ("ext_agent_host_id", hostID)]
        if let registration {
            if let idTokenHint { fields.append(("id_token_hint", idTokenHint)) }
            fields.append(("login_hint", registration.email))
            if registration.needsConsent == true { fields.append(("prompt", "consent")) }
        } else { fields.append(("agent_name_hint", "AY Translate")) }
        fields += [("response_type", "code"), ("redirect_uri", redirectURI), ("scope", ChatGPTPlan.scope), ("resource", ChatGPTPlan.resource),
                   ("state", state), ("nonce", nonce), ("code_challenge_method", "S256"), ("code_challenge", challenge)]
        return URL(string: ChatGPTPlan.authorizationURL + "?" + ChatGPTPlan.encoded(fields))!
    }

    /// Reads the request the browser makes back to this device. nil when it
    /// does not belong to this attempt (a favicon, another app probing the
    /// port): keep waiting.
    func callback(_ target: String) -> Result<Callback, Error>? {
        guard let parts = URLComponents(string: "http://127.0.0.1" + target), parts.path == ChatGPTPlan.callbackPath else { return nil }
        let values = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        guard values["state"] == state, values["iss"] == nil || values["iss"] == ChatGPTPlan.issuer else { return nil }
        if let error = values["error"] { return .failure(error == "access_denied" ? CancellationError() : ChatGPTSignInError.failed) }
        guard let code = values["code"], !code.isEmpty else { return .failure(ChatGPTSignInError.failed) }
        let issued = values["client_id"]
        if let registration {
            guard issued == nil || issued == registration.clientID else { return .failure(ChatGPTSignInError.failed) }
            return .success(Callback(code: code, clientID: registration.clientID))
        }
        guard let issued, !issued.isEmpty, issued != ChatGPTPlan.newClient else { return .failure(ChatGPTSignInError.failed) }
        return .success(Callback(code: code, clientID: issued))
    }

    func tokenRequest(_ callback: Callback) -> URLRequest {
        ChatGPTPlan.form(ChatGPTPlan.tokenURL, [("grant_type", "authorization_code"), ("client_id", callback.clientID), ("code", callback.code),
                                                ("code_verifier", verifier), ("redirect_uri", redirectURI), ("resource", ChatGPTPlan.resource)])
    }

    /// Whose sign-in an ID token describes, once its claims match this
    /// attempt. The signature is checked separately.
    func identity(idToken: String, clientID: String, now: Date = Date()) throws -> ChatGPTAccount.Registration {
        struct Audience: Decodable {
            let values: [String]
            init(from decoder: Decoder) throws {
                let single = try decoder.singleValueContainer()
                if let list = try? single.decode([String].self) { values = list } else { values = [try single.decode(String.self)] }
            }
        }
        struct Claims: Decodable { let iss: String; let aud: Audience; let exp: Double; let nonce: String?; let sub: String; let email: String? }
        let parts = idToken.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let data = ChatGPTPlan.data(base64URL: String(parts[1])), let claims = try? JSONDecoder().decode(Claims.self, from: data),
              claims.iss == ChatGPTPlan.issuer, claims.aud.values.contains(clientID), claims.nonce == nonce, !claims.sub.isEmpty,
              claims.exp > now.timeIntervalSince1970 - 60,
              registration == nil || registration?.subject == claims.sub else { throw ChatGPTSignInError.failed }
        return ChatGPTAccount.Registration(clientID: clientID, subject: claims.sub, email: claims.email ?? registration?.email ?? "ChatGPT")
    }
}

nonisolated enum ChatGPTSignInError: LocalizedError {
    case failed, planNotAllowed
    var errorDescription: String? {
        switch self {
        case .failed: "ChatGPT sign-in could not be completed. Try again."
        case .planNotAllowed: "This app was not allowed to use your ChatGPT plan. Sign in again and turn on “Use your ChatGPT plan”."
        }
    }
}

// MARK: Requests and answers

nonisolated extension ChatGPTPlan {
    /// The error code of either shape OpenAI answers with.
    static func errorCode(in data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object["error"] as? String ?? (object["error"] as? [String: Any])?["code"] as? String
    }

    /// Refusals about the plan itself; nil for anything an ordinary service
    /// can answer too.
    static func refusal(code: String?, status: Int? = nil) -> AIServiceError? {
        switch code {
        case "subscription_sharing_usage_limit_exceeded": .planLimit
        case "subscription_sharing_user_not_eligible": .planUnavailable
        case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable": .http(503)
        default: status == 401 ? .chatGPTSignIn : status == 403 ? .planUnavailable : nil
        }
    }

    /// This route takes no output limit, temperature or other tuning, never
    /// stores the request, and always answers as a stream. JSON mode wants
    /// the word JSON in the input itself, so the rules are a developer message.
    static func body(model: String, rules: String, content: [[String: String]]) -> [String: Any] {
        ["model": model, "store": false, "stream": true, "input": [
            ["type": "message", "role": "developer", "content": [["type": "input_text", "text": rules]]],
            ["type": "message", "role": "user", "content": content]
        ]]
    }

    /// The text one line of the stream adds to the answer.
    static func addition(in line: Data) -> String? {
        struct Event: Decodable { let type: String; let delta: String? }
        guard line.starts(with: Data("data:".utf8)), let event = try? JSONDecoder().decode(Event.self, from: Data(line.dropFirst(5))),
              event.type == "response.output_text.delta" else { return nil }
        return event.delta
    }

    /// The finished answer in a complete event stream.
    static func answer(in stream: Data, meter: UsageMeter?) throws -> String {
        struct Part: Decodable { let type: String?; let text: String? }
        struct Item: Decodable { let type: String?; let content: [Part]? }
        struct Problem: Decodable { let code: String? }
        struct Usage: Decodable { let input_tokens: Int?; let output_tokens: Int? }
        struct Reason: Decodable { let reason: String? }
        struct Response: Decodable { let output: [Item]?; let usage: Usage?; let error: Problem?; let incomplete_details: Reason? }
        struct Event: Decodable { let type: String; let item_id: String?; let delta: String?; let code: String?; let error: Problem?; let response: Response? }

        // Only the last message is the answer; an earlier one is commentary.
        var item: String?, streamed = "", refused = false
        for line in stream.split(whereSeparator: { $0 == 0x0A || $0 == 0x0D }) where line.starts(with: Data("data:".utf8)) {
            guard let event = try? JSONDecoder().decode(Event.self, from: Data(line.dropFirst(5))) else { continue }
            if let usage = event.response?.usage { meter?.add(AIUsage(input: max(0, usage.input_tokens ?? 0), output: max(0, usage.output_tokens ?? 0))) }
            switch event.type {
            case "response.output_text.delta":
                if event.item_id != item { item = event.item_id; streamed = "" }
                streamed += event.delta ?? ""
            case "response.refusal.delta": refused = true
            case "response.completed":
                if refused { throw AIServiceError.contentBlocked }
                let final = event.response?.output?.last { $0.type == "message" }?.content?.compactMap(\.text).joined() ?? ""
                let text = final.isEmpty ? streamed : final
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIServiceError.emptyResponse }
                return text
            case "response.incomplete":
                throw event.response?.incomplete_details?.reason == "content_filter" ? AIServiceError.contentBlocked : .outputTruncated
            case "response.failed", "error":
                let code = event.response?.error?.code ?? event.error?.code ?? event.code
                throw refusal(code: code) ?? .http(code == "rate_limit_exceeded" ? 429 : 500)
            default: continue
            }
        }
        // Without its last event the answer may be cut off anywhere.
        throw AIServiceError.transport
    }
}
