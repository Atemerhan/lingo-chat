# migrations（Owner: koki）

用 `supabase migration new <name>` 或按同样格式手写 `YYYYMMDDHHMMSS_<name>.sql`。已经提交的文件：

| 文件 | 作用 |
|---|---|
| `20261022190000_init.sql` | profiles / conversations / messages / blocks / reports、RLS、Realtime |
| `20261022190100_delete_account.sql` | `delete_my_account()`，删掉 `auth.users` 后级联清除该用户的数据 |
| `20261022190200_message_retention.sql` | `pg_cron` 每天调用 `purge_expired_messages()` |

## 表

- `profiles`：`id`（= `auth.users.id`）、`display_name`、`preferred_language`（`zh-Hans | en | ru | kk | ar | es`）、`public_key`（base64 的 32 字节 X25519 公钥）。
- `conversations`：一对一。`user_a < user_b`，`(user_a, user_b)` 唯一。
- `messages`：只有密文。`version`、`ciphertext`（ChaChaPoly 密文 ‖ tag 的 base64）、`nonce`（12 字节 nonce 的 base64）、发送者和时间。没有明文、没有译文、没有 `source_lang`（语言提示在加密信封里）。
- `blocks`：拉黑。RLS 只让拉黑方读写自己的行；`is_blocked_between` 让被拉黑的那一对不能再发消息。
- `reports`：举报。可含举报人自愿提交的 `plaintext_evidence`。RLS 只有 insert（`reporter_id = auth.uid()`）。`authenticated` 另有 select/delete 授权，但没有对应策略，所以登录用户查不到、也删不掉举报；审核用 service role。
- `conversation_last_message`：`security_invoker` 视图，给会话列表取每条会话的最后消息时间。底层仍走 `messages` 的 RLS。

所有表都开了 RLS。`messages` 加进了 `supabase_realtime`。

`functions/translate` 不读这些表。它接受的 BCP-47 代码已经覆盖 `preferred_language` 的取值，函数本身不用改。

## 保留期

`purge_expired_messages()` 里的 `message_retention_days` 是唯一的天数常量，当前 **30**（`PENDING_OWNER_CONFIRMATION`）。改天数就改这个常量并替换函数。cron 任务名是 `purge-expired-messages`，每天 03:15 UTC 跑一次。
