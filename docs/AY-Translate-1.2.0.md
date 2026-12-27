# AY Translate 1.2.0 开发记录

## 服务商（`AIProviderPreset`）

- 45 家预设写成一张表：名称、分组、接口地址、国际平台地址、是否默认支持图片、是否可用人民币结算、搜索关键词。地址均取自各家的 OpenAI 兼容接口，并用无效密钥实际请求过 `/models` 与 `/chat/completions`，确认返回的是鉴权错误而不是地址不存在。这只证明地址有效，没有逐家用真实密钥测试翻译。
- 腾讯混元用新平台 TokenHub（旧平台 `api.hunyuan.cloud.tencent.com` 已公告停服）。
- 没有收录：零一万物（接口已下线）、Hyperbolic（已停服）、GitHub Models（密钥校验异常）、Perplexity（联网搜索类，不适合翻译）。
- 不内置模型 ID：列表由用户自己的密钥向服务商获取。
- 旧版本读到新预设名会失败，因此从这一版起，不认识的预设按“其他”读取，地址不受影响。通过 iCloud 同步的设备请都升级到 1.2.0。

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
