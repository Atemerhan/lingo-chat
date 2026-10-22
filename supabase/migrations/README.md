# migrations（Owner: koki）

koki 正在单独编写首个 migration，请勿在这里另建表。约定（供其他模块对接）：

- `profiles`：`id`（= auth.users.id）、`display_name`、`preferred_language`（取值 `zh-Hans | en | ru | kk | ar | es`）、`public_key`
- `conversations`：一对一会话，两位成员
- `messages`：**只存密文**（`ciphertext` / `nonce` / 版本号等）和元数据，没有任何明文或译文列
- `blocks`：拉黑关系；RLS 保证被拉黑方无法给拉黑方发消息
- `reports`：举报记录（可含举报人自愿提交的解密原文，见 Core/Moderation）
- 所有表开启 RLS

文件命名：`supabase migration new <name>` 生成的 `YYYYMMDDHHMMSS_<name>.sql`。
