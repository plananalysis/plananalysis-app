export interface Env {
  DB: D1Database;
  /** Set to "true" once all active clients send an Authorization: Bearer token. */
  REQUIRE_UPLOAD_TOKEN?: string;
}

type Provider = "claude" | "codex" | "cursor";
type WindowKind = "5h" | "30d";

type ValidatedEntry = {
  id: string;
  planId: string;
  provider: Provider;
  displayName: string;
  window: WindowKind;
  inputTokens: number;
  outputTokens: number;
  cacheReadTokens: number;
  cacheCreateTokens: number;
  equivUsd: number;
  priceTableVersion: string;
  appVersion: string;
  capturedAt: string;
};

const SITE = "https://plananalysis.ai";
const ALLOWED_ORIGINS = new Set([
  "https://plananalysis.ai",
  "https://www.plananalysis.ai",
]);
const LOCAL_ORIGIN_RE = /^http:\/\/(localhost|127\.0\.0\.1)(:\d{1,5})?$/;

const NAME_RE = /^[\p{L}\p{N} ._-]{1,40}$/u;
const VERSION_RE = /^[a-zA-Z0-9._-]{0,32}$/;

const MAX_BODY_BYTES = 16_384;
const MAX_ENTRIES = 8;
const MAX_TOKENS = 1e15;
const MAX_EQUIV_USD_30D = 100_000;
const MAX_EQUIV_USD_5H = 10_000;
const MAX_FUTURE_SKEW_MS = 5 * 60 * 1000;
const MAX_PAST_AGE_MS = 400 * 24 * 60 * 60 * 1000;
const DEFAULT_LIMIT = 50;
const MAX_LIMIT = 100;
const MAX_OFFSET = 10_000;

const ALLOWED_WINDOWS = new Set<string>(["30d", "5h"]);

const PLAN_PROVIDER = new Map<string, Provider>([
  // Claude plans
  ["claude-pro", "claude"],
  ["claude-max5", "claude"],
  ["claude-max20", "claude"],
  ["claude-team-standard", "claude"],
  ["claude-team-premium", "claude"],
  ["claude-enterprise", "claude"],
  // ChatGPT / Codex plans (including legacy gpt-pro-5x/20x aliases)
  ["gpt-go", "codex"],
  ["gpt-plus", "codex"],
  ["gpt-pro-100", "codex"],
  ["gpt-pro-200", "codex"],
  ["gpt-pro-500", "codex"],
  ["gpt-pro-5x", "codex"],
  ["gpt-pro-20x", "codex"],
  ["gpt-business-standard", "codex"],
  ["gpt-business-premium", "codex"],
  ["gpt-enterprise", "codex"],
  // Cursor plans (including legacy pro / proplus)
  ["cursor-plus", "cursor"],
  ["cursor-premium", "cursor"],
  ["cursor-super", "cursor"],
  ["cursor-ultra", "cursor"],
  ["cursor-teams", "cursor"],
  ["cursor-enterprise", "cursor"],
  ["cursor-pro", "cursor"],
  ["cursor-proplus", "cursor"],
]);

const GET_CACHE_CONTROL = "public, max-age=60, stale-while-revalidate=300";

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    if (request.method === "OPTIONS") {
      return withSecurityHeaders(request, new Response(null, { status: 204 }), "no-store");
    }
    try {
      if (url.pathname === "/health" && request.method === "GET") {
        return withSecurityHeaders(
          request,
          json({
            ok: true,
            service: "plananalysis-ladder",
            allowedPlans: PLAN_PROVIDER.size,
            windows: ["5h", "30d"],
          }),
          "no-store"
        );
      }
      if (url.pathname === "/v1/ladder" && request.method === "GET") {
        const res = await ladder(url, env);
        return withSecurityHeaders(request, res, res.status === 200 ? GET_CACHE_CONTROL : "no-store");
      }
      if (url.pathname === "/v1/ladder" && request.method === "POST") {
        return withSecurityHeaders(request, await upload(request, env), "no-store");
      }
      return withSecurityHeaders(request, json({ error: "not found" }, 404), "no-store");
    } catch {
      return withSecurityHeaders(request, json({ error: "internal error" }, 500), "no-store");
    }
  },
};

