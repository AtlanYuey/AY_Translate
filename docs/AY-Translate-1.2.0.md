# AY Translate 1.2.0 开发记录

## 服务商（`AIProviderPreset`）

- 45 家预设写成一张表：名称、分组、接口地址、国际平台地址、是否默认支持图片、是否可用人民币结算、搜索关键词。地址均取自各家的 OpenAI 兼容接口，并用无效密钥实际请求过 `/models` 与 `/chat/completions`，确认返回的是鉴权错误而不是地址不存在。这只证明地址有效，没有逐家用真实密钥测试翻译。
- 腾讯混元用新平台 TokenHub（旧平台 `api.hunyuan.cloud.tencent.com` 已公告停服）。
- 没有收录：零一万物（接口已下线）、Hyperbolic（已停服）、GitHub Models（密钥校验异常）、Perplexity（联网搜索类，不适合翻译）。
- 不内置模型 ID：列表由用户自己的密钥向服务商获取。
- 旧版本读到新预设名会失败，因此从这一版起，不认识的预设按“其他”读取，地址不受影响。通过 iCloud 同步的设备请都升级到 1.2.0。

## ChatGPT 会员登录（`ChatGPTPlan`、`ChatGPTSession`、`SignInCallbackListener`）

- 按 OpenAI 给开源应用的 [Sign in with ChatGPT 文档](https://developers.openai.com/siwc/token-sharing-open-source) 实现，无需申请，也不含任何客户端密钥。文档以电脑为例，没有明确写支持 iPhone；[官方论坛](https://community.openai.com/t/is-sign-in-with-chatgpt-open-source-plan-usage-supported-in-native-ios-apps/1422280)里有人在 iPhone 上用同样的方法登录成功。
- 登录页在 App 内的 `SFSafariViewController` 打开（换成外部 Safari，App 会被挂起而收不到结果）。授权后浏览器访问 `http://127.0.0.1:<随机端口>/auth/callback`，由只在登录期间存在、只监听本机的 `NWListener` 接收。使用 PKCE、`state`、`nonce`，并用 OpenAI 公布的公钥核对 ID Token 签名。
- 令牌存在钥匙串的独立条目，由所有 ChatGPT 服务共用，不进入 iCloud 同步或配置导出：续期会让旧令牌失效，两台设备共用会互相挤掉。主 App 与分享扩展用共享偏好里的短时标记错开续期。
- 翻译请求只发往 `https://api.openai.com/v1/responses`；该服务的地址不可编辑，被改动则拒绝使用。这个接口只返回流式结果，必须收到 `response.completed` 才算完整。
- 额度用完、账号或地区不可用、需要重新登录时不重试，显示原因并换下一个服务。
- 移除最后一个 ChatGPT 服务时会退出登录并通知 OpenAI 撤销令牌。
- 自动化测试用本地假服务器走完登录、验签、续期和退出，并在模拟器里用真实的应用内浏览器完成回跳；OpenAI 的真实登录页和真实额度需要会员账号，未做自动化测试。
- Claude：Anthropic [不允许](https://code.claude.com/docs/en/legal-and-compliance)第三方应用使用 Claude 会员登录。Gemini：谷歌只在 2027 年 1 月 9 日前的试点中向 [7 款指定编程工具](https://aistudio.google.com/docs/google-ai-plan-in-other-apps)开放 Ultra 会员，其他应用使用属违规。因此两者仍用 API Key。

## 译文字体（`OverlayFont`、`OverlayTypeface`、`OverlayFontView`）

- 测量和绘制译文都经过 `OverlayTypeface.font(_:)`，屏幕显示与导出一致。界面文字仍用系统字体。
- 字体文件用 `CTFontManagerCreateFontDescriptorsFromURL` 直接读取，不注册：同名字体不会冲突，文件由系统按需映射，不会整个占用分享扩展的内存。可变字体取字重 600，与默认的半粗体一致。
- 缺字用系统字体的同一字重补齐。
- 内置 AtlanYuey Sans SC 与 R SC 的 SemiBold（来自 AY-Fonts 1.0，未改动），只打包进主 App；分享扩展从外层 App 的包里读取。其他地区和字重文件较大，由用户自行导入。
- 苹果的可下载字体来自系统返回的清单。未下载的字体不报告支持的语言和字符，只能按字体名归类，所以只为自带字体很少的中、日、韩文列出；其他语言列出系统自带且能显示的字体。下载由系统保存，每次启动要重新启用。
- 导入的文件存在 App Group 容器的 `Fonts` 目录。签名时去掉了 App Group 的话，分享扩展读不到导入的文件，会改用系统字体。
- 字体选择不随 iCloud 同步，因为另一台设备不一定有同一个文件。

## 价格与图片能力（`AIModelCatalog`、`ModelCatalogStore`）

- 数据来自公开的 `models.dev/api.json`，按接口域名对应到服务商，只保留认识的服务商后约 300 KB，存在缓存目录，最多每 12 小时更新一次（带 ETag）。只在主 App 下载；分享扩展用已保存的价格。
- 百度千帆、讯飞星火、百川、PPIO、无问芯穹不在该列表中，价格要手动填写；OpenRouter 仍用它自己接口给出的价格。
- 人民币价由美元价乘 Frankfurter 的当日汇率得到；国内牌价多为整数，结果与两位有效数字相差 0.8% 以内时取整。因此是近似值，以服务商账单为准。
- 手动改过的价格不再自动更新（`automaticPrice = false`）；旧版本里已手动填写的价格同样保留。
- 与已存价格相差 1% 以内不写入，避免多台设备因汇率小数互相覆盖。

## 请求参数

- 官方 OpenAI 接口一律用 `max_completion_tokens`；其他平台上仅 OpenAI 的推理模型使用。
- “自动”会按各家文档关闭或降低思考：OpenAI、Gemini、Grok 用 `reasoning_effort: low`；DeepSeek、智谱、火山方舟用 `thinking: disabled`；通义千问用 `enable_thinking: false`。被拒绝（400/422）时去掉该参数重试一次，并在本次运行中记住。用户设置过任何思考参数时不干预。
- Claude 的模型列表接口使用它自己的请求头，聊天仍走 OpenAI 兼容接口。

## 使用顺序

列表行用系统的长按拖动（`onMove`），左滑移除；“添加 AI 服务”与顺序在同一分区。为旁白用户保留“上移 / 下移”操作。

iOS 27 新增的 `reorderable()` 试过但没有采用：在 iOS 27.2 模拟器上各拖 48 次，它有 14 次落在相邻位置，`onMove` 没有落错过。两者各有 2 次弹回原位，都发生在拖到后立即松手时。

## Apple 智能翻译

`TranslationSession.Strategy.highFidelity`（iOS 26.4 起）。默认关闭；某段没有结果或中途出错时，用标准模型的会话补译剩余部分。模拟器没有 Apple 智能，这条路径没有自动化测试，也没有真机验证。

Apple 的私有云模型需要 Apple 单独批准的权限，没有使用。

## 构建

Xcode 27.3 / iOS 27.3 SDK，最低系统 26.5。识图改用 `setComputeDevice` 指定 CPU，不再用已弃用的 `usesCPUOnly`。任务分工见 [开发与验证](开发与验证.md)。
