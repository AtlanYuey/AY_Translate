#if DEBUG
import Foundation
import Security

/// Debug-only stand-in for OpenAI's sign-in servers, so tests go through the
/// app's real sign-in, signature check and renewal without an account.
@MainActor
final class ChatGPTFixture {
    static let shared = ProcessInfo.processInfo.arguments.contains("--ui-test-chatgpt") ? ChatGPTFixture() : nil

    private let key: SecKey
    private(set) var refreshToken = ""
    private(set) var renewals = 0
    var refusesRenewal = false
    var scope = ChatGPTPlan.scope
    var lifetime = 3600.0

    init() {
        key = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)!
    }

    /// Where the real page sends the browser after the user agrees. The real
    /// server ties the nonce to the code; here the code is the nonce.
    static func answer(to attempt: ChatGPTSignIn) -> URL {
        URL(string: attempt.redirectURI + "?" + ChatGPTPlan.encoded([("code", attempt.nonce), ("client_id", "oaiapp_fixture"), ("state", attempt.state)]))!
    }

    static func pageClosed() {
        guard shared != nil else { return }
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName("com.atlanyuey.translate.test.page-closed" as CFString), nil, nil, true)
    }

    func respond(to request: URLRequest) async throws -> (Data, URLResponse) {
        let form = URLComponents(string: "?" + String(decoding: request.httpBody ?? Data(), as: UTF8.self))?.queryItems ?? []
        func field(_ name: String) -> String? { form.first { $0.name == name }?.value }
        var status = 200, body: Any = [String: Any]()
        switch request.url {
        case ChatGPTPlan.tokenURL:
            if field("grant_type") == "refresh_token" {
                renewals += 1
                // Long enough for a second caller to arrive meanwhile.
                try await Task.sleep(for: .milliseconds(100))
                if refusesRenewal || field("refresh_token") != refreshToken { status = 400; body = ["error": "invalid_grant"]; break }
            }
            refreshToken = "refresh-" + UUID().uuidString
            body = ["access_token": "access-" + UUID().uuidString, "refresh_token": refreshToken, "expires_in": lifetime, "scope": scope, "token_type": "Bearer",
                    "id_token": try token(["iss": ChatGPTPlan.issuer, "aud": [field("client_id") ?? ""], "sub": "user-fixture", "email": "reader@example.com",
                                           "nonce": field("code") ?? "", "exp": Date().timeIntervalSince1970 + 3600])]
        case ChatGPTPlan.keysURL: body = ["keys": [jwk]]
        case ChatGPTPlan.modelsURL:
            body = ["models": [["slug": "gpt-fixture", "display_name": "GPT Fixture", "visibility": "list"], ["slug": "gpt-hidden", "display_name": "Hidden", "visibility": "hide"]]]
        default: break
        }
        return (try JSONSerialization.data(withJSONObject: body), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    private func token(_ claims: [String: Any]) throws -> String {
        let head = ChatGPTPlan.base64URL(try JSONSerialization.data(withJSONObject: ["alg": "RS256", "kid": "fixture"]))
        let signed = head + "." + ChatGPTPlan.base64URL(try JSONSerialization.data(withJSONObject: claims))
        let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(signed.utf8) as CFData, nil)! as Data
        return signed + "." + ChatGPTPlan.base64URL(signature)
    }

    /// PKCS #1 of a 2048-bit key: 9 bytes before the modulus, 2 before the exponent.
    private var jwk: [String: String] {
        let der = [UInt8](SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil)! as Data)
        return ["kty": "RSA", "kid": "fixture", "alg": "RS256", "use": "sig", "n": ChatGPTPlan.base64URL(Data(der[9..<265])), "e": ChatGPTPlan.base64URL(Data(der[267...]))]
    }
}
#endif
