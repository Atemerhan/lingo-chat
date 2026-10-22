# 协作约定

## 模块负责人

| 模块 | 负责人 | 路径 |
|---|---|---|
| 界面与聊天页 | **kohi** | `Features/`、`App/RootView.swift`、`App/SignInView.swift`（界面部分） |
| Supabase 后端 & 端到端加密 | **koki** | `Core/Backend/`、`Core/Crypto/`、`supabase/migrations/`、登录流程 |
| 翻译模块 & 本地缓存 | **zhasi** | `Core/Translation/`、`supabase/functions/translate/`、`Features/Settings/TranslationPlaygroundView.swift` |
| 举报/拉黑、隐私政策、App Store 材料 | **ahi** | `Core/Moderation/`、`Features/Chat/ReportSheetView.swift`、`docs/` |

改别人负责的目录前，先在 PR 里 @ 对方。

## 模块边界

- 界面层只依赖协议：`MessageTranslator`、`MessageCrypto`、`BackendClient`、`AuthService`、`ModerationService`。
- 真实实现统一在 `App/AppEnvironment.swift` 的 `live()` 里替换占位实现。
- 服务器上永远只有密文。任何明文（原文、译文）都不能写进 Supabase 表或日志。
- 语言代码统一用 `LanguageCode.normalize` 之后的 BCP-47（`zh-Hans`、`en`、`ru`、`kk`、`ar`、`es`）。

## 分支与提交

- `main` 受保护，所有改动走 PR，CI 通过后合并。
- 分支命名：`<负责人>/<简述>`，如 `koki/e2e-crypto`、`kohi/chat-ui`。
- 提交信息：`<模块>: <做了什么>`，如 `translation: cache eviction`。

## 新增文案

`Resources/*.lproj/Localizable.strings` 六种语言都要加同一个 key。哈萨克语和阿拉伯语请母语者校对；阿拉伯语界面要在模拟器里切到阿拉伯语检查从右到左布局。

## 本地检查

```bash
xcodegen generate
xcodebuild test -project LingoChat.xcodeproj -scheme LingoChat \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
```
