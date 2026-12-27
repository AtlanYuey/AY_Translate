import Foundation

/// What is publicly known about one model of one provider.
nonisolated struct AIModelInfo: Codable, Equatable, Sendable {
    /// US dollars per million tokens.
    var price: AIPrice?
    var readsImages: Bool
    var writesText: Bool
    /// "YYYY-MM-DD"
    var released: String?
}

/// Prices and abilities of current models, from the public models.dev list.
/// Fetching it sends nothing about the user, their services or their keys.
nonisolated struct AIModelCatalog: Codable, Equatable, Sendable {
    static let source = URL(string: "https://models.dev/api.json")!
    /// The European Central Bank's daily rate, for services billed in yuan.
    static let exchangeRateSource = URL(string: "https://api.frankfurter.dev/v1/latest?base=USD&symbols=CNY")!

    /// Provider key → model ID → facts.
    var providers: [String: [String: AIModelInfo]] = [:]
    var yuanPerDollar: Double?
    var fetchedAt = Date.distantPast
    var etag: String?

    /// The list names providers; services are known by the host they talk to.
    private static let providerKeys: [String: String] = [
        "api.openai.com": "openai", "api.anthropic.com": "anthropic", "generativelanguage.googleapis.com": "google", "api.x.ai": "xai",
        "api.mistral.ai": "mistral", "api.meta.ai": "meta", "api.cohere.ai": "cohere", "api.cohere.com": "cohere", "api.groq.com": "groq",
        "api.cerebras.ai": "cerebras", "api.sambanova.ai": "sambanova", "api.together.ai": "togetherai", "api.together.xyz": "togetherai",
        "api.fireworks.ai": "fireworks-ai", "api.deepinfra.com": "deepinfra", "api.tokenfactory.nebius.com": "nebius", "api.novita.ai": "novita-ai",
        "integrate.api.nvidia.com": "nvidia", "ollama.com": "ollama-cloud", "api.venice.ai": "venice", "api.upstage.ai": "upstage",
        "api.deepseek.com": "deepseek", "dashscope.aliyuncs.com": "alibaba-cn", "dashscope-intl.aliyuncs.com": "alibaba",
        "open.bigmodel.cn": "zhipuai", "api.z.ai": "zai", "api.moonshot.cn": "moonshotai-cn", "api.moonshot.ai": "moonshotai",
        "ark.cn-beijing.volces.com": "volcengine", "ark.ap-southeast.bytepluses.com": "byteplus", "tokenhub.tencentmaas.com": "tencent-tokenhub",
        "api.minimax.cn": "minimax-cn", "api.minimaxi.com": "minimax-cn", "api.minimax.io": "minimax", "api.stepfun.com": "stepfun", "api.stepfun.ai": "stepfun-ai",
        "api.xiaomimimo.com": "xiaomi", "api.longcat.chat": "longcat", "token.sensenova.cn": "sensenova", "api.modelarts-maas.com": "huawei-maas",
        "openrouter.ai": "openrouter", "api.siliconflow.cn": "siliconflow-cn", "api.siliconflow.com": "siliconflow", "ai-gateway.vercel.sh": "vercel",
        "router.huggingface.co": "huggingface", "api.poe.com": "poe", "aihubmix.com": "aihubmix", "api.302.ai": "302ai",
        "api-inference.modelscope.cn": "modelscope", "api.qnaigc.com": "qiniu-ai"
    ]

    static func providerKey(for configuration: AIServiceConfiguration) -> String? {
        guard let host = try? configuration.endpoint().host?.lowercased() else { return nil }
        return providerKeys[host]
    }

    func models(for configuration: AIServiceConfiguration) -> [String: AIModelInfo] {
        Self.providerKey(for: configuration).flatMap { providers[$0] } ?? [:]
    }

    /// Match the model as listed, then without a dated snapshot suffix
    /// ("name-2026-08-01"), then ignoring case.
    func info(for configuration: AIServiceConfiguration, model: String? = nil) -> AIModelInfo? {
        let known = models(for: configuration)
        guard !known.isEmpty else { return nil }
        let id = configuration.normalizedModelID(model ?? configuration.model)
        if let exact = known[id] { return exact }
        let undated = id.replacingOccurrences(of: #"-20\d{2}-?\d{2}-?\d{2}$"#, with: "", options: .regularExpression)
        if let match = known[undated] { return match }
        return known.first { $0.key.lowercased() == undated.lowercased() }?.value
    }

    /// The current price of a service's model in its own billing currency.
    func price(for service: SavedAIService) -> AIPrice? {
        guard let price = info(for: service.configuration)?.price else { return nil }
        guard service.billingCurrency == "CNY" else { return price }
        guard let rate = yuanPerDollar, rate > 1, rate < 30 else { return nil }
        // Yuan list prices are round numbers; the detour through dollars and
        // another day's rate leaves 19.96 for 20.
        func yuan(_ dollars: Double) -> Double {
            let value = dollars * rate
            guard value > 0 else { return 0 }
            let unit = pow(10, floor(log10(value)) - 1)
            let round = (value / unit).rounded() * unit
            let result = abs(round - value) <= value * 0.008 ? round : value
            return (result * 10_000).rounded() / 10_000
        }
        return AIPrice(input: yuan(price.input), output: yuan(price.output))
    }

    // MARK: Reading the published files

    /// Only the providers the app knows are kept: about 5 % of the full list.
    static func providers(inModelsDev data: Data) throws -> [String: [String: AIModelInfo]] {
        try JSONDecoder().decode(ModelsDev.self, from: data).providers
    }

    static func yuanPerDollar(inRates data: Data) -> Double? {
        struct Rates: Decodable { let rates: [String: Double] }
        return (try? JSONDecoder().decode(Rates.self, from: data))?.rates["CNY"]
    }

    private struct ModelsDev: Decodable {
        struct Key: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }
        struct Provider: Decodable { let models: [String: Lenient] }
        /// One malformed model must not hide the rest.
        struct Lenient: Decodable {
            let model: Model?
            init(from decoder: Decoder) throws { model = try? Model(from: decoder) }
        }
        struct Model: Decodable {
            struct Cost: Decodable { let input: Double?; let output: Double? }
            struct Modalities: Decodable { let input: [String]?; let output: [String]? }
            let cost: Cost?
            let modalities: Modalities?
            let release_date: String?
        }

        var providers: [String: [String: AIModelInfo]] = [:]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Key.self)
            for key in Set(AIModelCatalog.providerKeys.values) {
                guard let provider = try? container.decodeIfPresent(Provider.self, forKey: Key(stringValue: key)) else { continue }
                providers[key] = provider.models.compactMapValues { entry in
                    guard let model = entry.model else { return nil }
                    var price: AIPrice?
                    if let input = model.cost?.input, let output = model.cost?.output, input.isFinite, output.isFinite, input >= 0, output >= 0, input + output > 0 {
                        price = AIPrice(input: input, output: output)
                    }
                    return AIModelInfo(price: price, readsImages: model.modalities?.input?.contains("image") ?? false,
                                       writesText: model.modalities?.output?.contains("text") ?? true, released: model.release_date)
                }
            }
            guard !providers.isEmpty else { throw AIServiceError.invalidResponse }
        }
    }
}