async function ladder(url: URL, env: Env): Promise<Response> {
  const plan = url.searchParams.get("plan") ?? "";
  if (!PLAN_PROVIDER.has(plan)) return json({ error: "unknown plan" }, 400);

  const windowParam = url.searchParams.get("window") ?? "30d";
  if (!ALLOWED_WINDOWS.has(windowParam)) return json({ error: "invalid window" }, 400);

  const limit = clampIntParam(url.searchParams.get("limit"), DEFAULT_LIMIT, 1, MAX_LIMIT);
  const offset = clampIntParam(url.searchParams.get("offset"), 0, 0, MAX_OFFSET);

  const countStmt = env.DB.prepare(
    `SELECT COUNT(*) AS total FROM submissions WHERE plan_id = ? AND window = ?`
  ).bind(plan, windowParam);

  const pageStmt = env.DB.prepare(
    `SELECT display_name, provider, input_tokens, output_tokens, cache_read_tokens,
            cache_create_tokens, equiv_usd, price_table_version, app_version, captured_at
     FROM submissions
     WHERE plan_id = ? AND window = ?
     ORDER BY equiv_usd DESC, output_tokens DESC
     LIMIT ? OFFSET ?`
  ).bind(plan, windowParam, limit, offset);

  const [countRes, pageRes] = await env.DB.batch([countStmt, pageStmt]);
  const totalRow = (countRes.results?.[0] ?? null) as { total?: number } | null;
  const total = Number(totalRow?.total) || 0;

  let p25 = 0;
  let p50 = 0;
  let p75 = 0;
  if (total > 0) {
    [p25, p50, p75] = await sqlPercentiles(env.DB, plan, windowParam, total, [0.25, 0.5, 0.75]);
  }

  const list = (pageRes.results ?? []) as {
    display_name: string;
    provider: string;
    input_tokens: number;
    output_tokens: number;
    cache_read_tokens: number;
    cache_create_tokens: number;
    equiv_usd: number;
    price_table_version: string;
    app_version: string;
    captured_at: string;
  }[];

  const entries = list.map((r, i) => ({
    rank: offset + i + 1,
    displayName: r.display_name,
    provider: r.provider,
    inputTokens: Number(r.input_tokens) || 0,
    outputTokens: Number(r.output_tokens) || 0,
    cacheReadTokens: Number(r.cache_read_tokens) || 0,
    cacheCreateTokens: Number(r.cache_create_tokens) || 0,
    equivUsd: Number(r.equiv_usd) || 0,
    priceTableVersion: r.price_table_version || "",
    appVersion: r.app_version || "",
    capturedAt: r.captured_at,
  }));

  return json({
    planId: plan,
    window: windowParam,
    n: total,
    total,
    limit,
    offset,
    hasMore: offset + entries.length < total,
    p25EquivUsd: p25,
    p50EquivUsd: p50,
    p75EquivUsd: p75,
    entries,
  });
}

async function sqlPercentiles(
  db: D1Database,
  plan: string,
  windowParam: string,
  total: number,
  quantiles: number[]
): Promise<number[]> {
  if (total <= 0) return quantiles.map(() => 0);
  const specs = quantiles.map((q) => {
    const idx = (total - 1) * q;
    const lo = Math.floor(idx);
    const hi = Math.ceil(idx);
    return { idx, lo, hi, span: hi > lo ? 2 : 1 };
  });
  const stmts = specs.map((s) =>
    db
      .prepare(
        `SELECT equiv_usd
         FROM submissions
         WHERE plan_id = ? AND window = ?
         ORDER BY equiv_usd ASC
         LIMIT ? OFFSET ?`
      )
      .bind(plan, windowParam, s.span, s.lo)
  );
  const results = await db.batch(stmts);
  return specs.map((s, i) => {
    const rows = (results[i]?.results ?? []) as { equiv_usd: number }[];
    const a = Number(rows[0]?.equiv_usd) || 0;
    if (s.hi === s.lo || rows.length < 2) return roundUsd(a);
    const b = Number(rows[1]?.equiv_usd) || a;
    return roundUsd(a + (b - a) * (s.idx - s.lo));
  });
}

