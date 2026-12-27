import XCTest
@testable import ScreenTranslationCore

final class ChatGPTPlanTests: XCTestCase {
    private func attempt(as registration: ChatGPTAccount.Registration? = nil) -> ChatGPTSignIn {
        ChatGPTSignIn(hostID: "urn:uuid:host", registration: registration, redirectURI: "http://127.0.0.1:54321/auth/callback", state: "state", nonce: "nonce", verifier: "verifier", challenge: "challenge")
    }
    private let known = ChatGPTAccount.Registration(clientID: "oaiapp_1", subject: "user", email: "a+b@example.com")

    private func query(_ url: URL) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    func testTheSignInPageRegistersOnceAndIsReusedForTheSameAccount() {
        let first = query(attempt().authorizationURL)
        XCTAssertEqual(first["client_id"], "dynamic_agent_client")
        XCTAssertEqual(first["agent_name_hint"], "AY Translate")
        XCTAssertEqual(first["ext_agent_host_id"], "urn:uuid:host")
        XCTAssertEqual(first["redirect_uri"], "http://127.0.0.1:54321/auth/callback")
        XCTAssertEqual(first["code_challenge"], "challenge")
        XCTAssertTrue(first["scope"]?.contains("chatgpt.tokens.use.direct") == true)
        XCTAssertFalse(attempt().authorizationURL.absoluteString.contains("verifier"), "The PKCE secret must not reach the page")

        var again = attempt(as: known)
        again.registration?.needsConsent = true
        let second = query(again.authorizationURL)
        XCTAssertEqual(second["client_id"], "oaiapp_1")
        XCTAssertEqual(second["login_hint"], "a+b@example.com")
        XCTAssertTrue(again.authorizationURL.absoluteString.contains("a%2Bb%40example.com"), "A bare plus would arrive as a space")
        XCTAssertEqual(second["prompt"], "consent")
        XCTAssertNil(second["agent_name_hint"])
    }

    func testOnlyThisAttemptsCallbackIsAccepted() throws {
        let new = attempt(), returning = attempt(as: known)
        XCTAssertNil(new.callback("/favicon.ico"))
        XCTAssertNil(new.callback("/auth/callback?code=c&client_id=oaiapp_2&state=someone-elses"))
        XCTAssertNil(new.callback("/auth/callback?code=c&client_id=oaiapp_2&state=state&iss=https%3A%2F%2Fevil.example"))
        XCTAssertEqual(try new.callback("/auth/callback?code=c&client_id=oaiapp_2&state=state")?.get(), .init(code: "c", clientID: "oaiapp_2"))
        XCTAssertThrowsError(try XCTUnwrap(new.callback("/auth/callback?code=c&state=state")).get(), "A new registration needs its issued ID")
        XCTAssertThrowsError(try XCTUnwrap(new.callback("/auth/callback?error=access_denied&state=state")).get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try returning.callback("/auth/callback?code=c&state=state")?.get().clientID, "oaiapp_1")
        XCTAssertThrowsError(try XCTUnwrap(returning.callback("/auth/callback?code=c&client_id=oaiapp_2&state=state")).get())
    }

    func testAnIDTokenMustMatchTheAttemptItAnswers() throws {
        func token(_ changes: [String: Any] = [:]) throws -> String {
            let claims: [String: Any] = ["iss": "https://auth.openai.com", "aud": ["oaiapp_1"], "sub": "user", "email": "a@example.com", "nonce": "nonce", "exp": 2_000]
            return "e30." + ChatGPTPlan.base64URL(try JSONSerialization.data(withJSONObject: claims.merging(changes) { _, new in new })) + ".c2ln"
        }
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(try attempt().identity(idToken: token(), clientID: "oaiapp_1", now: now).email, "a@example.com")
        for wrong in [["iss": "https://evil.example"], ["aud": "oaiapp_2"], ["nonce": "old"], ["exp": 900]] as [[String: Any]] {
            XCTAssertThrowsError(try attempt().identity(idToken: token(wrong), clientID: "oaiapp_1", now: now), "\(wrong)")
        }
        XCTAssertThrowsError(try attempt(as: known).identity(idToken: token(["sub": "someone else"]), clientID: "oaiapp_1", now: now))
    }

    func testAChatGPTServiceHasOneAddressAndNoPrice() throws {
        var service = SavedAIService(preset: .chatGPT, configuration: .init(baseURL: AIProviderPreset.chatGPT.baseURL, model: "gpt-6.2-sol"))
        service.inputPrice = 1; service.outputPrice = 2
        XCTAssertNoThrow(try service.validate())
        XCTAssertNil(service.price)
        XCTAssertFalse(service.usesAutomaticPrice)
        // A changed address (say, through iCloud) must never receive the sign-in.
        service.configuration.baseURL = "https://evil.example/v1/responses"
        XCTAssertFalse(service.usesChatGPTPlan)
        XCTAssertThrowsError(try service.validate())
    }

    func testHiddenModelsAreLeftOutAndOrderIsKept() throws {
        let models = try ChatGPTPlan.models(in: Data(#"{"models":[{"slug":"b","display_name":"B","visibility":"list"},{"slug":"x","visibility":"hide"},{"slug":"a","visibility":"list"}]}"#.utf8))
        XCTAssertEqual(models, [.init(id: "b", name: "B"), .init(id: "a", name: "a")])
    }
}
