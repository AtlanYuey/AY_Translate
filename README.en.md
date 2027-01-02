<p align="center">
  <a href="README.md">简体中文</a> ·
  <b>English</b> ·
  <a href="README.es.md">Español</a> ·
  <a href="README.ja.md">日本語</a> ·
  <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <img src="ScreenTranslate/BrandAssets.xcassets/AYBrandIcon.imageset/AYBrandIcon.png" width="112" alt="App icon">
</p>

<h1 align="center">AY Translate</h1>

<p align="center">
  <strong>Read translations right where the original text was</strong><br>
  iPhone · iPad&nbsp; | &nbsp;iOS / iPadOS 26.5+
</p>

<p align="center">
  <a href="https://github.com/AtlanYuey/AY_Translate/releases/latest"><strong>Download latest release</strong></a> ·
  <a href="#features">Features</a> ·
  <a href="#get-started">Get started</a> ·
  <a href="#settings">Settings</a> ·
  <a href="https://github.com/AtlanYuey/AY_Translate/releases">Release notes</a>
</p>

<p align="center">
  <img src="docs/images/demo-original.png" width="32%" alt="English original">
  <img src="docs/images/demo-translated.png" width="32%" alt="The same image translated into Chinese">
</p>

<p align="center"><sub>Left: an English original. Right: its Simplified Chinese translation in the built-in AtlanYuey Sans. Layout, colors and background are rendered by the app; the sample’s text positions and translations are preset.</sub></p>

## Features

AY Translate lets you choose separate engines for text recognition and translation, then puts the result back into the screenshot. Read manga, game screens or web pages in context and switch to the original whenever you want to check it.

<p align="center">
  <img src="docs/images/en/home.png" width="23%" alt="Translate screen">
  <img src="docs/images/en/providers.png" width="23%" alt="Choosing an AI provider">
  <img src="docs/images/en/order.png" width="23%" alt="Order of use">
  <img src="docs/images/en/font.png" width="23%" alt="Translation font">
</p>

<p align="center"><sub>Translate · Providers · Order of use · Translation font. Screenshots from the iOS simulator with sample service configurations.</sub></p>

| Feature | What it does |
| --- | --- |
| In-place translation | Places translations using the position, size and direction of the original text, fills in the background behind it, and keeps its colour and outline. Manga dialogue is grouped by speech bubble, with support for vertical Japanese. |
| On-device by default | Uses Apple Vision, built-in models for manga text and Apple Translation without an account or API key. The system may need to download language models on first use. Devices with Apple Intelligence can turn on **Translate with Apple Intelligence** for more fluent but slower results. |
| Translation font | Use Apple’s fonts, the built-in [AtlanYuey Sans](https://github.com/AtlanYuey/AY-Fonts) and its rounded design, or import your own TTF, OTF and TTC files. |
| 45 AI providers | OpenAI, Claude, Gemini, Grok, Mistral, DeepSeek, Qwen, Doubao, Kimi, GLM, OpenRouter and more, plus any compatible or self-hosted service. |
| Sign in with ChatGPT | Go, Plus, Pro and Business subscribers can sign in to their own account instead of using an API key. This is an OpenAI preview and may change. |
| Models and prices | Search the model list and see prices and image support at a glance. Prices of common models update by themselves, or you can enter your own. |
| Order of use | Set separate orders for OCR and translation: touch, hold and drag to rearrange. If a service fails or reaches its spending limit, the next one takes over, with the on-device engine as the final fallback. |
| AI-assisted OCR | Start on-device and use AI only when the image needs a second pass, for example for handwriting, stylized lettering or missed text. You can ask the app to confirm before calling AI. |
| Screenshot shortcut | Bind the included shortcut to the Action button or Back Tap. Read the result over the app you were using. |
| Costs and privacy | Track usage and costs per service and set monthly limits. With your permission, AI OCR sends the image to the chosen provider and AI translation sends the recognized text. Saving history is optional. |
| Devices and languages | Adapts to iPhone, iPad and the foldable iPhone in portrait and landscape. The interface comes in 12 languages, and you can translate into 11. |

## Get started

1. Download the unsigned IPA from Releases. Sign **the main app and the share extension** with your certificate before installing. If your signing tool accepts a single provisioning profile, check that it covers both bundle IDs. [Signing guide in Chinese](docs/Signing-and-iCloud.md)
2. Open **Translate**, select the source and target languages, and tap **Choose Image to Translate**. You can also select AY Translate from the system share sheet.
3. To translate a screenshot, add the shortcut under **Settings → Quick Actions → Action Button & Shortcuts**, then assign it to the Action button or Back Tap in system settings.
4. To use AI, open **Settings → OCR Engine** or **Translation Engine** and tap **Add AI Service** in the order of use. Choose a provider, paste your API key and pick a model; once saved, it joins the order. With a ChatGPT plan, choose **ChatGPT** and sign in; no key is needed.

Pinch and drag to explore the image, or double-tap to toggle zoom. Tap the bottom-right icon to switch between the original and translation. Touch and hold it to read the full text, copy either version, or check processing times and AI usage.

To build the app yourself, you need Xcode 26.6 or later. Releases are built with Xcode 27.3.

## Settings

| To change | Go to |
| --- | --- |
| App interface language | Settings → App Language |
| Source language, OCR engine, AI assistance and service order | Settings → OCR |
| Target language, translation engine and service order | Settings → Translation |
| Models, request parameters, OCR or translation tests, usage and costs | Settings → AI Services → Select a service |
| Font, text size, overlay style, initial result view and tap for details | Settings → Display |
| Save or clear history | Settings → Translation History |
| iCloud sync and configuration copying | Settings → Configuration Sync |
| Revoke cloud processing permission | Settings → Privacy |
| Version, processing diagnostics and open-source licenses | Settings → About AY Translate |

Apple Developer account holders can enable iCloud settings sync and separately opt in to syncing API keys. Screenshots and history stay out of iCloud sync. [iCloud setup in Chinese](docs/Signing-and-iCloud.md)

---

Based on Translate Screen by Bahaa and contributors. Released under Apache 2.0. [Upstream project](https://github.com/0xffvirus/translate-screen) · [License](LICENSE) · [Attribution and third-party notices](NOTICE)
