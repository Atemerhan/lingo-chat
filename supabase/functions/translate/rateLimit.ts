// Per-user translation quotas. Keys are the authenticated user id (JWT `sub`),
// never the message text.

export const DEFAULT_PER_MINUTE = 30;
export const DEFAULT_PER_DAY = 300;

const USER_ID = /^[A-Za-z0-9._:-]{1,128}$/;

export interface RateLimitStore {
  /** Increment `key` and return the new count. `ttlSeconds` applies when the key is created. */
  increment(key: string, ttlSeconds: number): Promise<number>;
}

export class MemoryRateLimitStore implements RateLimitStore {
  private buckets = new Map<string, { count: number; expiresAt: number }>();
  private readonly now: () => number;

  constructor(now: () => number = () => Date.now()) {
    this.now = now;
  }

  async increment(key: string, ttlSeconds: number): Promise<number> {
    const now = this.now();
    for (const [existingKey, bucket] of this.buckets) {
      if (bucket.expiresAt <= now) this.buckets.delete(existingKey);
    }
    const existing = this.buckets.get(key);
    if (!existing) {
      this.buckets.set(key, { count: 1, expiresAt: now + ttlSeconds * 1000 });
      return 1;
    }
    existing.count += 1;
    return existing.count;
  }
}

export class UpstashRateLimitStore implements RateLimitStore {
  private readonly baseUrl: string;
  private readonly token: string;
  private readonly fetchImpl: typeof fetch;

  constructor(baseUrl: string, token: string, fetchImpl: typeof fetch) {
    this.baseUrl = baseUrl;
    this.token = token;
    this.fetchImpl = fetchImpl;
  }

  async increment(key: string, ttlSeconds: number): Promise<number> {
    const endpoint = `${this.baseUrl.replace(/\/$/, "")}/pipeline`;
    const response = await this.fetchImpl(endpoint, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${this.token}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify([
        ["INCR", key],
        ["EXPIRE", key, String(ttlSeconds), "NX"],
      ]),
    });
    if (!response.ok) throw new Error(`upstash_${response.status}`);
    const body = await response.json();
    const count = body?.[0]?.result;
    if (typeof count !== "number" || !Number.isFinite(count)) {
      throw new Error("upstash_bad_response");
    }
    return count;
  }
}

export interface RateLimitDecision {
  allowed: boolean;
  limit?: "minute" | "day";
  retryAfterSeconds: number;
}

export async function consumeTranslationQuota(
  store: RateLimitStore,
  userId: string,
  now: number,
  limits: { perMinute: number; perDay: number },
): Promise<RateLimitDecision> {
  const minuteBucket = Math.floor(now / 60_000);
  const dayBucket = Math.floor(now / 86_400_000);
  const minuteCount = await store.increment(`translate:${userId}:m:${minuteBucket}`, 120);
  const dayCount = await store.increment(`translate:${userId}:d:${dayBucket}`, 172_800);
  if (minuteCount > limits.perMinute) {
    const resetAt = (minuteBucket + 1) * 60_000;
    return {
      allowed: false,
      limit: "minute",
      retryAfterSeconds: Math.max(1, Math.ceil((resetAt - now) / 1000)),
    };
  }
  if (dayCount > limits.perDay) {
    const resetAt = (dayBucket + 1) * 86_400_000;
    return {
      allowed: false,
      limit: "day",
      retryAfterSeconds: Math.max(1, Math.ceil((resetAt - now) / 1000)),
    };
  }
  return { allowed: true, retryAfterSeconds: 0 };
}

export function userIdFromAuthorizationHeader(header: string | null): string | null {
  if (!header) return null;
  const match = /^Bearer\s+(\S+)$/i.exec(header.trim());
  if (!match) return null;
  const parts = match[1].split(".");
  if (parts.length < 2) return null;
  try {
    const payload = JSON.parse(decodeBase64Url(parts[1])) as { sub?: unknown; role?: unknown };
    if (payload.role === "anon" || payload.role === "service_role") return null;
    if (typeof payload.sub !== "string") return null;
    const sub = payload.sub.trim();
    if (!USER_ID.test(sub)) return null;
    return sub;
  } catch {
    return null;
  }
}

export function readPositiveInt(raw: string | undefined, fallback: number): number {
  if (raw == null || raw.trim() === "") return fallback;
  const value = Number(raw);
  if (!Number.isInteger(value) || value <= 0) return fallback;
  return value;
}

function decodeBase64Url(segment: string): string {
  const padded = segment.replace(/-/g, "+").replace(/_/g, "/") +
    "=".repeat((4 - (segment.length % 4)) % 4);
  const binary = atob(padded);
  const bytes = Uint8Array.from(binary, (char) => char.charCodeAt(0));
  return new TextDecoder().decode(bytes);
}
