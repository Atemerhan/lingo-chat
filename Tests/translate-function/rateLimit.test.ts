import assert from "node:assert/strict";
import test from "node:test";
import { handleTranslate } from "../../supabase/functions/translate/handler.ts";
import {
  DEFAULT_PER_DAY,
  DEFAULT_PER_MINUTE,
  MemoryRateLimitStore,
  UpstashRateLimitStore,
  consumeTranslationQuota,
  userIdFromAuthorizationHeader,
} from "../../supabase/functions/translate/rateLimit.ts";

const NOW = Date.UTC(2026, 9, 22, 12, 0, 30);

function b64url(value: unknown): string {
  const bytes = new TextEncoder().encode(JSON.stringify(value));
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

function userToken(payload: Record<string, unknown>): string {
  return `${b64url({ alg: "none", typ: "JWT" })}.${b64url(payload)}.sig`;
}

function modelResponse(translatedText = "hola"): Response {
  return new Response(JSON.stringify({
    choices: [{
      message: {
        content: JSON.stringify({ translatedText, detectedSourceLanguage: "en" }),
      },
    }],
  }), { status: 200, headers: { "Content-Type": "application/json" } });
}

function runtime(options: {
  perMinute?: number;
  perDay?: number;
  now?: number;
  fetch?: typeof fetch;
  upstash?: boolean;
  store?: MemoryRateLimitStore;
}) {
  const store = options.store ?? new MemoryRateLimitStore(() => options.now ?? NOW);
  const fetchImpl = options.fetch ?? (async () => modelResponse());
  return {
    store,
    now: () => options.now ?? NOW,
    fetch: fetchImpl,
    env: (key: string) => {
      if (key === "TRANSLATE_API_URL") return "https://api.example.test/v1/chat/completions";
      if (key === "TRANSLATE_API_KEY") return "secret";
      if (key === "TRANSLATE_MODEL") return "test-model";
      if (key === "TRANSLATE_RATE_LIMIT_PER_MINUTE") return String(options.perMinute ?? 30);
      if (key === "TRANSLATE_RATE_LIMIT_PER_DAY") return String(options.perDay ?? 300);
      if (options.upstash && key === "UPSTASH_REDIS_REST_URL") return "https://upstash.example";
      if (options.upstash && key === "UPSTASH_REDIS_REST_TOKEN") return "token";
      return undefined;
    },
  };
}

function request(authorization: string | null, body: unknown = { text: "hello", source: "en", target: "es" }): Request {
  const headers = new Headers({ "content-type": "application/json" });
  if (authorization) headers.set("authorization", authorization);
  return new Request("https://project.example/functions/v1/translate", {
    method: "POST",
    headers,
    body: JSON.stringify(body),
  });
}

function bearer(userId: string): string {
  return `Bearer ${userToken({ sub: userId, role: "authenticated" })}`;
}

test("defaults are per-minute and per-day caps", () => {
  assert.equal(DEFAULT_PER_MINUTE, 30);
  assert.equal(DEFAULT_PER_DAY, 300);
});

test("user id comes from the authenticated subject", () => {
  assert.equal(userIdFromAuthorizationHeader(bearer("user-1")), "user-1");
  assert.equal(
    userIdFromAuthorizationHeader(`Bearer ${userToken({ sub: "user-1", role: "anon" })}`),
    null,
  );
  assert.equal(
    userIdFromAuthorizationHeader(`Bearer ${userToken({ role: "service_role" })}`),
    null,
  );
  assert.equal(userIdFromAuthorizationHeader(null), null);
  assert.equal(userIdFromAuthorizationHeader("Bearer not-a-jwt"), null);
});

test("minute cap is per user and the next window resets it", async () => {
  const store = new MemoryRateLimitStore(() => NOW);
  const limits = { perMinute: 2, perDay: 10 };
  assert.equal((await consumeTranslationQuota(store, "user-a", NOW, limits)).allowed, true);
  assert.equal((await consumeTranslationQuota(store, "user-a", NOW, limits)).allowed, true);
  const blocked = await consumeTranslationQuota(store, "user-a", NOW, limits);
  assert.equal(blocked.allowed, false);
  assert.equal(blocked.limit, "minute");
  assert.ok(blocked.retryAfterSeconds >= 1);
  assert.equal((await consumeTranslationQuota(store, "user-b", NOW, limits)).allowed, true);
  const nextMinute = NOW + 60_000;
  assert.equal((await consumeTranslationQuota(store, "user-a", nextMinute, limits)).allowed, true);
});

test("day cap survives a new minute", async () => {
  const store = new MemoryRateLimitStore(() => NOW);
  const limits = { perMinute: 10, perDay: 2 };
  assert.equal((await consumeTranslationQuota(store, "user-a", NOW, limits)).allowed, true);
  assert.equal((await consumeTranslationQuota(store, "user-a", NOW + 60_000, limits)).allowed, true);
  const blocked = await consumeTranslationQuota(store, "user-a", NOW + 120_000, limits);
  assert.equal(blocked.allowed, false);
  assert.equal(blocked.limit, "day");
});

test("handler returns 429 and does not call the model", async () => {
  let calls = 0;
  const rt = runtime({
    perMinute: 1,
    fetch: async () => {
      calls += 1;
      return modelResponse();
    },
  });
  const first = await handleTranslate(request(bearer("user-1")), rt);
  assert.equal(first.status, 200);
  assert.equal(calls, 1);
  const second = await handleTranslate(request(bearer("user-1"), { text: "second", target: "es" }), rt);
  assert.equal(second.status, 429);
  assert.match(second.headers.get("Retry-After") ?? "", /^[1-9]\d*$/);
  const body = await second.json();
  assert.equal(body.error, "rate_limited");
  assert.equal(body.limit, "minute");
  assert.equal(calls, 1);
  const other = await handleTranslate(request(bearer("user-2")), rt);
  assert.equal(other.status, 200);
  assert.equal(calls, 2);
});

test("missing user id is 401 and does not spend quota or call the model", async () => {
  let calls = 0;
  const rt = runtime({
    perMinute: 1,
    fetch: async () => {
      calls += 1;
      return modelResponse();
    },
  });
  const anon = await handleTranslate(
    request(`Bearer ${userToken({ role: "anon" })}`),
    rt,
  );
  assert.equal(anon.status, 401);
  const ok = await handleTranslate(request(bearer("user-1")), rt);
  assert.equal(ok.status, 200);
  assert.equal(calls, 1);
});

test("invalid body does not consume the quota", async () => {
  const rt = runtime({ perMinute: 1 });
  const invalid = await handleTranslate(request(bearer("user-1"), { text: "", target: "es" }), rt);
  assert.equal(invalid.status, 400);
  const ok = await handleTranslate(request(bearer("user-1")), rt);
  assert.equal(ok.status, 200);
});

test("upstash failure falls back to the in-memory store", async () => {
  let modelCalls = 0;
  const rt = runtime({
    perMinute: 1,
    upstash: true,
    fetch: async (input) => {
      const url = String(input);
      if (url.includes("upstash.example")) return new Response("down", { status: 503 });
      modelCalls += 1;
      return modelResponse();
    },
  });
  const ok = await handleTranslate(request(bearer("user-1")), rt);
  assert.equal(ok.status, 200);
  const blocked = await handleTranslate(request(bearer("user-1"), { text: "again", target: "es" }), rt);
  assert.equal(blocked.status, 429);
  assert.equal(modelCalls, 1);
});

test("upstash store reads the incremented count", async () => {
  const store = new UpstashRateLimitStore("https://upstash.example/", "token", async () =>
    new Response(JSON.stringify([{ result: 4 }, { result: 1 }]), { status: 200 }));
  assert.equal(await store.increment("translate:user-1:m:1", 120), 4);
});