async function upload(request: Request, env: Env): Promise<Response> {
  const contentType = request.headers.get("content-type");
  if (contentType && !contentType.toLowerCase().includes("application/json")) {
    return json({ error: "content-type must be application/json" }, 415);
  }

  const contentLength = request.headers.get("content-length");
  if (contentLength !== null) {
    const len = Number(contentLength);
    if (!Number.isFinite(len) || len < 0 || len > MAX_BODY_BYTES) {
      return json({ error: "payload too large" }, 413);
    }
  }

  const tokenResult = await parseBearerTokenHash(request, env.REQUIRE_UPLOAD_TOKEN === "true");
  if (tokenResult.error) {
    return json({ error: tokenResult.error }, 401);
  }
  const ownerTokenHash = tokenResult.hash;

  const rawText = await request.text();
  const byteLen = new TextEncoder().encode(rawText).byteLength;
  if (byteLen > MAX_BODY_BYTES) {
    return json({ error: "payload too large" }, 413);
  }

  let parsed: unknown;
  try {
    parsed = JSON.parse(rawText);
  } catch {
    return json({ error: "bad json" }, 400);
  }

  if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) {
    return json({ error: "body must be a JSON object" }, 400);
  }

  const rawEntries = (parsed as Record<string, unknown>).entries;
  if (!Array.isArray(rawEntries) || rawEntries.length === 0 || rawEntries.length > MAX_ENTRIES) {
    return json({ error: `entries must be an array of 1..${MAX_ENTRIES} items` }, 400);
  }

  const nowDate = new Date();
  const now = nowDate.toISOString();
  const nowMs = nowDate.getTime();

  const validated: ValidatedEntry[] = [];
  const errors: { index: number; error: string }[] = [];
  const seenIds = new Set<string>();

  for (let i = 0; i < rawEntries.length; i++) {
    const res = validateEntry(rawEntries[i], now, nowMs);
    if ("error" in res) {
      errors.push({ index: i, error: res.error });
      continue;
    }
    if (seenIds.has(res.entry.id)) {
      errors.push({ index: i, error: "duplicate entry in batch" });
      continue;
    }
    seenIds.add(res.entry.id);
    validated.push(res.entry);
  }

  if (errors.length > 0) {
    return json({ error: "invalid entries", details: errors }, 400);
  }

  // Prevent cross-user overwrite of rows protected by a bearer token hash.
  // Legacy rows with empty owner_token_hash remain updatable until claimed with a token
  // (backwards-compatible during migration; set REQUIRE_UPLOAD_TOKEN="true" to enforce tokens globally).
  const placeholders = validated.map(() => "?").join(", ");
  const existingRes = await env.DB.prepare(
    `SELECT id, owner_token_hash FROM submissions WHERE id IN (${placeholders})`
  )
    .bind(...validated.map((e) => e.id))
    .all<{ id: string; owner_token_hash: string }>();

  for (const row of existingRes.results ?? []) {
    const existingHash = typeof row.owner_token_hash === "string" ? row.owner_token_hash : "";
    if (existingHash.length > 0 && existingHash !== ownerTokenHash) {
      return json({ error: "display name is already claimed for this plan and window" }, 409);
    }
  }

  const statements: D1PreparedStatement[] = [];
  const plans: { planId: string; detailURL: string }[] = [];

  for (const e of validated) {
    statements.push(
      env.DB.prepare(
        `INSERT INTO submissions
          (id, plan_id, provider, display_name, window, input_tokens, output_tokens,
           cache_read_tokens, cache_create_tokens, equiv_usd, price_table_version,
           app_version, owner_token_hash, captured_at, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(id) DO UPDATE SET
          provider=excluded.provider,
          input_tokens=excluded.input_tokens,
          output_tokens=excluded.output_tokens,
          cache_read_tokens=excluded.cache_read_tokens,
          cache_create_tokens=excluded.cache_create_tokens,
          equiv_usd=excluded.equiv_usd,
          price_table_version=excluded.price_table_version,
          app_version=excluded.app_version,
          owner_token_hash=CASE
            WHEN submissions.owner_token_hash = '' THEN excluded.owner_token_hash
            ELSE submissions.owner_token_hash
          END,
          captured_at=excluded.captured_at,
          created_at=excluded.created_at
         WHERE submissions.owner_token_hash = '' OR submissions.owner_token_hash = excluded.owner_token_hash`
      ).bind(
        e.id,
        e.planId,
        e.provider,
        e.displayName,
        e.window,
        e.inputTokens,
        e.outputTokens,
        e.cacheReadTokens,
        e.cacheCreateTokens,
        e.equivUsd,
        e.priceTableVersion,
        e.appVersion,
        ownerTokenHash,
        e.capturedAt,
        now
      )
    );

    statements.push(
      env.DB.prepare(
        `INSERT INTO samples
          (id, plan_id, provider, display_name, window, input_tokens, output_tokens,
           cache_read_tokens, cache_create_tokens, equiv_usd, price_table_version,
           app_version, owner_token_hash, captured_at, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
      ).bind(
        crypto.randomUUID(),
        e.planId,
        e.provider,
        e.displayName,
        e.window,
        e.inputTokens,
        e.outputTokens,
        e.cacheReadTokens,
        e.cacheCreateTokens,
        e.equivUsd,
        e.priceTableVersion,
        e.appVersion,
        ownerTokenHash,
        e.capturedAt,
        now
      )
    );

    plans.push({ planId: e.planId, detailURL: `${SITE}/en/plans/${e.planId}.html#ladder` });
  }

  await env.DB.batch(statements);
  return json({ accepted: validated.length, plans });
}

function validateEntry(
  raw: unknown,
  defaultCapturedAt: string,
  nowMs: number
): { entry: ValidatedEntry } | { error: string } {
  if (raw === null || typeof raw !== "object" || Array.isArray(raw)) {
    return { error: "entry must be an object" };
  }
  const obj = raw as Record<string, unknown>;

  if (typeof obj.planId !== "string") return { error: "planId must be a string" };
  const planId = obj.planId.trim();
  const expectedProvider = PLAN_PROVIDER.get(planId);
  if (!expectedProvider) return { error: "unknown planId" };

  if (typeof obj.provider !== "string") return { error: "provider must be a string" };
  const provider = obj.provider.trim();
  if (provider !== expectedProvider) return { error: "provider does not match planId" };

  if (typeof obj.displayName !== "string") return { error: "displayName must be a string" };
  const displayName = obj.displayName.trim();
  if (displayName.length === 0 || !NAME_RE.test(displayName)) {
    return { error: "invalid displayName" };
  }

  if (typeof obj.window !== "string" || !ALLOWED_WINDOWS.has(obj.window)) {
    return { error: "window must be 5h or 30d" };
  }
  const windowKind = obj.window as WindowKind;

  const inputTokens = parseStrictInt(obj.inputTokens);
  const outputTokens = parseStrictInt(obj.outputTokens);
  const cacheReadTokens = parseStrictInt(obj.cacheReadTokens);
  const cacheCreateTokens =
    obj.cacheCreateTokens === undefined ? 0 : parseStrictInt(obj.cacheCreateTokens);

  if (
    inputTokens === null ||
    outputTokens === null ||
    cacheReadTokens === null ||
    cacheCreateTokens === null
  ) {
    return { error: "token counts must be finite non-negative integers" };
  }

  const maxUsd = windowKind === "5h" ? MAX_EQUIV_USD_5H : MAX_EQUIV_USD_30D;
  const equivUsd = parseStrictUsd(obj.equivUsd, maxUsd);
  if (equivUsd === null) {
    return { error: `equivUsd must be a finite number in 0..${maxUsd}` };
  }

  const totalTokens = inputTokens + outputTokens + cacheReadTokens + cacheCreateTokens;
  if (totalTokens === 0 && equivUsd === 0) {
    return { error: "empty unmeasured entry rejected" };
  }
  if (equivUsd > 0 && totalTokens === 0) {
    return { error: "equivUsd requires positive token counts" };
  }

  let priceTableVersion = "";
  if (obj.priceTableVersion !== undefined && obj.priceTableVersion !== null) {
    if (typeof obj.priceTableVersion !== "string" || !VERSION_RE.test(obj.priceTableVersion)) {
      return { error: "invalid priceTableVersion" };
    }
    priceTableVersion = obj.priceTableVersion;
  }

  let appVersion = "";
  if (obj.appVersion !== undefined && obj.appVersion !== null) {
    if (typeof obj.appVersion !== "string" || !VERSION_RE.test(obj.appVersion)) {
      return { error: "invalid appVersion" };
    }
    appVersion = obj.appVersion;
  }

  let capturedAt = defaultCapturedAt;
  if (obj.capturedAt !== undefined && obj.capturedAt !== null) {
    if (typeof obj.capturedAt !== "string" || obj.capturedAt.length > 40) {
      return { error: "invalid capturedAt" };
    }
    const ms = Date.parse(obj.capturedAt);
    if (!Number.isFinite(ms)) {
      return { error: "capturedAt must be ISO-8601" };
    }
    if (ms > nowMs + MAX_FUTURE_SKEW_MS || ms < nowMs - MAX_PAST_AGE_MS) {
      return { error: "capturedAt out of acceptable range" };
    }
    capturedAt = new Date(ms).toISOString();
  }

  const id = `${planId}:${displayName}:${windowKind}`;
  return {
    entry: {
      id,
      planId,
      provider: expectedProvider,
      displayName,
      window: windowKind,
      inputTokens,
      outputTokens,
      cacheReadTokens,
      cacheCreateTokens,
      equivUsd,
      priceTableVersion,
      appVersion,
      capturedAt,
    },
  };
}

async function parseBearerTokenHash(
  request: Request,
  required: boolean
): Promise<{ hash: string; error?: string }> {
  const auth = request.headers.get("authorization");
  if (!auth) {
    if (required) return { hash: "", error: "authorization required" };
    return { hash: "" };
  }
  const match = /^Bearer\s+(\S+)$/i.exec(auth.trim());
  if (!match) {
    return { hash: "", error: "invalid authorization header" };
  }
  const token = match[1];
  if (token.length < 16 || token.length > 256) {
    return { hash: "", error: "invalid bearer token length" };
  }
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token));
  const hex = Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
  return { hash: hex };
}

