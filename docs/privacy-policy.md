# [APP_NAME] 隐私政策 / Privacy Policy

最后更新：2026 年 10 月　·　Last updated: October 2026　·　文档版本 `2026-10`

尚未决定、提交前必须替换的占位符：

| 占位符 | 含义 |
|---|---|
| `[APP_NAME]` | 应用名称 |
| `[SUPPORT_EMAIL]` | 客服邮箱（App 内 `LegalLinks.supportEmail` 与本文件使用同一地址） |
| `[CLOUD_TRANSLATION_VENDOR]` | 云端翻译所用的大模型服务商 |

应用内的隐私政策与用户协议链接目前是占位地址 `https://example.com/privacy` 与 `https://example.com/terms`。托管之后，把正式 URL 同时写进 `LegalLinks` 和 App Store Connect。

---

## 中文

本政策说明 [APP_NAME] 如何处理你的信息。一对一聊天默认是端到端加密。下面第 4 节是**明确的例外**：当你使用云端翻译时，那一条消息的明文会离开设备。

### 1. 我们收集的信息

- **账号。** 使用「通过 Apple 登录」。我们获得 Apple 提供的用户标识，以及你选择提供的姓名。若之后开启邮箱权限，邮箱可以是你隐藏后的中转地址。当前版本的登录请求只索取姓名，不索取邮箱。
- **资料。** 昵称（显示名）和偏好语言（`zh-Hans`、`en`、`ru`、`kk`、`ar`、`es`）。若你以后设置头像，我们会保存它以便展示给聊天对象。
- **加密公钥。** 设备上的 X25519 公钥，用于和对方协商密钥。私钥只在你的设备钥匙串里。
- **推送令牌。** 只有在你开启通知后，我们才保存设备推送令牌，用来提醒你有新消息。

我们不读取通讯录。

### 2. 消息与端到端加密

普通聊天消息在你的设备上用 X25519 密钥协商、HKDF 和 ChaChaPoly 加密后再发送。[APP_NAME] 的服务器（Supabase）只转发和暂存**密文**和必要的元数据（会话、发送者、时间）。服务器不能读取这些消息的内容，也不能读取译文。

译文缓存在你自己的设备上。退出登录时，本机译文缓存会被清除。

**密文在送达后 30 天内从服务器删除。**

### 3. 设备端翻译

Apple 翻译框架支持、并且语言包已在手机上就绪的语言，在你的设备上离线翻译。这段文字不离开设备。

### 4. 端到端加密的明确例外：云端翻译

这不是端到端加密。

苹果设备端翻译**不支持**的语言（例如哈萨克语），或者当时走不到设备端翻译时，这条消息的**明文**会离开你的手机：

1. 你的设备通过加密连接（HTTPS）把待翻译文字发给我们的 Supabase Edge Function `translate`；
2. 该函数再把同一段文字发给第三方大模型服务商 **[CLOUD_TRANSLATION_VENDOR]**（服务商尚未确定）。

这段文字只用于生成译文并返回给你。我们的函数不把正文写入日志或数据库。我们要求 **[CLOUD_TRANSLATION_VENDOR]** 不保留这段文字，也不把它用于训练模型。服务商名称和其保留政策确定后，会写进本政策并替换上面的占位符。

**你可以关闭云端翻译。** 设置里的开关叫「允许云端翻译」，默认打开。关掉之后，手机自己译不了的语言不会再把明文发给翻译函数或 **[CLOUD_TRANSLATION_VENDOR]**。这些消息仍显示原文，翻译状态为 `unavailable`。设备端能够翻译的语言不受这个开关影响，文字继续留在手机上。

云端翻译使用的是你的登录身份去调用函数，因此这段处理与你的账号相关联。它不用于追踪，也不用于广告。

### 5. 举报

你举报一条消息时，因为服务器看不到密文的内容，**你的设备会把这条消息解密后的原文**提交到 `reports.plaintext_evidence`，并附上原因（骚扰、色情内容、诈骗、仇恨、其他）。举报页会事先说明这一点。原文只用于处理这次举报。补充说明在当前表结构里还没有单独的列。

### 6. 拉黑

你可以在聊天页和设置里的黑名单中拉黑对方。拉黑后，对方不能再给你发消息。在线状态一旦上线，服务器会按拉黑记录把你的在线状态对对方隐藏。

### 7. 我们不做的事

我们不出售个人数据，不投放广告追踪，不把聊天内容用于广告，不读取通讯录。

