# AY Translate 1.3.0 开发记录

开发版，只在开发分支上；`main` 停在 1.2.1，确认好用之后再合并。

## 本机识别（`VisionTextRecognizer`、`TextLineReader`、`TextLineDecoding`）

- **为什么换**：旧接口 `VNRecognizeTextRequest` 在 iOS 27 上识别日文明显变差（[Apple 论坛](https://developer.apple.com/forums/thread/851862)）。在有人工标注的漫画页上，它只找到 4.5% 的气泡。全部改用新的 `RecognizeTextRequest` 和 `RecognizeDocumentsRequest`。
- **内置模型**：[PP-OCRv6_manga](https://huggingface.co/Kellenok/PP-OCRv6_manga) v0.3，一个找文字行（1 MB），一个读文字行（11 MB），Apache 2.0。由 `tools/convert-text-models.py` 从 ONNX 转成 Core ML（FP16）。只打包进主 App，分享扩展从外层 App 的包里读取。
- **流程**：来源语言是自动、日文或中文时，先用内置模型找字。以竖排为主的页面（漫画）只用内置模型；其余画面同时用苹果的文档识别，竖列以模型为准，横行以苹果为准，互相补上对方漏掉的。模型读得没把握时也会加上苹果的识别。其他语言用苹果的文档识别加逐行识别。
- **每种输入尺寸一个固定版本**：用可变尺寸的单个模型会让苹果的 CPU 计算库（BNNS）直接中止整个进程，在 macOS 26 的 ARM 和 Intel 上都能重现，`catch` 也拦不住。改成一个文件里多个固定尺寸的函数，权重共用，用到时才载入。改动模型后用 `tools/check-text-models.py` 在 Mac 上核对。
- **只有一个字的气泡**（“あ”“ん”）：把握不大的单字只在气泡里保留，气泡外多半是画面里的线条。
- **要不要请 AI 补读**：以前只看气泡里有没有没读到的墨迹，脸和衣服也会触发。现在还要内置模型也认为那里有字。在 209 页漫画上，触发从 82 页降到 10 页。
- **只用 CPU**：神经网络引擎要先为每种输入尺寸编译，安装后第一次会等好几秒，也会占用分享扩展的内存；这两个模型在 CPU 上已经足够快。图片还在导入时就开始载入模型，分享扩展读完即释放。
- 删掉了只为旧接口服务的补读：逐列墨迹检测、竖条拼接、多遍独立识别。

## 译文边翻边显示（`AnswerStream`、`OpenAIClient`、`AppState.show`）

- AI 请求改为流式。每段 JSON 一完整就显示，80 毫秒内到达的合并成一次绘制。
- 服务不支持流式（返回 400/422）时自动改回普通请求，并在本次运行中记住。
- 没有收到结束原因的流式回答按中断处理，不把半段当成完整结果。

## 识别和翻译合成一次请求（`PageTranslation`）

- 识别和翻译的第一个服务相同时启用：发图片和本机找到的位置，一次拿回更正后的原文和译文。失败时退回分开处理，并按使用顺序接替。
- `gemini-helium` 与 `gemini-3*-flash-lite` 用 `reasoning_effort: minimal`。`gemini-3.8-flash` 会拒绝 `minimal`（实测返回 400，与谷歌文档的表格不符），仍用 `low`。
- 实测（同样 5 页漫画，平均）：1.2.1 的做法（3.8 Flash，两次请求）5.4 秒出第一段、6.2 秒完成；Gemini Helium 一次请求 1.5 秒出第一段、1.8 秒完成。

## 测量

数据用 [OpenMantra](https://github.com/mantra-inc/open-mantra-dataset)（CC BY-NC，仅用于评测）。CI 运行时下载，不进仓库，也不进构建产物。手动触发 workflow 时勾选 `only_reading` 即可重跑。

53 页、395 个气泡，在 CI 的 ARM Mac 上，只用 CPU（1.3.0 之前的基线）：

| 读法 | 找到气泡 | 整个气泡完全正确 | 字错误率 | 每页耗时（中位数） |
|---|---|---|---|---|
| 旧接口 `VNRecognizeTextRequest` | 4.3% | 2.8% | 98.1% | 0.8 秒 |
| 1.2.1 的完整流程 | 99.2% | 86.6% | 2.6% | 2.7 秒 |
| 苹果文档识别 | 99.2% | 88.6% | 2.2% | 1.1 秒 |
| 苹果新接口 `RecognizeTextRequest` | 99.2% | 89.4% | 2.1% | 1.0 秒 |
| 内置模型（ONNX，Linux） | 99.5% | 90.4% | 2.1% | 不可比 |

内置模型与苹果新接口的准确度相当，差别主要来自标注习惯（破折号、注音）。两者取长补短最多到 92.2%，不值得为此让漫画页多等。