function parseStrictInt(value: unknown): number | null {
  if (typeof value !== "number" || !Number.isFinite(value)) return null;
  if (value < 0 || value > MAX_TOKENS) return null;
  return Math.floor(value);
}

function parseStrictUsd(value: unknown, maxUsd: number): number | null {
  if (typeof value !== "number" || !Number.isFinite(value)) return null;
  if (value < 0 || value > maxUsd) return null;
  return roundUsd(value);
}

function roundUsd(value: number): number {
  return Math.round(value * 10_000) / 10_000;
}

function clampIntParam(raw: string | null, fallback: number, min: number, max: number): number {
  if (raw === null || raw === "") return fallback;
  const parsed = Number(raw);
  if (!Number.isFinite(parsed)) return fallback;
  return Math.max(min, Math.min(max, Math.floor(parsed)));
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });
}

function withSecurityHeaders(request: Request, res: Response, cacheControl: string): Response {
  const headers = new Headers(res.headers);
  const origin = request.headers.get("origin");
  if (origin && (ALLOWED_ORIGINS.has(origin) || LOCAL_ORIGIN_RE.test(origin))) {
    headers.set("access-control-allow-origin", origin);
    headers.set("vary", "Origin");
    headers.set("access-control-allow-methods", "GET,POST,OPTIONS");
    headers.set("access-control-allow-headers", "content-type,authorization");
    headers.set("access-control-max-age", "86400");
  }
  headers.set("cache-control", cacheControl);
  headers.set("x-content-type-options", "nosniff");
  headers.set("referrer-policy", "no-referrer");
  return new Response(res.body, { status: res.status, headers });
}
