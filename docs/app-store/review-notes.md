# App Store 审核备注 / Review notes

提交到 App Review Information → Notes 时使用下面的英文。中文是给内部对照的。粘贴前替换方括号里的占位符，并确认这一构建里举报、拉黑、删除账号已经接到 Supabase（见文末「内部状态」）。

占位符：`[APP_NAME]`、`[SUPPORT_EMAIL]`、`[CLOUD_TRANSLATION_VENDOR]`、`[REVIEW_ACCOUNT_A]`、`[REVIEW_ACCOUNT_B]`、`[REVIEW_PASSWORD]`。

测试账号需要事先互加好友，分别把偏好语言设成两种不同的语言（建议一个中文、一个 English 或 Русский），这样审核员能看到双向翻译。哈萨克语账号用来看云端翻译。

---

## English（paste this）

Thank you for reviewing [APP_NAME].

### Test accounts

These two accounts are already contacts, so you can open the chat without sending an invite.

- [REVIEW_ACCOUNT_A] / [REVIEW_PASSWORD] — preferred language: 中文
- [REVIEW_ACCOUNT_B] / [REVIEW_PASSWORD] — preferred language: English

Sign in with the Apple ID on the review device, or use the credentials above if a demo login is shown. Send a message from each account. The other phone shows a translation. Long-press a message to read the original.

### End-to-end encryption

Messages are encrypted on device (X25519, HKDF, ChaChaPoly). The server stores ciphertext only and deletes it within 30 days after delivery. The server cannot read ordinary chat text.

### Exception: cloud translation

If Apple's on-device Translation cannot translate a language (Kazakh is the example), the plaintext of that message is sent over HTTPS to our Supabase Edge Function `translate`, then to the LLM vendor [CLOUD_TRANSLATION_VENDOR]. It is used only to return a translation. We instruct the vendor not to retain the text and not to train on it. This is disclosed in the privacy policy and on the privacy nutrition label as Messages / user content processed for app functionality, linked to the user, not used for tracking.

The user can turn this off with the Settings switch labeled **Allow cloud translation** (on by default). While it is off, a language the device cannot translate is not sent to the function or the vendor. The app shows the original text and the translation status is `unavailable`.

### Objectionable content (Guideline 1.2)

- Zero tolerance is in the Terms of Use (EULA). We review reports within 24 hours and ban accounts when that is warranted.
- Before the first chat, the user must accept the Terms of Use (EULA) and the Privacy Policy.
- Report: long-press a message → Report. Choose harassment, sexual content, scam, hate, or other. Because of encryption, the reporter's device submits the decrypted original text. The sheet says so before submit.
- Block: on the chat screen, use the block button in the toolbar and confirm. The block list is Settings → Privacy & Safety → Blocked users, where a person can be unblocked. A blocked person cannot send messages.
- A local filter blocks obvious objectionable text on send and marks it on receive. The user can still report a marked message.
- Delete account: Settings → Delete account. This calls `delete_my_account` and erases the profile and ciphertext. Support: [SUPPORT_EMAIL].

### Age rating

The app is free-form chat between users. The age-rating questionnaire is answered as-is (12+ or 17+). The app is not directed at children under 13.

---

## 中文对照

- 两个测试账号事先互为好友。[REVIEW_ACCOUNT_A] 用中文，[REVIEW_ACCOUNT_B] 用 English。
- 普通消息端到端加密，服务器只有密文，送达后 30 天内删除。
- 云端翻译是例外：设备端不支持的语言（如哈萨克语）会把明文发给 Edge Function `translate`，再发给 [CLOUD_TRANSLATION_VENDOR]，只为返回译文。我们要求对方不保留、不训练。设置里的开关叫「允许云端翻译」，默认打开。关闭后，设备译不了的消息显示原文，状态为 `unavailable`，明文不离开设备。营养标签把这条路径申报为「消息 / 用户内容，用于 App 功能，与身份关联，不用于追踪」。
- 首次聊天前必须同意用户协议和隐私政策。
- 举报：长按消息。原因是骚扰、色情、诈骗、仇恨、其他。设备提交解密原文。
- 拉黑：聊天页工具栏的手势图标；设置 → 隐私与安全 → 黑名单。解除拉黑在黑名单里。
- 删除账号在设置中，调用 `delete_my_account`。客服：[SUPPORT_EMAIL]。
- 零容忍不当内容，举报 24 小时内处理，必要时封禁账号。

---

## 内部状态（不要贴给审核员）

- 举报 / 拉黑的策略在 `Core/Moderation`。`BackendClient` 尚未提供 `insertReport`、`insertBlock`、`deleteBlock`、`listBlocks` 时，界面会提示尚未连上服务器。koki 的方法合并后，按 `Core/Moderation/README.md` 接到 `AppEnvironment.live()`，再把本节删掉。
- 删除账号在 kohi 的设置页，调用 `BackendClient.deleteAccount()`（RPC `delete_my_account`）。该方法合并前按钮会失败。
- `[SUPPORT_EMAIL]`、`[APP_NAME]`、`[CLOUD_TRANSLATION_VENDOR]` 都还没定。应用内链接仍是 `https://example.com/privacy` 和 `https://example.com/terms`。
- 云端翻译的用户可见开关是设置里的「允许云端翻译」（英文 Allow cloud translation），默认开。稳定存储键是 `allowCloudTranslation`（zhasi）。关闭后，设备端不支持的语言返回原文，`TranslationEngine` 为 `unavailable`。最低系统是 iOS 18.0。
