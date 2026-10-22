# supabase/

| 路径 | 负责人 | 说明 |
|---|---|---|
| `migrations/` | koki | 表结构 + RLS（profiles / conversations / messages / blocks / reports），由 koki 单独提交 |
| `functions/translate/` | zhasi | 云端翻译兜底 Edge Function |

## 部署 translate 函数

```bash
supabase link --project-ref <your-project-ref>
supabase secrets set TRANSLATE_API_URL=https://api.openai.com/v1/chat/completions \
                     TRANSLATE_API_KEY=sk-... \
                     TRANSLATE_MODEL=gpt-4o-mini
supabase functions deploy translate        # 默认 verify_jwt = true，只有登录用户能调
```

`TRANSLATE_API_URL` 可以是任何兼容 OpenAI Chat Completions 的接口。模型密钥只存在 Supabase Secrets 里，App 里没有。

本地调试：

```bash
supabase functions serve translate --env-file supabase/functions/.env
curl -X POST http://localhost:54321/functions/v1/translate \
  -H "Authorization: Bearer <anon-or-user-jwt>" -H "Content-Type: application/json" \
  -d '{"text":"Сәлем! Қалың қалай?","source":"kk","target":"zh-Hans"}'
```
