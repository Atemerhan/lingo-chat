# LingoChat

[![iOS CI](https://github.com/Atemerhan/lingo-chat/actions/workflows/ios.yml/badge.svg)](https://github.com/Atemerhan/lingo-chat/actions/workflows/ios.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-10b981.svg)](./LICENSE)
[![iOS 18+](https://img.shields.io/badge/iOS-18.0%2B-000000.svg?logo=apple)](https://developer.apple.com/ios/)
[![Swift 5 / SwiftUI](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20CryptoKit-F05138.svg?logo=swift)](https://developer.apple.com/swift/)
[![Supabase](https://img.shields.io/badge/Backend-Supabase%20Realtime%20%2B%20RLS-3ECF8E.svg?logo=supabase)](./supabase/README.md)

**[简体中文](./README.md) · [English](./README_EN.md) · [Supabase 部署](./supabase/README.md) · [隐私政策](./docs/privacy-policy.md) · [协作约定](./CONTRIBUTING.md)**

一对一端到端加密自动翻译聊天 App（iOS 18+）。双方各自设置偏好语言，对方发来的密文消息在**你自己的手机上**解密并优先离线翻译成你的语言，长按气泡随时查看原文。

> **当前状态（MVP 已整合）**：端侧优先 + 云端兜底混合翻译模块（含离线语言包管理、60 天/8 MB SwiftData 缓存淘汰与 Edge Function 用户级限流）、X25519 + HKDF-SHA256 + ChaChaPoly 端到端加密、Supabase 表结构/RLS/30 天密文自动清理、首启语言引导/聊天界面/RTL 阿拉伯语排版、以及举报/拉黑/内容过滤/EULA 同意门控均已合入 `main` 并附带完整单元测试。

## MVP 范围

| 包含 | 第二版 |
|---|---|
| 一对一文字聊天 | 群聊 |
| 用 Apple 登录 | 语音消息 / 语音翻译 |
| 偏好语言 + 接收方自动翻译、长按看原文 | 键盘扩展（在其他聊天 App 里用） |
| 端到端加密（服务器只存密文） | |
| 举报、拉黑、隐私政策（上架必需） | |
| 首批 6 种语言：中文（简体）、English、Русский、Қазақша、العربية（从右到左）、Español | |

## 架构

```
发送方手机                         Supabase                        接收方手机
──────────                        ────────                        ──────────
原文 ──加密(Core/Crypto)──▶  messages 表（只有密文） ──Realtime──▶  解密(Core/Crypto)
                                                                       │
                                                                       ▼
                                                           MessageTranslator（Core/Translation）
                                                             1. 本地缓存命中？→ 直接用
                                                             2. NaturalLanguage 识别源语言
                                                             3. TranslationRouter 选引擎
                                                                ├─ Apple Translation（端侧/离线）
                                                                └─ CloudTranslator ──HTTPS──▶ Edge Function `translate` ──▶ 大模型
                                                             4. 译文写入本地缓存（SwiftData）
```

要点：

- **翻译在接收方设备上做。** 发送方只发原文密文；接收方改了偏好语言也不需要对方重发，以后做群聊每个人各看各的语言。
- **端侧优先。** Apple Translation 框架能覆盖的语言对（且语言包已下载）在本机离线翻译，免费、不出设备。
- **云端兜底。** 哈萨克语等 Apple 不支持的语言，或端侧失败时，调用 Supabase Edge Function `translate`。模型密钥只在服务端，App 里没有。
  ⚠️ 走云端时这一条消息的明文会经过 Edge Function 和模型服务商，隐私政策必须说明（函数本身不记录正文）。
- **允许云端翻译**（设置项，默认开）。UserDefaults 键是 `allowCloudTranslation`，请保持这个名字：隐私政策会引用它。关闭后路由器不会调用 `CloudTranslator`；端侧不支持的语言对返回原文，`TranslationEngine` 为 `unavailable`（raw value 同样是 `unavailable`），聊天气泡可以显示提示。
- **译文缓存** 按「消息 id + 目标语言」存在本机 SwiftData，同一条消息不会重复翻译、不会重复花钱；并发请求会合并。超过 60 天或译文总体积超过 8 MB 的旧条目会被淘汰（启动时、每次写入后、以及每 6 小时）。缓存文件使用 `completeUntilFirstUserAuthentication`。退出登录时清空。

### 系统版本与端侧翻译

| 系统 | 端侧翻译 |
|---|---|
| iOS 18 – 25 | 最低部署目标。`LanguageAvailability` + 通过隐形 `TranslationHostView` 的 `.translationTask` 拿会话。设置页用 `prepareTranslation()` 下载离线语言包 |
| iOS 26+（Xcode 26 编译） | 语言包已安装时直接 `TranslationSession(installedSource:target:)` |

iOS 17.x 没有可编程的端侧翻译 API，本仓库把最低系统提到 18.0 并去掉了“17.x 全部走云端”的分支。这是给项目所有者确认的改动。

默认策略：语言包「支持但未下载」时先走云端，避免收消息时突然弹系统下载框（可在 `TranslationRoutingPolicy` 调整）。

## 目录结构

```
project.yml                 XcodeGen 规格（不提交 .xcodeproj）
Config/                     xcconfig；Secrets.xcconfig 不提交
App/                        入口、依赖容器 AppEnvironment、根视图、登录页
Features/Chat/              会话列表、聊天页、消息气泡、举报弹窗
Features/Settings/          设置页、翻译测试页（DEBUG）
Core/Translation/           翻译模块（已实现）
Core/Crypto/                端到端加密（X25519 + HKDF-SHA256 + ChaChaPoly，私钥在 Keychain）
Core/Backend/               Supabase Auth / Postgres / Realtime
Core/Moderation/            举报/拉黑产品流程、法律链接（ahi；数据访问走 BackendClient）
Resources/                  6 种语言的 Localizable.strings、Assets
Tests/LingoChatTests/       单元测试
supabase/                   migrations（koki：表、RLS、删号、30 天清理）、functions/translate
.github/workflows/ios.yml   CI：生成项目 → 编译 → 模拟器跑测试；TestFlight 上传（默认关闭）
docs/                       隐私政策草稿等上架材料
```

## 分工

| 模块 | 负责人 |
|---|---|
| 界面与聊天页（`Features/`、`App/` 界面） | kohi |
| Supabase 后端 + 端到端加密（`Core/Backend`、`Core/Crypto`、`supabase/migrations`） | koki |
| 翻译模块 + 本地缓存（`Core/Translation`、`supabase/functions/translate`） | zhasi |
| 举报/拉黑、隐私政策、App Store 材料（`Core/Moderation`、`Features/Chat/ReportSheetView.swift`、`docs/`） | ahi |

代码里用 `TODO(名字)` 标出每个人待办，搜索即可：`grep -rn "TODO(koki)" .`

## 本地运行（需要 Mac）

```bash
brew install xcodegen
cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig   # 填 Supabase 地址、anon key、Team ID
xcodegen generate
open LingoChat.xcodeproj
```

- Xcode 16 或更新（建议 Xcode 26，可启用 iOS 26 的端侧翻译直连 API）。
- 端侧翻译要在**真机**上测（模拟器里 Translation 框架不可用或不稳定）。
- 没有后端时：DEBUG 包的登录页有「跳过登录」，设置页有「翻译测试」，可以单独验证翻译链路。
- 「用 Apple 登录」需要在开发者账号里给 Bundle ID 打开 Sign in with Apple 能力，并在 Supabase Auth 里启用 Apple Provider。

运行测试：

```bash
xcodebuild test -project LingoChat.xcodeproj -scheme LingoChat \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
```

## 没有 Mac 也能开发

每次 push / PR，GitHub Actions 会在 macOS 机器上 `xcodegen generate`、编译并在模拟器跑单元测试。

TestFlight 自动上传（`testflight` job）默认不运行，开启方法：

1. App Store Connect → 用户和访问 → 集成 → 生成 API 密钥（App Manager 权限），下载 `.p8`。
2. 仓库 Settings → Secrets 添加：`ASC_KEY_ID`、`ASC_ISSUER_ID`、`ASC_KEY_P8_BASE64`（`base64 -i AuthKey_XXX.p8`）、`APPLE_TEAM_ID`、`SUPABASE_URL_HOST`（如 `abcd.supabase.co`）、`SUPABASE_ANON_KEY`。
3. 在 App Store Connect 里先创建 App（Bundle ID `com.hotahbas.lingochat`，可在 `project.yml` 修改）。
4. 仓库 Settings → Variables 添加 `ENABLE_TESTFLIGHT = true`。

**密钥不要发在群里，也不要提交进仓库。**

## 云端翻译函数

见 [supabase/README.md](supabase/README.md)。
