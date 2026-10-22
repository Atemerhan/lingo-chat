// Owner: zhasi — 云端翻译兜底（Apple 端侧不支持的语言，如哈萨克语）。
//
// 请求（App 的 CloudTranslator 发送）：
//   POST /functions/v1/translate
//   Authorization: Bearer <用户 JWT>   apikey: <anon key>
//   { "text": "...", "source": "kk" | null, "target": "zh-Hans" }
// 响应：
//   { "translatedText": "...", "detectedSourceLanguage": "kk" }
//
// 限流：按已登录用户的 JWT `sub` 计数（不是按 IP，也不读取正文）。
//   默认每分钟 30 次、每 UTC 日 300 次。可用环境变量覆盖：
//   TRANSLATE_RATE_LIMIT_PER_MINUTE、TRANSLATE_RATE_LIMIT_PER_DAY。
//   超出返回 429 { error: "rate_limited", limit: "minute"|"day", retryAfterSeconds }。
//   没有用户 id（anon / service_role / 缺失）返回 401。
//   计数默认存在本 isolate 内存里。配置了 UPSTASH_REDIS_REST_URL 和
//   UPSTASH_REDIS_REST_TOKEN 时改为 Upstash，多个 isolate 共用同一配额。
//
// 隐私：正文只在内存里转发给模型，绝不记录日志或落库。
// TODO(zhasi): 评估模型服务商的数据保留政策，写进隐私说明（ahi）。

import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { handleTranslate } from "./handler.ts";
import { MemoryRateLimitStore } from "./rateLimit.ts";

const store = new MemoryRateLimitStore();

Deno.serve((req) =>
  handleTranslate(req, {
    env: (key) => Deno.env.get(key),
    store,
    now: () => Date.now(),
    fetch: globalThis.fetch.bind(globalThis),
  })
);
