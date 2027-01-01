# AY Translate：给 AI 助手的说明

## 版本理念（AtlanYuey 定的规则）

工具、系统 SDK、语言版本和所有其他组件，一律用已知的最新版，**测试版和候选版也算**。每次改动前先查有没有更新的版本，不要凭记忆判断。

- Xcode 和模拟器不写死版本：`.github/scripts/newest-xcode.py` 选机器上最新的 Xcode（含测试版），`.github/scripts/simulator.py` 选它对应的最新 iOS，没有就先下载。
- 随 App 打包的组件也要查：[AY-Fonts](https://github.com/AtlanYuey/AY-Fonts)（同一版本号可能重新打包，要比对文件）、`@lobehub/icons-static-svg`、GitHub Actions。
- 旧写法被弃用时换成新写法。
- 最低系统仍是 iOS / iPadOS 26.5。要提高它，先问 AtlanYuey。

目前有意没用最新的：

| 组件 | 现在 | 原因 |
|---|---|---|
| 工程文件 | `project.pbxproj` | 新的 `.xcproj` 格式只有 Xcode 27 能打开，而 iOS 26 的测试要用 Xcode 26.6 编译 |
| `swift-tools-version` | 6.3 | Xcode 26.6 自带 Swift 6.3 |

不再需要用 Xcode 26 测试时，这两项一起升级。

## 其他约定

- 版本号小步走：修复和升级加第三位。
- 不写没有意义的测试。
- 签名文件、密码、描述文件和已签名的 IPA 不进仓库，也不公开；Release 只放未签名的 IPA。
- 构建、测试和发布步骤见 [开发与验证](docs/开发与验证.md)。
