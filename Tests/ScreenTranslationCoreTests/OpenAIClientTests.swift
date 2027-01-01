import XCTest
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ScreenTranslationCore

final class OpenAIClientTests: XCTestCase {
    func testGeminiModelDiscoveryNormalizesResourceNamesOnlyOnGoogleEndpoint() async throws {
        let service = client { request in
            XCTAssertEqual(request.url?.path, "/v1beta/openai/models")
            return (200, Data(#"{"data":[{"id":"models/gemini-3.8-flash"},{"id":"gemini-3.8-flash"}]}"#.utf8))
        }
        let google = AIServiceConfiguration(baseURL: AIProviderPreset.gemini.baseURL, model: "models/gemini-3.8-flash")
        let models = try await service.models(configuration: google, apiKey: "test-key")
        XCTAssertEqual(models, ["gemini-3.8-flash"])
        XCTAssertEqual(google.requestModelID, "gemini-3.8-flash")
        XCTAssertEqual(AIServiceConfiguration(baseURL: AIProviderPreset.openRouter.baseURL, model: "google/gemini-3.8-flash").requestModelID, "google/gemini-3.8-flash")
        XCTAssertEqual(AIServiceConfiguration(baseURL: "https://example.test/v1", model: "models/custom").requestModelID, "models/custom")
    }

    func testGeminiImageRequestAcceptsNumericAnchorIDsAndKeepsAdditionalText() async throws {
        let anchor = block("Hello")
        let service = client { request in
            XCTAssertEqual(request.url?.absoluteString, AIProviderPreset.gemini.baseURL + "/chat/completions")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(body["model"] as? String, "gemini-3.8-flash")
            XCTAssertEqual((body["response_format"] as? [String: String])?["type"], "json_object")
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            let parts = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
            XCTAssertEqual((parts.last?["image_url"] as? [String: String])?["url"], "data:image/jpeg;base64,AQID")
            return (200, try self.response(#"{"regions":[{"id":0,"text":"Hello!","box":[0.1,0.2,0.5,0.1]},{"id":"new-1","text":"こんにちは","box":[0.1,0.6,0.5,0.1]}]}"#))
        }
        let result = try await service.recognize(imageData: Data([1, 2, 3]), anchors: [anchor],
            configuration: .init(baseURL: AIProviderPreset.gemini.baseURL, model: "models/gemini-3.8-flash"), apiKey: "test-key")
        XCTAssertEqual(result.blocks.map(\.original), ["Hello!", "こんにちは"])
        XCTAssertEqual(result.blocks[0].boundingBox, anchor.boundingBox)
        XCTAssertEqual(result.blocks[1].placement, .textOnly)
    }

    func testImageProbeNeedsNoLocalAnchorsAndPreservesFailureReasons() async throws {
        let success = client { _ in (200, try self.response(#"{"regions":[{"id":null,"text":"Hello, world!","box":[0.1,0.1,0.5,0.1]}]}"#)) }
        let result = try await success.recognize(imageData: Data([1]), anchors: [], configuration: configuration, apiKey: "")
        XCTAssertEqual(result.blocks.map(\.original), ["Hello, world!"])
        for (reason, expected) in [("content_filter", AIServiceError.contentBlocked), ("length", .outputTruncated), ("stop", .emptyResponse)] {
            var calls = 0
            let service = client { _ in
                calls += 1
                return (200, try JSONSerialization.data(withJSONObject: ["choices": [["finish_reason": reason, "message": ["content": NSNull()]]]]))
            }
            do {
                _ = try await service.recognize(imageData: Data([1]), anchors: [], configuration: configuration, apiKey: "")
                XCTFail("Failure must remain actionable")
            } catch { XCTAssertEqual(error as? AIServiceError, expected) }
            XCTAssertEqual(calls, 1, "Do not hide or retry provider restrictions")
        }
    }

    func testChineseTargetIsFixedOnEveryRequestAndPersistentWrongLanguageIsRejected() async throws {
        let source = block("口元にクリームがついています")
        var calls = 0
        let service = client { request in
            calls += 1
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            XCTAssertTrue((messages[0]["content"] as? String)?.contains("简体中文") == true)
            XCTAssertTrue((messages[0]["content"] as? String)?.contains("Chinese (zh-Hans)") == true)
            XCTAssertTrue((messages[1]["content"] as? String)?.contains("Required output language (fixed for this request): Chinese (zh-Hans)") == true)
            return (200, try self.response(#"{"translations":[{"id":"0","text":"Your mouth is dripping."}]}"#))
        }
        do {
            _ = try await service.translate([source], source: "Japanese", target: "Chinese (zh-Hans)", configuration: configuration, apiKey: "")
            XCTFail("A wrong-language sentence must never be published")
        } catch { XCTAssertEqual(error as? AIServiceError, .wrongTargetLanguage) }
        XCTAssertEqual(calls, 2, "Wrong-language output gets exactly one bounded repair request, never a loop")
        XCTAssertThrowsError(try AIRequestOptions(bodyJSON: #"{"target_language":"en"}"#).parameters())
    }

    private let configuration = AIServiceConfiguration(baseURL: "https://example.test/custom/v1", model: "test-model")

    override func tearDown() {
        MockURLProtocol.handler = nil
        MockURLProtocol.headers = [:]
        super.tearDown()
    }

    private func client(handler: @escaping (URLRequest) throws -> (Int, Data)) -> OpenAIClient {
        MockURLProtocol.handler = handler
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return OpenAIClient(session: URLSession(configuration: config))
    }

    private func block(_ text: String = "Hello") -> RecognizedBlock {
        RecognizedBlock(id: UUID(), original: text, translation: text, boundingBox: CGRect(x: 0.1, y: 0.7, width: 0.5, height: 0.1), confidence: 0.9)
    }

    private func response(_ content: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
    }

    private func translated(_ block: RecognizedBlock, text: String = "Hola") throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: ["translations": [["id": "0", "text": text]]]), as: UTF8.self)
    }

    /// An answer as server events, a few characters at a time.
    private func stream(_ text: String, finish: String? = "stop") throws -> Data {
        var events = ""
        func send(_ object: [String: Any]) throws { events += "data: " + String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self) + "\n\n" }
        let characters = Array(text)
        for start in stride(from: 0, to: characters.count, by: 3) {
            try send(["choices": [["delta": ["content": String(characters[start..<min(start + 3, characters.count)])]]]])
        }
        if let finish { try send(["choices": [["delta": [String: String](), "finish_reason": finish]]]) }
        try send(["choices": [Any](), "usage": ["prompt_tokens": 7, "completion_tokens": 5, "total_tokens": 20]])
        return Data((events + "data: [DONE]\n\n").utf8)
    }

    func testAStreamedAnswerReportsEveryRegionAndACutOneIsNotAccepted() async throws {
        let regions = [block("一"), block("二")]
        let answer = #"{"translations":[{"id":"0","text":"a \"}] \\ b"},{"id":1,"text":"two"}]}"#
        let arrivals = Arrivals(), meter = UsageMeter()
        var service = client { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(body["stream"] as? Bool, true)
            return (200, try self.stream(answer))
        }
        let result = try await service.translate(regions, source: "Japanese", target: "English", configuration: configuration, apiKey: "", meter: meter) { arrivals.add($0, $1) }
        XCTAssertEqual(result, [regions[0].id: #"a "}] \ b"#, regions[1].id: "two"])
        XCTAssertEqual(arrivals.values, result)
        XCTAssertEqual(meter.usage, AIUsage(input: 7, output: 13))
        service = client { _ in (200, try self.stream(answer, finish: nil)) }
        do { _ = try await service.translate(regions, source: "Japanese", target: "English", configuration: configuration, apiKey: "") { _, _ in }; XCTFail("A cut answer was accepted") }
        catch { XCTAssertEqual(error as? AIServiceError, .transport) }
    }

    func testAServiceWithoutStreamingIsAskedAgainInOnePieceAndRemembered() async throws {
        let region = block(), service = AIServiceConfiguration(baseURL: "https://plain.test/v1", model: "m")
        var wishes: [Bool] = []
        let client = client { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            let streams = body["stream"] as? Bool == true
            wishes.append(streams)
            return streams ? (400, Data()) : (200, try self.response(self.translated(region)))
        }
        for _ in 0..<2 {
            let result = try await client.translate([region], source: "English", target: "Spanish", configuration: service, apiKey: "") { _, _ in }
            XCTAssertEqual(result[region.id], "Hola")
        }
        XCTAssertEqual(wishes, [true, false, false])
    }

    func testOneRequestReadsCorrectsTranslatesAndAddsMissedText() async throws {
        func region(_ text: String, x: CGFloat) -> RecognizedBlock {
            RecognizedBlock(id: UUID(), original: text, translation: text, boundingBox: CGRect(x: x, y: 0.5, width: 0.1, height: 0.3), confidence: 0.9, flow: .vertical)
        }
        let read = [region("正しい文", x: 0.1), region("間違った又", x: 0.3)], unread = region("", x: 0.5)
        let answer = #"{"regions":[{"id":"0","t":"right"},{"id":"1","s":"間違った文","t":"wrong"},{"id":"2","box_2d":[200,500,500,600],"s":"えっ","t":"eh"},{"id":null,"box_2d":[0,800,100,900],"s":"見落とし","t":"missed"},{"id":null,"box_2d":[200,100,300,200],"s":"正しい","t":"again"}]}"#
        let arrivals = Arrivals()
        let service = client { _ in (200, try self.stream(answer)) }
        let result = try await service.readAndTranslate(imageData: Data([1]), regions: read, unread: [unread], source: "Japanese", target: "English", configuration: configuration, apiKey: "") { arrivals.add($0, $1) }
        // Only regions the device had read are placed before the whole answer is in.
        XCTAssertEqual(arrivals.values, [read[0].id: "right", read[1].id: "wrong"])
        XCTAssertEqual(result.blocks.map(\.original), ["正しい文", "間違った文", "えっ", "見落とし"])
        XCTAssertEqual(result.blocks.map { result.translations?[$0.id] }, ["right", "wrong", "eh", "missed"])
        XCTAssertEqual(result.blocks[1].boundingBox, read[1].boundingBox)
        XCTAssertEqual(result.blocks[2].id, unread.id)
    }

    func testReasoningModelsUseTheirSupportedTokenBudgetField() async throws {
        for model in ["gpt-5.1", "o3-mini", "openai/o4-mini"] {
            let region = block()
            let service = client { request in
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                XCTAssertNil(body["max_tokens"])
                XCTAssertEqual(body["max_completion_tokens"] as? Int, 8192)
                return (200, try self.response(self.translated(region)))
            }
            _ = try await service.translate([region], source: "English", target: "Spanish",
                configuration: AIServiceConfiguration(baseURL: configuration.baseURL, model: model), apiKey: "")
        }
        XCTAssertThrowsError(try AIRequestOptions(bodyJSON: #"{"max_tokens":100,"max_completion_tokens":200}"#).parameters())
    }

    func testGeminiIsAskedForLightReasoningUnlessTheUserChoseASetting() async throws {
        let region = block()
        let gemini = AIServiceConfiguration(baseURL: AIProviderPreset.gemini.baseURL, model: "models/gemini-3.8-flash")
        // Model defaults: the app asks for the light level itself.
        var service = client { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(body["reasoning_effort"] as? String, "low")
            return (200, try self.response(self.translated(region)))
        }
        _ = try await service.translate([region], source: "English", target: "Spanish", configuration: gemini, apiKey: "")
        // The user's own choice is sent untouched.
        var chosen = gemini
        chosen.requestOptions = AIRequestOptions(preset: .high)
        service = client { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(body["reasoning_effort"] as? String, "high")
            return (200, try self.response(self.translated(region)))
        }
        _ = try await service.translate([region], source: "English", target: "Spanish", configuration: chosen, apiKey: "")
        // Other providers and other models on other endpoints are not touched.
        service = client { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertNil(body["reasoning_effort"])
            return (200, try self.response(self.translated(region)))
        }
        _ = try await service.translate([region], source: "English", target: "Spanish", configuration: configuration, apiKey: "")
    }

    func testEachProvidersOwnSwitchAsksForLittleReasoning() {
        func light(_ preset: AIProviderPreset, _ model: String, body: [String: Any] = [:]) -> String {
            let fields = OpenAIClient.lightReasoning(configuration: .init(baseURL: preset.baseURL, model: model), modelID: model, body: body)
            return fields.keys.sorted().joined()
        }
        XCTAssertEqual(light(.openAI, "gpt-6-luna"), "reasoning_effort")
        XCTAssertEqual(light(.openAI, "gpt-4o"), "", "Not a reasoning model")
        XCTAssertEqual(light(.xAI, "grok-4.7"), "reasoning_effort")
        XCTAssertEqual(light(.deepSeek, "deepseek-flash"), "thinking")
        XCTAssertEqual(light(.zhipu, "glm-5.4"), "thinking")
        XCTAssertEqual(light(.qwen, "qwen4-plus"), "enable_thinking")
        XCTAssertEqual(light(.anthropic, "claude-haiku"), "")
        XCTAssertEqual(light(.deepSeek, "deepseek-flash", body: ["thinking": ["type": "enabled"]]), "", "The user's own choice wins")
        for model in ["gpt-5.1", "gpt-6.3-astra", "gpt-10", "o3-mini", "o4"] { XCTAssertTrue(OpenAIClient.isOpenAIReasoningModel(model), model) }
        for model in ["gpt-4.1", "gpt-oss-120b", "opus", "olmo-3"] { XCTAssertFalse(OpenAIClient.isOpenAIReasoningModel(model), model) }
    }

    func testAGeminiModelThatRejectsTheReasoningFieldIsAskedAgainWithoutIt() async throws {
        let region = block()
        let attempts = Counter()
        let service = client { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            if attempts.increment() == 1 {
                XCTAssertEqual(body["reasoning_effort"] as? String, "low")
                return (400, Data(#"{"error":{"message":"Thinking level is not supported for this model."}}"#.utf8))
            }
            XCTAssertNil(body["reasoning_effort"])
            return (200, try self.response(self.translated(region)))
        }
        let result = try await service.translate([region], source: "English", target: "Spanish",
            configuration: AIServiceConfiguration(baseURL: AIProviderPreset.gemini.baseURL, model: "gemini-2.0-flash"), apiKey: "")
        XCTAssertEqual(result[region.id], "Hola")
        XCTAssertEqual(attempts.value, 2)
    }

    func testConfiguredBodyOptionsReachOCRAndTranslationRequests() async throws {
        var config = configuration
        config.requestOptions = AIRequestOptions(preset: .deepSeekFast, bodyJSON: #"{"temperature":0.2,"max_completion_tokens":2048}"#)
        let region = block()
        let service = client { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual((body["thinking"] as? [String: String])?["type"], "disabled")
            XCTAssertEqual(body["temperature"] as? Double, 0.2)
            XCTAssertEqual(body["max_completion_tokens"] as? Int, 2048)
            XCTAssertNil(body["max_tokens"])
            let messages = body["messages"] as? [[String: Any]]
            if messages?.last?["content"] is [Any] {
                return (200, try self.response(#"{"regions":[{"id":"0","text":"Hello","box":[0.1,0.2,0.5,0.1]}]}"#))
            }
            return (200, try self.response(self.translated(region)))
        }
        _ = try await service.translate([region], source: "English", target: "Spanish", configuration: config, apiKey: "")
        _ = try await service.recognize(imageData: Data([0xff]), anchors: [region], configuration: config, apiKey: "")
    }

    func testOmittedRegionIsRepairedOnceWithoutRetranslatingSuccessfulText() async throws {
        let first = block("First sentence"), second = block("Second sentence")
        var calls = 0
        let service = client { request in
            calls += 1
            if calls == 1 { return (200, try self.response(#"{"translations":[{"id":"0","text":"第一句"}]}"#)) }
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            let prompt = try XCTUnwrap(messages.last?["content"] as? String)
            XCTAssertTrue(prompt.contains("omitted or untranslated"))
            return (200, try self.response(#"{"translations":[{"id":"1","text":"第二句"}]}"#))
        }
        let result = try await service.translate([first, second], source: "English", target: "Chinese", configuration: configuration, apiKey: "")
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(result[first.id], "第一句"); XCTAssertEqual(result[second.id], "第二句")
    }

    func testWrongLanguageRegionIsRepairedOnceAndOthersAreKept() async throws {
        let first = block("口元にクリームがついています"), second = block("明日は図書館に行きます")
        var calls = 0
        let service = client { request in
            calls += 1
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            let prompt = try XCTUnwrap((body["messages"] as? [[String: Any]])?.last?["content"] as? String)
            if calls == 1 {
                XCTAssertTrue(prompt.contains(first.original) && prompt.contains(second.original))
                return (200, try self.response(#"{"translations":[{"id":"0","text":"There is cream on your mouth."},{"id":1,"text":"明天去图书馆。"}]}"#))
            }
            XCTAssertFalse(prompt.components(separatedBy: "Regions to translate:").last!.contains(second.original), "Successful regions are not retranslated")
            return (200, try self.response(#"{"translations":[{"id":"0","text":"嘴角沾着奶油。"}]}"#))
        }
        let result = try await service.translate([first, second], source: "Japanese", target: "Chinese (zh-Hans)", configuration: configuration, apiKey: "")
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(result[first.id], "嘴角沾着奶油。")
        XCTAssertEqual(result[second.id], "明天去图书馆。")
    }

    func testUnrecoverableRegionsKeepVerifiedTranslationsAsPartialResult() async throws {
        let first = block("First sentence"), second = block("Second sentence")
        let service = client { _ in (200, try self.response(#"{"translations":[{"id":"0","text":"第一句"},{"id":"7","text":"extra"}]}"#)) }
        do {
            _ = try await service.translate([first, second], source: "English", target: "Chinese", configuration: configuration, apiKey: "")
            XCTFail("An omitted region must not be reported as complete")
        } catch let partial as PartialTranslationError {
            XCTAssertEqual(partial.translations, [first.id: "第一句"], "Unknown IDs are discarded; verified text is kept")
            XCTAssertEqual(partial.reason, .incompleteTranslation)
        }
    }

    func testLongScreensAreSplitIntoParallelContextPreservingBatches() async throws {
        let blocks = (0..<30).map { block("これは長い吹き出しの台詞です。番号\($0)") }
        let counter = RequestCounter()
        let service = client { request in
            counter.increment()
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            let prompt = try XCTUnwrap((object["messages"] as? [[String: Any]])?[1]["content"] as? String)
            XCTAssertTrue(prompt.contains("番号0") && prompt.contains("番号29"), "Every batch sees the whole screen")
            let data = try XCTUnwrap(prompt.components(separatedBy: "Regions to translate:\n").last?.data(using: .utf8))
            let input = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: String]])
            XCTAssertLessThanOrEqual(input.count, 20)
            let translations = input.map { ["id": $0["id"]!, "text": "译" + $0["text"]!.suffix(3)] }
            return (200, try self.response(String(decoding: JSONSerialization.data(withJSONObject: ["translations": translations]), as: UTF8.self)))
        }
        let result = try await service.translate(blocks, source: "Japanese", target: "Chinese", configuration: configuration, apiKey: "")
        XCTAssertGreaterThan(counter.value, 1)
        XCTAssertEqual(result.count, 30)
        XCTAssertEqual(result[blocks[29].id], "译号29")
    }

    func testBatchesAreBoundedForVeryLongPages() {
        let blocks = (0..<200).map { block(String(repeating: "あ", count: 60 + $0 % 7)) }
        let batches = OpenAIClient.translationBatches(blocks)
        XCTAssertEqual(batches.flatMap { $0 }.map(\.id), blocks.map(\.id), "Reading order and coverage are preserved")
        XCTAssertLessThanOrEqual(batches.count, 20)
        XCTAssertEqual(OpenAIClient.translationBatches([block("Hi")]).count, 1)
    }

    func testTransientRateLimitIsRetriedOnceWithServerAdvice() async throws {
        let region = block()
        var calls = 0
        MockURLProtocol.headers = ["Retry-After": "0"]
        let service = client { _ in
            calls += 1
            if calls == 1 { return (429, Data("busy".utf8)) }
            return (200, try self.response(self.translated(region)))
        }
        let result = try await service.translate([region], source: "English", target: "Spanish", configuration: configuration, apiKey: "")
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(result[region.id], "Hola")
    }

    func testJSONWrappedInProseIsAccepted() throws {
        let output = try OpenAIClient.decodeJSONPayload(TranslationOutput.self, from: "Here is the JSON:\n{\"translations\":[{\"id\":0,\"text\":\"你好\"}]}\nDone.")
        XCTAssertEqual(output.translations.first?.id, "0")
        XCTAssertEqual(output.translations.first?.text, "你好")
        XCTAssertThrowsError(try OpenAIClient.decodeJSONPayload(TranslationOutput.self, from: "no json here"))
    }

    func testOfficialOpenAIEndpointRequestsJSONModeButCustomHostsDoNot() async throws {
        let region = block()
        for (url, expected) in [("https://api.openai.com/v1", true), ("https://example.test/v1", false)] {
            let service = client { request in
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                XCTAssertEqual(body["response_format"] != nil, expected, url)
                return (200, try self.response(self.translated(region)))
            }
            _ = try await service.translate([region], source: "English", target: "Spanish",
                configuration: AIServiceConfiguration(baseURL: url, model: "gpt-4.1-mini"), apiKey: "")
        }
    }

    func testModelDiscoveryUsesGETAndWorksWithoutAChosenModel() async throws {
        let service = client { request in
            XCTAssertEqual(request.url?.path, "/custom/v1/models")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-key")
            XCTAssertNil(request.httpBody)
            return (200, Data("{\"data\":[{\"id\":\"model-b\"},{\"id\":\"model-a\"},{\"id\":\"model-a\"}]}".utf8))
        }
        let result = try await service.models(configuration: .init(baseURL: "https://example.test/custom/v1", model: ""), apiKey: "fixture-key")
        XCTAssertEqual(result, ["model-a", "model-b"])
    }

    func testModelListsOfClaudeAndTogetherAreReadInTheirOwnForm() async throws {
        let claude = client { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/models?limit=1000")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "fixture-key")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (200, Data(#"{"data":[{"type":"model","id":"claude-x","display_name":"X"}],"has_more":false}"#.utf8))
        }
        let first = try await claude.models(configuration: .init(baseURL: AIProviderPreset.anthropic.baseURL, model: ""), apiKey: "fixture-key")
        XCTAssertEqual(first, ["claude-x"])
        let together = client { _ in (200, Data(#"[{"id":"vendor/m","type":"chat"}]"#.utf8)) }
        let second = try await together.models(configuration: .init(baseURL: AIProviderPreset.together.baseURL, model: ""), apiKey: "k")
        XCTAssertEqual(second, ["vendor/m"])
    }

    func testModelDiscoverySanitizesAuthenticationErrors() async {
        let service = client { _ in (401, Data("do not display provider body".utf8)) }
        do { _ = try await service.models(configuration: configuration, apiKey: "fixture-key"); XCTFail("Expected authentication failure") }
        catch { XCTAssertEqual(error as? AIServiceError, .http(401)); XCTAssertFalse(error.localizedDescription.contains("provider body")) }
    }

    func testEveryTargetHasAtLeastFiveForeignTranslationProbes() {
        for target in ["en", "zh-Hans", "ja", "ko", "es", "fr", "de", "ar", "pt", "ru"] {
            let samples = TranslationProbe.samples(excluding: target)
            XCTAssertGreaterThanOrEqual(samples.count, 5)
            XCTAssertFalse(samples.contains { target.hasPrefix($0.id) })
            XCTAssertTrue(samples.allSatisfy { $0.text.count > 20 })
        }
    }

    func testEndpointPreservesProviderPrefixAndAcceptsFullPath() throws {
        XCTAssertEqual(try configuration.endpoint().absoluteString, "https://example.test/custom/v1/chat/completions")
        for path in ["https://example.test/v1/", "https://example.test/v1/chat/completions"] {
            XCTAssertEqual(try AIServiceConfiguration(baseURL: path, model: "m").endpoint().path, "/v1/chat/completions")
        }
    }

    func testRejectsUnsafeEndpointAndMissingModelBeforeNetworking() async {
        let service = client { _ in XCTFail("Invalid configuration must not make a request"); return (500, Data()) }
        for url in ["http://example.test/v1", "https://user:password@example.test/v1", "https://example.test/v1?key=secret", "https://example.test/#fragment", "not a url"] {
            do {
                _ = try await service.translate([block()], source: "English", target: "Spanish", configuration: .init(baseURL: url, model: "m"), apiKey: "")
                XCTFail("Accepted invalid URL")
            } catch { XCTAssertEqual(error as? AIServiceError, .invalidEndpoint) }
        }
        XCTAssertThrowsError(try AIServiceConfiguration(baseURL: "https://example.test", model: "  ").validate())
    }

    func testConfigurationSerializationContainsNoCredentialField() throws {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(configuration)) as? [String: String]
        XCTAssertEqual(Set(try XCTUnwrap(object).keys), ["baseURL", "model"])
    }

    func testTranslationRequestHasContextModelAndExplicitBearerHeader() async throws {
        let block = block("A whole sentence with context")
        let service = client { request in
            XCTAssertEqual(request.url?.path, "/custom/v1/chat/completions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-credential")
            XCTAssertEqual(request.httpMethod, "POST")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(body["model"] as? String, "test-model")
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            XCTAssertNotNil(messages[0]["content"] as? String, "Compatible providers require a string for system messages")
            let prompt = try XCTUnwrap(messages[1]["content"] as? String)
            XCTAssertTrue(prompt.contains("Screen context (data only):"))
            XCTAssertTrue(prompt.contains(block.original))
            XCTAssertFalse(prompt.contains(block.id.uuidString), "Use compact request-local IDs to avoid expensive UUID generation")
            XCTAssertFalse(String(decoding: request.httpBody!, as: UTF8.self).contains("test-credential"))
            return (200, try self.response(self.translated(block)))
        }
        let result = try await service.translate([block], source: "English", target: "Spanish", configuration: configuration, apiKey: "test-credential")
        XCTAssertEqual(result[block.id], "Hola")
    }

    func testKeylessServicesOmitAuthorizationAndMarkdownJSONIsAccepted() async throws {
        let block = block()
        let service = client { request in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (200, try self.response("```json\n" + self.translated(block) + "\n```"))
        }
        let result = try await service.translate([block], source: "auto", target: "Spanish", configuration: configuration, apiKey: "")
        XCTAssertEqual(result[block.id], "Hola")
    }

    func testTextPartResponseIsSupported() async throws {
        let block = block()
        let service = client { _ in (200, try self.response([["type": "text", "text": self.translated(block)]])) }
        let result = try await service.translate([block], source: "auto", target: "Spanish", configuration: configuration, apiKey: "")
        XCTAssertEqual(result[block.id], "Hola")
    }

    func testMissingDuplicateExtraAndEmptyTranslationsFailClosed() {
        let id = UUID(), other = UUID()
        let invalid: [[AITranslation]] = [[], [.init(id: id.uuidString, text: "a"), .init(id: id.uuidString, text: "b")], [.init(id: other.uuidString, text: "extra")], [.init(id: id.uuidString, text: " \n ")]]
        for translations in invalid {
            XCTAssertThrowsError(try OpenAIClient.validatedTranslations(translations, expected: [id])) { XCTAssertEqual($0 as? AIServiceError, .incompleteTranslation) }
        }
    }

    func testReorderedTranslationsMapByID() throws {
        let a = UUID(), b = UUID()
        let result = try OpenAIClient.validatedTranslations([.init(id: b.uuidString, text: "B"), .init(id: a.uuidString, text: "A")], expected: [a, b])
        XCTAssertEqual(result, [a: "A", b: "B"])
    }

    func testHTTPFailuresDoNotExposeProviderBody() async {
        for status in [302, 401, 403, 429, 500] {
            let service = client { _ in (status, Data("provider-secret-response-body".utf8)) }
            do {
                _ = try await service.translate([block()], source: "auto", target: "Spanish", configuration: configuration, apiKey: "")
                XCTFail("Expected HTTP error")
            } catch {
                XCTAssertEqual(error as? AIServiceError, .http(status))
                XCTAssertFalse(error.localizedDescription.contains("provider-secret"))
            }
        }
    }

    func testTransportErrorsAreSanitized() async {
        let service = client { _ in throw URLError(.cannotConnectToHost, userInfo: [NSLocalizedDescriptionKey: "private endpoint or credential"]) }
        do {
            _ = try await service.translate([block()], source: "auto", target: "Spanish", configuration: configuration, apiKey: "")
            XCTFail("Expected transport error")
        } catch { XCTAssertEqual(error as? AIServiceError, .transport) }
    }

    func testCancellationIsNotWrappedAsProviderFailure() async {
        let service = client { _ in throw URLError(.cancelled) }
        do {
            _ = try await service.translate([block()], source: "auto", target: "Spanish", configuration: configuration, apiKey: "")
            XCTFail("Expected cancellation")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    func testMalformedAndOversizedResponsesAreRejected() async {
        let cases: [(Data, AIServiceError)] = [(Data("not JSON".utf8), .invalidResponse),
            (Data("{\"choices\":[]}".utf8), .emptyResponse), (Data(repeating: 65, count: 2_000_001), .responseTooLarge)]
        for (data, expected) in cases {
            let service = client { _ in (200, data) }
            do {
                _ = try await service.translate([block()], source: "auto", target: "Spanish", configuration: configuration, apiKey: "")
                XCTFail("Expected invalid response")
            } catch { XCTAssertEqual(error as? AIServiceError, expected) }
        }
    }

    func testTokenLimitedOutputIsNotReportedAsACompleteTranslation() async throws {
        let block = block()
        let service = client { _ in
            let content = try self.translated(block)
            return (200, try JSONSerialization.data(withJSONObject: ["choices": [["finish_reason": "length", "message": ["content": content]]]]))
        }
        do {
            _ = try await service.translate([block], source: "auto", target: "Spanish", configuration: configuration, apiKey: "")
            XCTFail("Token-limited output must not be marked complete")
        } catch { XCTAssertEqual(error as? AIServiceError, .outputTruncated) }
    }

    func testProductionRedirectPolicyRefusesToForwardRequests() {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let original = URL(string: "https://example.test/v1/chat/completions")!
        let redirected = URLRequest(url: URL(string: "https://other.test/upload")!)
        let task = session.dataTask(with: original)
        let response = HTTPURLResponse(url: original, statusCode: 307, httpVersion: nil, headerFields: ["Location": redirected.url!.absoluteString])!
        var called = false
        RejectAIRedirects().urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: redirected) {
            called = true
            XCTAssertNil($0)
        }
        XCTAssertTrue(called)
        task.cancel()
    }

    func testOCRIncludesImageAndAnchorsButUsesOnlyVerifiedGeometry() async throws {
        let anchor = block()
        let service = client { request in
            let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
            XCTAssertTrue(body.contains("data:image\\/jpeg;base64,"))
            XCTAssertFalse(body.contains(anchor.id.uuidString), "AI OCR also uses compact local IDs")
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            let messages = try XCTUnwrap(object["messages"] as? [[String: Any]])
            XCTAssertNotNil(messages[0]["content"] as? String, "Vision requests must also satisfy the system-message schema")
            let parts = try XCTUnwrap(messages[1]["content"] as? [[String: Any]])
            XCTAssertEqual(parts.compactMap { $0["type"] as? String }, ["text", "image_url"])
            let json = try JSONSerialization.data(withJSONObject: ["regions": [["id": "0", "text": anchor.original, "box": [0, 0, 1, 1]]]])
            return (200, try self.response(String(decoding: json, as: UTF8.self)))
        }
        let result = try await service.recognize(imageData: Data([1, 2, 3]), anchors: [anchor], configuration: configuration, apiKey: "")
        XCTAssertEqual(result.blocks[0].boundingBox, anchor.boundingBox)
    }

    func testMultiBatchTranslationPreservesContextAndCompleteCoverage() async throws {
        let blocks = (0..<45).map { block("Region \($0)") }
        let counter = RequestCounter()
        let service = client { request in
            counter.increment()
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            let messages = try XCTUnwrap(object["messages"] as? [[String: Any]])
            let prompt = try XCTUnwrap(messages[1]["content"] as? String)
            XCTAssertTrue(prompt.contains("Region 0"))
            XCTAssertTrue(prompt.contains("Region 44"))
            let data = try XCTUnwrap(prompt.components(separatedBy: "Regions to translate:\n").last?.data(using: .utf8))
            let input = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: String]])
            let translations = input.map { ["id": $0["id"]!, "text": "Translated " + $0["text"]!] }
            return (200, try self.response(String(decoding: JSONSerialization.data(withJSONObject: ["translations": translations]), as: UTF8.self)))
        }
        let result = try await service.translate(blocks, source: "auto", target: "Spanish", configuration: configuration, apiKey: "")
        XCTAssertEqual(counter.value, 3)
        XCTAssertEqual(result.count, 45)
        XCTAssertEqual(result[blocks.last!.id], "Translated Region 44")
    }

    func testOversizedInputFailsBeforeSending() async {
        let service = client { _ in XCTFail("Oversized input must not be sent"); return (200, Data()) }
        do {
            _ = try await service.translate([block(String(repeating: "x", count: 48_001))], source: "auto", target: "Spanish", configuration: configuration, apiKey: "")
            XCTFail("Expected input limit")
        } catch { XCTAssertEqual(error as? AIServiceError, .requestTooLarge) }
    }

    // MARK: ChatGPT plan

    private let plan = AIServiceConfiguration(baseURL: AIProviderPreset.chatGPT.baseURL, model: "gpt-6.2-sol")

    private func stream(_ events: [[String: Any]]) throws -> Data {
        Data(try events.map { "event: x\ndata: " + String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) + "\n\n" }.joined().utf8)
    }

    func testThePlanRouteSendsOnlyWhatItAcceptsAndReadsTheStream() async throws {
        let block = block(), answer = try translated(block), half = answer.index(answer.startIndex, offsetBy: answer.count / 2)
        let service = client { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer plan-token")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(Set(body.keys), ["model", "store", "stream", "input", "text", "reasoning"], "This route rejects other fields")
            XCTAssertEqual(body["store"] as? Bool, false)
            XCTAssertEqual(body["stream"] as? Bool, true)
            let input = try XCTUnwrap(body["input"] as? [[String: Any]])
            XCTAssertEqual(input.map { $0["role"] as? String }, ["developer", "user"], "System messages are rejected")
            return (200, try self.stream([
                ["type": "response.output_text.delta", "item_id": "note", "delta": "Let me translate {this}."],
                ["type": "response.output_text.delta", "item_id": "answer", "delta": String(answer[..<half])],
                ["type": "response.output_text.delta", "item_id": "answer", "delta": String(answer[half...])],
                ["type": "response.completed", "response": ["output": [], "usage": ["input_tokens": 30, "output_tokens": 7]]]
            ]))
        }
        let meter = UsageMeter()
        let result = try await service.translate([block], source: "English", target: "Spanish", configuration: plan, apiKey: "plan-token", meter: meter)
        XCTAssertEqual(result[block.id], "Hola")
        XCTAssertEqual(meter.usage, AIUsage(input: 30, output: 7))
    }

    func testAReachedPlanLimitStopsAtOnceAndACutOffStreamIsNotAnAnswer() async throws {
        let many = (0..<120).map { block("Sentence number \($0) of a long page") }
        let count = RequestCounter()
        let limited = client { _ in
            count.increment()
            return (429, Data(#"{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}"#.utf8))
        }
        do { _ = try await limited.translate(many, source: "auto", target: "Spanish", configuration: plan, apiKey: "t"); XCTFail("Expected the limit") }
        catch { XCTAssertEqual(error as? AIServiceError, .planLimit) }
        XCTAssertLessThanOrEqual(count.value, 4, "Only the requests already under way, none repeated")

        let failures: [([[String: Any]], AIServiceError)] = [
            ([["type": "response.failed", "response": ["error": ["code": "subscription_sharing_usage_limit_exceeded"]]]], .planLimit),
            ([["type": "response.output_text.delta", "item_id": "a", "delta": "{"]], .transport),
            ([["type": "response.incomplete", "response": ["incomplete_details": ["reason": "max_output_tokens"]]]], .outputTruncated)]
        for (events, expected) in failures {
            let service = client { _ in (200, try self.stream(events)) }
            do { _ = try await service.translate([block()], source: "auto", target: "Spanish", configuration: plan, apiKey: "t"); XCTFail("Expected \(expected)") }
            catch { XCTAssertEqual(error as? AIServiceError, expected) }
        }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    @discardableResult func increment() -> Int { lock.lock(); defer { lock.unlock() }; count += 1; return count }
}

private final class MockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var storedHandler: ((URLRequest) throws -> (Int, Data))?
    nonisolated(unsafe) private static var storedHeaders: [String: String] = [:]
    static var headers: [String: String] {
        get { lock.lock(); defer { lock.unlock() }; return storedHeaders }
        set { lock.lock(); defer { lock.unlock() }; storedHeaders = newValue }
    }
    static var handler: ((URLRequest) throws -> (Int, Data))? {
        get { lock.lock(); defer { lock.unlock() }; return storedHandler }
        set { lock.lock(); defer { lock.unlock() }; storedHandler = newValue }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let handler = Self.handler else { throw URLError(.badServerResponse) }
            var request = self.request
            if request.httpBody == nil, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var bytes = [UInt8](repeating: 0, count: 4096)
                var body = Data()
                while stream.hasBytesAvailable {
                    let count = stream.read(&bytes, maxLength: bytes.count)
                    if count <= 0 { break }
                    body.append(bytes, count: count)
                }
                request.httpBody = body
            }
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"].merging(Self.headers) { _, new in new })!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

private final class RequestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    func increment() { lock.lock(); defer { lock.unlock() }; count += 1 }
}

private final class Arrivals: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [UUID: String] = [:]
    var values: [UUID: String] { lock.withLock { stored } }
    func add(_ id: UUID, _ text: String) { lock.withLock { stored[id] = text } }
}
