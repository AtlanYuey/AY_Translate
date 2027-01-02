<p align="center">
  <a href="README.md">简体中文</a> ·
  <a href="README.en.md">English</a> ·
  <a href="README.es.md">Español</a> ·
  <b>日本語</b> ·
  <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <img src="ScreenTranslate/BrandAssets.xcassets/AYBrandIcon.imageset/AYBrandIcon.png" width="112" alt="アプリアイコン">
</p>

<h1 align="center">AY Translate</h1>

<p align="center">
  <strong>元の画像の上で翻訳を読む</strong><br>
  iPhone · iPad&nbsp; | &nbsp;iOS / iPadOS 26.5+
</p>

<p align="center">
  <a href="https://github.com/AtlanYuey/AY_Translate/releases/latest"><strong>最新版をダウンロード</strong></a> ·
  <a href="#主な機能">主な機能</a> ·
  <a href="#使い方">使い方</a> ·
  <a href="#設定">設定</a> ·
  <a href="https://github.com/AtlanYuey/AY_Translate/releases">更新履歴</a>
</p>

<p align="center">
  <img src="docs/images/demo-original.png" width="32%" alt="英語の原文">
  <img src="docs/images/demo-translated.png" width="32%" alt="中国語に翻訳した同じ画像">
</p>

<p align="center"><sub>左：英語の原文。右：簡体字中国語の翻訳結果（内蔵のAtlanYuey Sansで表示）。レイアウト・色・背景はアプリが実際に描画したものです。文字の位置と訳文はサンプル用に用意しています。</sub></p>

## 主な機能

AY Translateでは、文字認識と翻訳のエンジンを個別に選び、翻訳文をスクリーンショットの元の位置に表示できます。マンガやゲーム画面、ウェブページを見ながら読み進め、必要なときに元画像に戻して確認できます。

<p align="center">
  <img src="docs/images/ja/home.png" width="23%" alt="翻訳画面">
  <img src="docs/images/ja/providers.png" width="23%" alt="AIサービスのプロバイダを選択">
  <img src="docs/images/ja/order.png" width="23%" alt="使用する順番">
  <img src="docs/images/ja/font.png" width="23%" alt="翻訳のフォント">
</p>

<p align="center"><sub>翻訳画面 · プロバイダの選択 · 使用する順番 · 翻訳のフォント。iOSシミュレーターで撮影した画面です。サービス設定はサンプルです。</sub></p>

