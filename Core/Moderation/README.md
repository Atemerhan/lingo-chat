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

`plaintext_evidence` 是举报人设备上**解密后的原文**，不要再包一层。`ReportDraft.details` 是举报页的可选说明，**当前表没有这一列**，`Encodable` 会故意丢掉它。如果要落库，请加可空列，不要写进 `messages`。

`reason` 取值：`harassment`、`sexualContent`、`scam`、`hate`、`other`。

举报表按你的草稿是只插入、客户端不能 `SELECT`。这里没有 `listReports`。

删除账号：请在 `AuthService` 上加 `deleteAccount()`，内部调用 RPC `public.delete_my_account()`，然后清钥匙串并登出。设置页现在走 `AccountDeletionClient`；方法落地后，把 `AppEnvironment.live()` 里的 `UnavailableAccountDeletionClient` 换成对 `AuthService.deleteAccount()` 的转发。

拉黑后对方不能发消息（你的 RLS）。在线状态本客户端还没有；一旦有 presence，被拉黑的一方不能看到对方在线。

在你的方法合并之前，`live()` 使用 `UnavailableModerationTables`，举报 / 拉黑会抛 `ModerationError.tablesUnavailable`。

## 给 kohi

- 首次进入聊天前用 `LegalConsentGate(consent: env.legalConsent)`。同意状态在 `LegalConsentStore`，版本号 `LegalDocuments.version`。
- 聊天页拉黑：`BlockUserButton(userId:)`。个人资料页用同一个按钮即可。
- 黑名单：`BlockedUsersView()`，设置里已经链过去。
- 发送 / 接收要调用 `ObjectionableContentFiltering.evaluate`。`ChatViewModel.send` 和 `receive` 里已接上；如果重写发送路径，请保留这两处调用。命中时发出去的消息会被拦住，收到的消息会标 `isObjectionable`。
- 会话列表用 `Blocklist.visibleConversations` 滤掉已拉黑的人。名单接口失败时列表照常显示（避免后端未接通时收件箱是空的），本地过滤仍然生效。