### 8. 保留与删除

- 已送达消息的密文：送达后 **30 天**内从服务器删除。
- 删除账号：在设置中选择「删除账号」。服务器按 `delete_my_account` 删除你的资料、拉黑、举报和密文。相关数据在 **30 天**内彻底清除（含备份中的副本）。
- 举报材料：只保留到这次举报处理完毕；账号封禁需要留存处理结论时，可以不保留消息原文。

### 9. 儿童

[APP_NAME] 不面向 13 岁以下儿童。请勿让儿童使用。

### 10. 联系我们

[SUPPORT_EMAIL]

---

## English

This policy describes how [APP_NAME] handles information. One-to-one chats are end-to-end encrypted by default. Section 4 is an **explicit exception**: if you use cloud translation, the plaintext of that message leaves your device.

### 1. Information we collect

- **Account.** Sign in with Apple. We receive the user identifier Apple provides and the name you choose to share. If an email scope is enabled later, the address may be a private-relay address. The current sign-in request asks for your name only, not your email.
- **Profile.** Display name and preferred language (`zh-Hans`, `en`, `ru`, `kk`, `ar`, `es`). If you later set an avatar, we store it to show to people you chat with.
- **Public key.** The X25519 public key from your device, used to agree on a message key. The private key stays in your device keychain.
- **Push token.** Only if you turn notifications on. We store the device token to tell you a message arrived.

We do not read your contacts.

### 2. Messages and end-to-end encryption

Ordinary chat messages are encrypted on your device with X25519 key agreement, HKDF, and ChaChaPoly before they are sent. The [APP_NAME] server (Supabase) only relays and temporarily stores **ciphertext** plus the metadata needed to deliver it (conversation, sender, time). The server cannot read message contents or translations.

Translations are cached on your device. That cache is deleted when you sign out.

**Ciphertext is deleted from the server within 30 days after delivery.**

### 3. On-device translation

When Apple's Translation framework supports the language pair and the language pack is on your phone, translation happens on your device. That text does not leave the device.

### 4. Explicit exception to end-to-end encryption: cloud translation

This path is not end-to-end encrypted.

For languages Apple's on-device Translation does not support (Kazakh is one example), or when on-device translation cannot run, the **plaintext** of that message leaves your phone:

1. Your device sends the text over an encrypted connection (HTTPS) to our Supabase Edge Function `translate`.
2. That function forwards the same text to the third-party LLM vendor **[CLOUD_TRANSLATION_VENDOR]** (the vendor is not chosen yet).

The text is used only to produce a translation and return it to you. Our function does not write the message body to logs or to a database. We instruct **[CLOUD_TRANSLATION_VENDOR]** not to retain the text and not to use it to train models. When the vendor and its retention terms are decided, this policy will name them in place of the placeholder.

**You can turn cloud translation off.** The Settings switch is labeled **Allow cloud translation** and is on by default. While it is off, languages your phone cannot translate on device are not sent to the translation function or to **[CLOUD_TRANSLATION_VENDOR]**. Those messages stay on the device as the original text, with translation status `unavailable`. Languages the phone can translate on device are unchanged and never leave the device.

The translation function is called with your signed-in session, so this processing is linked to your account. It is not used for tracking and not used for advertising.

### 5. Reports

If you report a message, the server cannot read the ciphertext, so **your device submits the decrypted original text** in `reports.plaintext_evidence`, with a reason (harassment, sexual content, scam, hate, or other). The report sheet tells you this before you submit. The text is used only to handle that report. Optional notes do not have their own column in the current table.

### 6. Blocks

You can block someone from the chat screen and from the block list in Settings. A blocked person cannot message you. When online status exists, the server hides yours from people you have blocked.

### 7. What we do not do

We do not sell personal data, we do not use advertising trackers, we do not use chats for ads, and we do not read your contacts.

### 8. Retention and deletion

- Ciphertext of a delivered message is deleted from the server within **30 days after delivery**.
- Delete account: Settings → Delete account. The server runs `delete_my_account` and removes your profile, blocks, reports, and ciphertext. Related data, including copies in backups, is fully erased within **30 days**.
- Report material is kept only until that report is closed. If a ban must be recorded, we can keep the decision without keeping the message text.

### 9. Children

[APP_NAME] is not directed at children under 13. Do not let a child use it.

### 10. Contact

[SUPPORT_EMAIL]