| 機能 | できること |
| --- | --- |
| 元の位置に翻訳を表示 | 原文の位置・文字サイズ・向きに合わせて翻訳を配置し、文字の背景も補います。文字の色と縁取りもそのまま残します。マンガではセリフを吹き出しごとにまとめ、日本語の縦書きにも対応しています。 |
| デバイス上で処理 | 初期設定ではApple Vision、内蔵のマンガ文字認識モデル、Appleの翻訳機能を使用します。アカウントやAPIキーは不要です。初回は言語モデルのダウンロードが必要な場合があります。Apple Intelligence対応デバイスでは「Apple Intelligenceで翻訳」をオンにすると、時間はかかりますが、より自然な訳文になります。 |
| 翻訳のフォント | Appleのフォント、内蔵の[AtlanYuey Sans](https://github.com/AtlanYuey/AY-Fonts)（丸ゴシックもあり）、読み込んだTTF・OTF・TTCファイルから選べます。 |
| 45社のAIサービス | OpenAI、Claude、Gemini、Grok、Mistral、DeepSeek、Qwen、Kimi、OpenRouterなどを内蔵し、自前の互換APIも利用できます。 |
| ChatGPTでサインイン | Go、Plus、Pro、Businessプランなら、自分のアカウントでサインインするだけで使えます。APIキーは不要です。OpenAIのプレビュー機能のため、今後変更される場合があります。 |
| モデルと料金 | モデル一覧を検索でき、料金と画像対応の有無をその場で確認できます。主なモデルの料金は自動で更新され、自分で入力することもできます。 |
| 使用する順番 | 文字認識と翻訳で別々に順番を設定でき、長押ししてドラッグすると並べ替えられます。エラーや利用上限に達した場合は次のサービスに切り替わり、最後はデバイス上のエンジンが処理します。 |
| AIによる文字認識の補助 | まずデバイス上で認識し、手書き文字や装飾文字、読み落としなど、再確認が必要な箇所がある場合にAIを使用できます。使用前に確認を表示する設定もあります。 |
| スクリーンショットのショートカット | 付属のショートカットをアクションボタンや背面タップに割り当て、使用中のアプリの上で翻訳結果を確認できます。 |
| 料金とプライバシー | サービスごとの使用量や料金を確認し、月間の利用上限を設定できます。許可した場合、選んだサービスに文字認識用の画像または翻訳用の認識済みテキストを送信します。履歴の保存は任意です。 |
| 対応デバイスと言語 | iPhone、iPad、折りたたみ式iPhoneの縦向きと横向きに対応しています。表示言語は12言語、翻訳先は11言語です。 |

## 使い方

1. リリースページから未署名のIPAをダウンロードします。自分の証明書で**本体アプリと共有機能拡張**に署名してからインストールします。署名ツールがプロビジョニングプロファイルを一つしか指定できない場合は、両方のバンドルIDが対象に含まれることを確認してください。[署名ガイド（中国語）](docs/Signing-and-iCloud.md)
2. 「翻訳」で原文の言語と翻訳先の言語を選び、「画像を選んで翻訳」をタップします。システムの共有メニューからAY Translateを選ぶこともできます。
3. スクリーンショットから起動するには「設定 → クイック操作 → アクションボタンとショートカット」でショートカットを追加し、システム設定でアクションボタンまたは背面タップに割り当てます。
4. AIを使うには「設定 → 文字認識エンジン」または「翻訳エンジン」を開き、「使用する順番」の「AIサービスを追加」をタップします。プロバイダを選び、APIキーを貼り付けてモデルを選択し、保存すると順番に加わります。ChatGPTのプランをお持ちの場合は「ChatGPT」を選んでサインインするだけで、APIキーは不要です。

結果画面ではピンチやドラッグで細部を確認でき、ダブルタップで拡大表示を切り替えられます。右下のアイコンをタップすると元画像と翻訳結果が切り替わります。長押しすると全文表示、コピー、処理時間やAI使用量の確認ができます。

自分でビルドするにはXcode 26.6以降が必要です。リリース版はXcode 27.3でビルドしています。

## 設定

| 変更したい項目 | 場所 |
| --- | --- |
| アプリの表示言語 | 設定 → アプリの言語 |
| 原文の言語、文字認識エンジン、AI補助とサービスの利用順 | 設定 → 文字認識 |
| 翻訳先の言語、翻訳エンジンとサービスの利用順 | 設定 → 翻訳 |
| モデル、リクエストの設定、認識・翻訳のテスト、使用量と料金 | 設定 → AIサービス → 対象のサービス |
| フォント、文字サイズ、表示スタイル、結果の初期表示、タップ時の詳細表示 | 設定 → 表示 |
| 履歴の保存と削除 | 設定 → 翻訳履歴 |
| iCloud同期と設定のコピー | 設定 → 設定の同期 |
| クラウド処理の許可を取り消す | 設定 → プライバシー |
| バージョン、処理の診断、オープンソースライセンス | 設定 → AY Translateについて |

Apple Developerアカウントをお持ちの場合は、iCloudで設定を同期できます。APIキーの同期は別途選択でき、スクリーンショットと履歴は同期の対象外です。[iCloudの設定方法（中国語）](docs/Signing-and-iCloud.md)

---

BahaaとコントリビューターによるTranslate Screenをベースに、Apache 2.0ライセンスで公開しています。[元のプロジェクト](https://github.com/0xffvirus/translate-screen) · [ライセンス](LICENSE) · [著作者・第三者ライセンスの表記](NOTICE)
