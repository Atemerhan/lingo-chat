# Moderation（ahi）

举报、拉黑、本地不当内容过滤、首次同意用户协议 / 隐私政策。服务器仍然只转发普通消息的密文。唯一会离开设备的消息正文是：举报证据，以及用户没有关闭的云端翻译（见 `docs/privacy-policy.md`）。

## 给 koki：`BackendClient` 还没合并时的对接约定

本模块**不**改 `Core/Backend/`。低级读写由你加到 `BackendClient`，策略留在 `ModerationCoordinator`。

请让 `BackendClient` 提供下面四个方法（名字和参数保持一致，就可以在 `AppEnvironment.live()` 里直接适配）：

```swift
func insertReport(_ draft: ReportDraft) async throws
func insertBlock(blockedId: String) async throws
func deleteBlock(blockedId: String) async throws
func listBlocks() async throws -> [BlockRow]
```

类型定义在 `ModerationTables.swift`。

| 方法 | 表 | 行为 |
|---|---|---|
| `insertReport` | `public.reports` | 插入一行。编码字段只有 `reporter_id`（可空，空则用 `auth.uid()`）、`reported_id`、`message_id`（可空）、`reason`、`plaintext_evidence`（可空）。 |
| `insertBlock` | `public.blocks` | 插入 `(blocker_id = auth.uid(), blocked_id)`。主键冲突请当成成功。 |
| `deleteBlock` | `public.blocks` | 删除当前用户的那一行。行已经不存在也要成功。 |
| `listBlocks` | `public.blocks` | 只返回 `blocker_id = auth.uid()` 的行。RLS 应做同样限制。 |

`plaintext_evidence` 是举报人设备上**解密后的原文**，不要再包一层。举报页可以不附原文（`messagePlaintext == nil`），这时这一列为空。`ReportDraft.details` 是举报页的可选说明，**当前表没有这一列**，`Encodable` 会故意丢掉它。如果要落库，请加可空列，不要写进 `messages`。

`reason` 取值：`harassment`、`sexualContent`、`scam`、`hate`、`other`。

举报表按你的草稿是只插入、客户端不能 `SELECT`。这里没有 `listReports`。

删除账号：kohi 的设置页调用 `AppEnvironment.deleteAccount()`，再转到 `BackendClient.deleteAccount()`。请实现这个方法，内部调用 RPC `public.delete_my_account()`，清钥匙串并登出。不要把删除策略写进 `Core/Moderation`。

拉黑后对方不能发消息（你的 RLS）。在线状态本客户端还没有；一旦有 presence，被拉黑的一方不能看到对方在线。

在你的方法合并之前，`live()` 使用 `UnavailableModerationTables`，举报 / 拉黑会抛 `ModerationError.tablesUnavailable`。

## 给 kohi

界面调用保持你 PR 里的形状，本模块不再改聊天页和设置页：

```swift
try await env.moderation.report(ReportRequest(
    reportedUserId: reportedUserId,
    messageId: messageId,
    reason: reason,
    messagePlaintext: includeMessage ? messagePlaintext : nil,
    details: details.isEmpty ? nil : details
))
try await env.moderation.block(userId: userId)
try await env.moderation.unblock(userId: userId)
let blocked = try await env.moderation.blockedUserIds() // Set<String>
```

- `ReportReason` 现为 `harassment`、`sexualContent`、`scam`、`hate`、`other`。请用本分支的 `ReportSheetView`（默认 `.harassment`）。骨架里的 `.spam` 已去掉。
- 拉黑确认对话框留在你的聊天页。设置里的黑名单占位换成 `NavigationLink { BlockedUsersView() }`，不要再做第二个拉黑按钮。
- 语言选择页之后、进入聊天前，用 `LegalConsentGate(consent: env.legalConsent)` 包住 `TabView`。版本号是 `LegalDocuments.version`。
- 本地不当内容过滤在 `env.contentFilter.evaluate(_:direction:)`。发出去的命中 `.block` 就不要加密发送；收到的命中 `.flag` 可以标出来，命中 `.block` 就不要插入气泡。这次没有改 `ChatViewModel`，避免和你的发送/翻译状态冲突。
- 会话列表继续用 `blockedUserIds()`。`Blocklist.visibleConversations` 是同一条规则的纯函数。名单接口失败时不要把收件箱清空。
