import Foundation

/// Services offered by name. Every endpoint is the vendor's documented
/// OpenAI-compatible one; model IDs are never built in, because they change
/// far more often than the app does. ChatGPT is the exception: it answers from
/// the user's plan after a sign-in, through OpenAI's own request format.
nonisolated enum AIProviderPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    // Signed in, no API key
    case chatGPT
    // International
    case openAI, anthropic, gemini, xAI, mistral, meta, cohere, groq, cerebras, sambaNova, together, fireworks,
         deepInfra, nebius, novita, nvidia, ollama, venice, upstage
    // China
    case deepSeek, qwen, zhipu, moonshot, volcengine, hunyuan, qianfan, miniMax, stepFun, xiaomi, spark,
         baichuan, longCat, senseNova, huawei
    // One key, many vendors
    case openRouter, siliconFlow, vercel, huggingFace, poe, aiHubMix, ai302, modelScope, ppio, qiniu, infinigence
    case other

    var id: Self { self }

    /// A service added by a newer version (through iCloud, for example) must
    /// not make the whole saved list unreadable: it still has its own URL.
    init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }

    enum Group: CaseIterable, Sendable {
        case account, international, china, gateway, custom
        /// Localization key.
        var title: String {
            switch self {
            case .account: "Sign In, No API Key"
            case .international: "International"
            case .china: "China"
            case .gateway: "Gateways (many vendors, one key)"
            case .custom: "Custom"
            }
        }
    }

    private struct Info {
        let name: String
        let group: Group
        let url: String
        /// The same vendor's separate platform outside China, if any.
        var internationalURL: String? = nil
        var vision = true
        var yuan = false
        /// Words people may search for besides the name.
        var keywords = ""
    }

    private var info: Info {
        switch self {
        case .chatGPT: Info(name: "ChatGPT", group: .account, url: ChatGPTPlan.responsesURL, keywords: "openai gpt codex plus pro 会员 订阅 登录")
        case .openAI: Info(name: "OpenAI", group: .international, url: "https://api.openai.com/v1", keywords: "gpt")
        case .anthropic: Info(name: "Claude", group: .international, url: "https://api.anthropic.com/v1", keywords: "anthropic opus sonnet haiku")
        case .gemini: Info(name: "Gemini", group: .international, url: "https://generativelanguage.googleapis.com/v1beta/openai", keywords: "google 谷歌")
        case .xAI: Info(name: "Grok", group: .international, url: "https://api.x.ai/v1", keywords: "xai")
        case .mistral: Info(name: "Mistral", group: .international, url: "https://api.mistral.ai/v1", keywords: "pixtral")
        case .meta: Info(name: "Meta AI", group: .international, url: "https://api.meta.ai/v1", keywords: "llama muse facebook")
        case .cohere: Info(name: "Cohere", group: .international, url: "https://api.cohere.ai/compatibility/v1", keywords: "command aya")
        case .groq: Info(name: "Groq", group: .international, url: "https://api.groq.com/openai/v1", keywords: "llama")
        case .cerebras: Info(name: "Cerebras", group: .international, url: "https://api.cerebras.ai/v1")
        case .sambaNova: Info(name: "SambaNova", group: .international, url: "https://api.sambanova.ai/v1")
        case .together: Info(name: "Together AI", group: .international, url: "https://api.together.ai/v1")
        case .fireworks: Info(name: "Fireworks AI", group: .international, url: "https://api.fireworks.ai/inference/v1")
        case .deepInfra: Info(name: "DeepInfra", group: .international, url: "https://api.deepinfra.com/v1/openai")
        case .nebius: Info(name: "Nebius", group: .international, url: "https://api.tokenfactory.nebius.com/v1", keywords: "token factory")
        case .novita: Info(name: "Novita AI", group: .international, url: "https://api.novita.ai/openai/v1")
        case .nvidia: Info(name: "NVIDIA NIM", group: .international, url: "https://integrate.api.nvidia.com/v1", keywords: "英伟达")
        case .ollama: Info(name: "Ollama Cloud", group: .international, url: "https://ollama.com/v1")
        case .venice: Info(name: "Venice AI", group: .international, url: "https://api.venice.ai/api/v1")
        case .upstage: Info(name: "Upstage", group: .international, url: "https://api.upstage.ai/v1", vision: false, keywords: "solar")

        case .deepSeek: Info(name: "DeepSeek", group: .china, url: "https://api.deepseek.com/v1", yuan: true, keywords: "深度求索")
        case .qwen: Info(name: "通义千问", group: .china, url: "https://dashscope.aliyuncs.com/compatible-mode/v1",
                         internationalURL: "https://dashscope-intl.aliyuncs.com/compatible-mode/v1", yuan: true, keywords: "qwen alibaba aliyun 阿里云 百炼 dashscope")
        case .zhipu: Info(name: "智谱 · GLM", group: .china, url: "https://open.bigmodel.cn/api/paas/v4",
                          internationalURL: "https://api.z.ai/api/paas/v4", yuan: true, keywords: "zhipu glm z.ai chatglm")
        case .moonshot: Info(name: "月之暗面 · Kimi", group: .china, url: "https://api.moonshot.cn/v1",
                             internationalURL: "https://api.moonshot.ai/v1", yuan: true, keywords: "moonshot kimi")
        case .volcengine: Info(name: "火山方舟 · 豆包", group: .china, url: "https://ark.cn-beijing.volces.com/api/v3",
                               internationalURL: "https://ark.ap-southeast.bytepluses.com/api/v3", yuan: true, keywords: "doubao volcengine bytedance 字节跳动 byteplus seed")
        case .hunyuan: Info(name: "腾讯混元", group: .china, url: "https://tokenhub.tencentmaas.com/v1", yuan: true, keywords: "hunyuan tencent tokenhub")
        case .qianfan: Info(name: "百度千帆 · 文心", group: .china, url: "https://qianfan.baidubce.com/v2", yuan: true, keywords: "baidu ernie qianfan wenxin")
        case .miniMax: Info(name: "MiniMax", group: .china, url: "https://api.minimax.cn/v1",
                            internationalURL: "https://api.minimax.io/v1", yuan: true, keywords: "海螺 稀宇")
        case .stepFun: Info(name: "阶跃星辰", group: .china, url: "https://api.stepfun.com/v1",
                            internationalURL: "https://api.stepfun.ai/v1", yuan: true, keywords: "stepfun step")
        case .xiaomi: Info(name: "小米 MiMo", group: .china, url: "https://api.xiaomimimo.com/v1", yuan: true, keywords: "xiaomi mimo")
        case .spark: Info(name: "讯飞星火", group: .china, url: "https://spark-api-open.xf-yun.com/v1", vision: false, yuan: true, keywords: "spark iflytek xunfei")
        case .baichuan: Info(name: "百川智能", group: .china, url: "https://api.baichuan-ai.com/v1", vision: false, yuan: true, keywords: "baichuan")
        case .longCat: Info(name: "美团 LongCat", group: .china, url: "https://api.longcat.chat/openai/v1", yuan: true, keywords: "meituan longcat")
        case .senseNova: Info(name: "商汤日日新", group: .china, url: "https://token.sensenova.cn/v1", yuan: true, keywords: "sensenova sensetime")
        case .huawei: Info(name: "华为云 MaaS", group: .china, url: "https://api.modelarts-maas.com/openai/v1", yuan: true, keywords: "huawei modelarts pangu 盘古")

        case .openRouter: Info(name: "OpenRouter", group: .gateway, url: "https://openrouter.ai/api/v1")
        case .siliconFlow: Info(name: "硅基流动", group: .gateway, url: "https://api.siliconflow.cn/v1",
                                internationalURL: "https://api.siliconflow.com/v1", yuan: true, keywords: "siliconflow siliconcloud")
        case .vercel: Info(name: "Vercel AI Gateway", group: .gateway, url: "https://ai-gateway.vercel.sh/v1")
        case .huggingFace: Info(name: "Hugging Face", group: .gateway, url: "https://router.huggingface.co/v1")
        case .poe: Info(name: "Poe", group: .gateway, url: "https://api.poe.com/v1", keywords: "quora")
        case .aiHubMix: Info(name: "AIHubMix", group: .gateway, url: "https://aihubmix.com/v1")
        case .ai302: Info(name: "302.AI", group: .gateway, url: "https://api.302.ai/v1")
        case .modelScope: Info(name: "魔搭社区", group: .gateway, url: "https://api-inference.modelscope.cn/v1", yuan: true, keywords: "modelscope")
        case .ppio: Info(name: "PPIO 派欧云", group: .gateway, url: "https://api.ppio.com/openai/v1", yuan: true, keywords: "ppinfra paiou")
        case .qiniu: Info(name: "七牛云", group: .gateway, url: "https://api.qnaigc.com/v1", yuan: true, keywords: "qiniu")
        case .infinigence: Info(name: "无问芯穹", group: .gateway, url: "https://cloud.infini-ai.com/maas/v1", yuan: true, keywords: "infinigence infini")

        case .other: Info(name: "OpenAI（其他）", group: .custom, url: "https://api.openai.com/v1", yuan: true, keywords: "custom self-hosted 自建 自定义 new-api one-api")
        }
    }

    /// Brand name; a localization key for the vendors written in Chinese.
    var name: String { info.name }
    var group: Group { info.group }
    /// ChatGPT's mark is OpenAI's.
    var iconName: String { "provider-" + (self == .chatGPT ? Self.openAI : self).rawValue }
    var baseURL: String { info.url }
    var internationalURL: String? { info.internationalURL }
    /// Only a starting point: once a model is chosen, the model catalog says
    /// whether it reads images.
    var supportsVision: Bool { info.vision }

    /// Providers that bill in either currency depending on the account: the
    /// user chooses. Everyone else bills in US dollars.
    var billsInYuanOrDollars: Bool { info.yuan }
    func defaultCurrency(baseURL: String) -> String {
        guard info.yuan, self != .other else { return "USD" }
        return baseURL == info.internationalURL ? "USD" : "CNY"
    }

    func matches(_ query: String, localizedName: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return [info.name, localizedName, info.keywords, rawValue].contains { $0.localizedCaseInsensitiveContains(query) }
    }
}
