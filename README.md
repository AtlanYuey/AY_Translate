<p align="center">
  <b>简体中文</b> ·
  <a href="README.en.md">English</a> ·
  <a href="README.es.md">Español</a> ·
  <a href="README.ja.md">日本語</a> ·
  <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <img src="ScreenTranslate/BrandAssets.xcassets/AYBrandIcon.imageset/AYBrandIcon.png" width="112" alt="应用图标">
</p>

<h1 align="center">AY Translate</h1>

<p align="center">
  <strong>在原画面里读译文</strong><br>
  iPhone · iPad&nbsp; | &nbsp;iOS / iPadOS 26.5+
</p>

<p align="center">
  <a href="https://github.com/AtlanYuey/AY_Translate/releases/latest"><strong>下载最新版</strong></a> ·
  <a href="#功能一览">功能一览</a> ·
  <a href="#开始使用">开始使用</a> ·
  <a href="#设置入口">设置入口</a> ·
  <a href="https://github.com/AtlanYuey/AY_Translate/releases">更新记录</a>
</p>

<p align="center">
  <img src="docs/images/demo-original.png" width="32%" alt="英文原图">
  <img src="docs/images/demo-translated.png" width="32%" alt="同一张图的中文译图">
</p>

<p align="center"><sub>左：原图。右：译图，字体为内置的 AtlanYuey Sans。排版、颜色和背景由 App 实际生成；示例的文字位置和译文是预设的。</sub></p>

## 功能一览

AY Translate 可以分别选择文字识别和翻译引擎，再把译文放回截图里。阅读漫画、游戏界面或网页时，可以保留画面的上下文，随时切换原图核对。

<p align="center">
  <img src="docs/images/zh-Hans/home.png" width="23%" alt="翻译首页">
  <img src="docs/images/zh-Hans/providers.png" width="23%" alt="选择 AI 服务商">
  <img src="docs/images/zh-Hans/order.png" width="23%" alt="使用顺序">
  <img src="docs/images/zh-Hans/font.png" width="23%" alt="译文字体">
</p>

<p align="center"><sub>翻译首页 · 选择服务商 · 使用顺序 · 译文字体。截图来自 iOS 模拟器，服务配置为示例。</sub></p>

| 功能 | 实际体验 |
| --- | --- |
| 原位翻译 | 结合原文的位置、字号和方向排版，并补好原文字后面的背景，并保留文字颜色和描边。翻译漫画时按气泡组织句子，支持竖排日文。 |
| 默认在本机处理 | 使用 Apple Vision、内置的漫画文字模型和 Apple 翻译，无需账号或 API 密钥。首次使用可能需要下载语言模型。支持 Apple 智能的设备可以打开「用 Apple 智能翻译」，译文更通顺，但更慢。 |
| 译文字体 | 可用苹果字体、内置的 [AtlanYuey Sans](https://github.com/AtlanYuey/AY-Fonts) 黑体和圆体，或导入自己的 TTF、OTF、TTC 文件。 |
| 45 家 AI 服务商 | OpenAI、Claude、Gemini、Grok、DeepSeek、通义千问、豆包、Kimi、智谱、腾讯混元、OpenRouter、硅基流动等，也可接入自建兼容接口。 |
| 用 ChatGPT 会员登录 | Go、Plus、Pro、Business 会员登录自己的账号就能用，无需 API 密钥。这是 OpenAI 的预览功能，之后可能调整。 |
| 模型与价格 | 模型列表可搜索，直接显示价格和是否支持图片。常见模型的价格自动更新，也可以自己填写。 |
| 使用顺序 | 识别与翻译各自排序，长按拖动即可调整。服务失败或达到花销上限时依次切换，最后由本机引擎接手。 |
| AI 辅助识别 | 可以先用本机识别，只在手写字、艺术字或漏字等情况需要补读时使用 AI，也可以设置为调用前询问。 |
| 截图快捷翻译 | 将内置快捷指令绑定到操作按钮或轻点背面，在当前应用上方查看结果。 |
| 费用与隐私 | 可查看各服务的用量和费用并设月度上限。授权后，AI 识别会将图片发给所选服务，AI 翻译会发送识别出的文字。历史记录可按需开启。 |
| 设备与语言 | 适配 iPhone、iPad 和折叠屏 iPhone 的横竖屏。界面有 12 种语言，译文可选 11 种。 |

## 开始使用

1. 从发布页下载未签名的 IPA，用自己的证书为**主应用和分享扩展**签名后安装。若使用只接受一份描述文件的签名工具，需确认描述文件同时覆盖两个 Bundle ID。[签名配置方法](docs/Signing-and-iCloud.md)
2. 打开「翻译」，选好源语言和目标语言，然后点击「选择图片翻译」。也可以在系统分享菜单中选择 AY Translate。
3. 想用截图触发，在「设置 → 快捷操作 → 操作按钮与快捷指令」添加截图翻译指令，再到系统设置绑定操作按钮或轻点背面。
4. 想用 AI，在「设置 → 识别引擎」或「翻译引擎」的使用顺序里点「添加 AI 服务」，选服务商、粘贴 API 密钥、从列表选模型，保存后就会加入顺序。有 ChatGPT 会员的话选「ChatGPT」直接登录，不需要密钥。

在结果页双指缩放、拖动查看细节，双击切换缩放。点击右下角图标切换原图和译图，长按可读全文、复制原文或译文，以及查看处理耗时和 AI 用量。

想自己编译，需要 Xcode 26.6 或更新版本；发布版使用 Xcode 27.3。

## 设置入口

| 想调整什么 | 在哪里 |
| --- | --- |
| 软件界面语言 | 设置 → 软件语言 |
| 源语言、识别引擎、AI 辅助与使用顺序 | 设置 → 文字识别 |
| 目标语言、翻译引擎与使用顺序 | 设置 → 译文 |
| 模型、请求参数、识别或翻译测试、用量和费用 | 设置 → AI 服务 → 选择服务 |
| 译文字体、字号、显示样式、默认结果、点字详情 | 设置 → 显示 |
| 保存或清空历史 | 设置 → 翻译历史 |
| iCloud 同步、配置复制 | 设置 → 配置同步 |
| 撤销云端调用许可 | 设置 → 隐私 |
| 版本、处理诊断、开源许可 | 设置 → 关于 AY Translate |

有 Apple 开发者账号的用户可以开启 iCloud 设置同步，并单独选择是否同步 API 密钥。截图和历史不参与同步。[iCloud 配置方法](docs/Signing-and-iCloud.md)

---

基于 Bahaa 及贡献者的 Translate Screen，采用 Apache 2.0 许可证。[上游项目](https://github.com/0xffvirus/translate-screen) · [许可证](LICENSE) · [署名与第三方许可](NOTICE)
