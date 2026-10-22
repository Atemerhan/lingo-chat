# App Store 商店文案 / Listing copy

占位符：`[APP_NAME]`、`[SUPPORT_EMAIL]`、`[CLOUD_TRANSLATION_VENDOR]`。名称未定，提交时再填入 App Store Connect 的名称字段。副标题和关键词按下面的成稿使用。

年龄分级：应用包含用户之间的自由文字聊天。问卷如实填写，结果会落在 **12+ 或 17+**。不要为了过审改答案。

## 名称 / Name

`[APP_NAME]`（未定）

## 副标题 / Subtitle（最多 30 个字符）

中文（10 个字符）：

> 说你的语言，聊全世界

English（22 characters）：

> Chat in your own language

## 描述 / Description

### 中文

用你自己的语言聊天，对方看到的是他的语言。

- 双方各自设置偏好语言，收发消息自动互译
- 长按任意消息查看原文，误译也有退路
- 端到端加密，服务器看不到你们的普通聊天内容
- 常用语言在手机上离线翻译，快速又私密
- 手机译不了的语言（例如哈萨克语）才会把这一条文字发给云端翻译。设置里的「允许云端翻译」默认打开，关掉后这些消息显示原文
- 首批支持中文、English、Русский、Қазақша、العربية、Español

客服：[SUPPORT_EMAIL]

### English

Chat in your language. The other person reads theirs.

- Each of you sets a preferred language. Messages are translated automatically.
- Long-press any message to read the original if a translation is wrong.
- End-to-end encrypted. The server cannot read your ordinary chats.
- Common languages are translated on your phone, offline.
- Only a language your phone cannot translate (for example Kazakh) sends that one message to cloud translation. The Settings switch Allow cloud translation is on by default; turning it off shows the original text.
- First languages: 中文, English, Русский, Қазақша, العربية, Español.

Support: [SUPPORT_EMAIL]

描述里点到云端翻译，避免和隐私政策矛盾。完整的例外说明在 `docs/privacy-policy.md`，不要把服务商占位符写进对外描述，除非已经替换成正式名称。

## 关键词 / Keywords

Apple 的关键词字段上限是 **100 个字符**，用英文逗号分隔，不要空格。中文和英文各备一条，按实际上架语言选一条粘贴，不要两条拼在一起。

### 中文（39 个字符）

```
翻译,聊天,实时翻译,外语,跨语言,哈萨克语,俄语,阿拉伯语,西班牙语,翻译器
```

### English（63 characters）

```
translate,chat,language,kazakh,russian,arabic,spanish,encrypted
```

## 宣传文本 / Promotional text（可选，170 字符内）

中文：一对一聊天，各自看各自的语言。端到端加密；哈萨克语等走云端翻译，可在设置中关闭。

English: One-to-one chat, each person in their own language. End-to-end encrypted, with optional cloud translation you can turn off.

## 支持 URL / 营销 URL

托管隐私政策后再填。在此之前不要填 `example.com`。支持 URL 应能找到 `[SUPPORT_EMAIL]`。

## 版权与加密问卷

出口合规：应用使用标准的 X25519、HKDF、ChaChaPoly 和 HTTPS。在 App Store Connect 的加密问卷里按「仅使用豁免加密」如实回答，并据此决定 `ITSAppUsesNonExemptEncryption`。本仓库尚未写入该键。
