// FuelForm mock WHOOP — Developer API v2 data endpoints.
//
// Mirrors the official WHOOP Developer API v2 so the app can run its
// identical live code path against the mock:
//   GET /api/whoop/developer/v2/cycle
//   GET /api/whoop/developer/v2/recovery
//   GET /api/whoop/developer/v2/activity/workout
//   GET /api/whoop/developer/v2/activity/sleep
//   GET /api/whoop/developer/v2/user/measurement/body
//   GET /api/whoop/developer/v2/user/profile/basic
// (real base: https://api.prod.whoop.com/developer/v2)
//
// Behavior parity with the real API:
//   - Authorization: Bearer <mock access token> required, else
//     401 {error: "invalid_token"}.
//   - start / end (ISO8601) filtering on each record's start instant.
//   - limit (default 25, max 25) + pagination: the request takes a
//     "nextToken" query parameter ("next_token" also accepted) and the
//     response carries it as "next_token" — base64 of the next offset,
//     null when the page is exhausted. This mirrors the real API, whose
//     request parameter and response field spellings differ.
//   - Rate limit: 50 requests/minute per token → 429, Retry-After: 2,
//     {error: "rate_limit_exceeded"}.
//   - Collection responses are {"records": [...], "next_token": ...};
//     the body endpoint returns its object directly, like the real API.
//
// Token lifetime (mock-specific test hooks, see MOCK-WHOOP.md): an access
// token expires after 3600s of wall time OR after 25 API calls, whichever
// comes first, so tests can force the 401 → refresh → retry path. Tokens
// issued via the special "mock-code-expired" code (numeric part >=
// EXPIRED_TOKEN_BASE) are expired from the moment they are issued.
//
// Note on state: token validation is structural — any well-formed
// mock-access-<n> token is honored — because Netlify runs the OAuth and
// API functions in separate processes with no shared store. Per-token
// first-seen time, call count, and rate-limit window live in this
// function's module-level Map and persist while the instance stays warm.

import {
  dateToIndex,
  EXPIRED_TOKEN_BASE,
  generateRange,
  getBody,
  MOCK_USER_ID,
  utcDateOf,
} from "./whoop-data";

const TOKEN_TTL_MS = 3_600_000; // 3600s, matching expires_in
const TOKEN_MAX_CALLS = 25;
const RATE_LIMIT_PER_MINUTE = 50;
const RATE_WINDOW_MS = 60_000;
const DEFAULT_LIMIT = 25;
const MAX_LIMIT = 25;
const MAX_GENERATION_DAYS = 400;

interface TokenState {
  firstSeenMs: number;
  calls: number;
  window: number[];
}

const tokenStates = new Map<string, TokenState>();

function json(body: unknown, status = 200, extraHeaders: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", ...extraHeaders },
  });
}

type AuthResult = { ok: true; token: string } | { ok: false; response: Response };

function authenticate(req: Request): AuthResult {
  const header = req.headers.get("authorization") ?? "";
  const match = /^Bearer (mock-access-(\d+))$/.exec(header);
  if (!match) {
    return { ok: false, response: json({ error: "invalid_token" }, 401) };
  }
  const token = match[1];
  const numericPart = parseInt(match[2], 10);

  // Tokens from "mock-code-expired" are expired server-side from issuance.
  if (numericPart >= EXPIRED_TOKEN_BASE) {
    return { ok: false, response: json({ error: "invalid_token" }, 401) };
  }

  const now = Date.now();
  let state = tokenStates.get(token);
  if (!state) {
    state = { firstSeenMs: now, calls: 0, window: [] };
    tokenStates.set(token, state);
  }

  // Rate limit: max 50 requests/minute per token.
  state.window = state.window.filter((t) => now - t < RATE_WINDOW_MS);
  if (state.window.length >= RATE_LIMIT_PER_MINUTE) {
    return {
      ok: false,
      response: json({ error: "rate_limit_exceeded" }, 429, { "retry-after": "2" }),
    };
  }
  state.window.push(now);

  // Expiry: 3600s of wall time or 25 API calls, whichever comes first.
  state.calls += 1;
  if (now - state.firstSeenMs > TOKEN_TTL_MS || state.calls > TOKEN_MAX_CALLS) {
    return { ok: false, response: json({ error: "invalid_token" }, 401) };
  }

  return { ok: true, token };
}

// ---------------------------------------------------------------------------
// Collection handling
// ---------------------------------------------------------------------------

interface PageParams {
  startMs: number | null;
  endMs: number | null;
  limit: number;
  offset: number;
}

function parsePageParams(url: URL): PageParams | Response {
  const startRaw = url.searchParams.get("start");
  const endRaw = url.searchParams.get("end");
  const startMs = startRaw ? Date.parse(startRaw) : null;
  const endMs = endRaw ? Date.parse(endRaw) : null;
  if ((startRaw && Number.isNaN(startMs)) || (endRaw && Number.isNaN(endMs))) {
    return json({ error: "invalid_request" }, 400);
  }

  let limit = DEFAULT_LIMIT;
  const limitRaw = url.searchParams.get("limit");
  if (limitRaw) {
    const parsed = parseInt(limitRaw, 10);
    if (!Number.isNaN(parsed)) limit = Math.min(MAX_LIMIT, Math.max(1, parsed));
  }

  let offset = 0;
  // The WHOOP v2 collection responses carry the continuation value in
  // the "next_token" field, but the request query parameter that
  // consumes it is "nextToken" (the iOS client sends exactly that).
  // Accept the legacy "next_token" spelling too so older clients and
  // hand-written test calls keep working.
  const nextToken =
    url.searchParams.get("nextToken") ?? url.searchParams.get("next_token");
  if (nextToken) {
    try {
      const decoded = parseInt(atob(nextToken), 10);
      if (Number.isNaN(decoded) || decoded < 0) throw new Error("bad token");
      offset = decoded;
    } catch {
      return json({ error: "invalid_next_token" }, 400);
    }
  }

  return { startMs, endMs, limit, offset };
}

function collectionResponse<T>(
  records: T[],
  params: PageParams,
  timeOf: (record: T) => number
): Response {
  const filtered = records
    .filter((r) => {
      const t = timeOf(r);
      if (params.startMs !== null && t < params.startMs) return false;
      if (params.endMs !== null && t >= params.endMs) return false;
      return true;
    })
    .sort((a, b) => timeOf(a) - timeOf(b));

  const page = filtered.slice(params.offset, params.offset + params.limit);
  const nextOffset = params.offset + params.limit;
  const nextToken = nextOffset < filtered.length ? btoa(String(nextOffset)) : null;
  return json({ records: page, next_token: nextToken });
}

// ---------------------------------------------------------------------------
// Entry point
// ---------------------------------------------------------------------------

export default async (req: Request): Promise<Response> => {
  const url = new URL(req.url);
  const path = url.pathname;

  const isCycle = path.endsWith("/developer/v2/cycle");
  const isRecovery = path.endsWith("/developer/v2/recovery");
  const isWorkout = path.endsWith("/developer/v2/activity/workout");
  const isSleep = path.endsWith("/developer/v2/activity/sleep");
  const isBody = path.endsWith("/developer/v2/user/measurement/body");
  const isProfile = path.endsWith("/developer/v2/user/profile/basic");
  if (!isCycle && !isRecovery && !isWorkout && !isSleep && !isBody && !isProfile) {
    return new Response("Not found", { status: 404 });
  }
  if (req.method !== "GET") {
    return new Response("Method not allowed", { status: 405 });
  }

  const auth = authenticate(req);
  if (!auth.ok) return auth.response;

  // Body is a single object, returned directly (no pagination envelope).
  if (isBody) {
    return json(getBody());
  }

  // Profile is likewise a single object (the demo user from the
  // consent page in whoop-oauth.ts).
  if (isProfile) {
    return json({
      user_id: MOCK_USER_ID,
      email: "sara.demo@example.com",
      first_name: "Sara",
      last_name: "Demo",
    });
  }

  const params = parsePageParams(url);
  if (params instanceof Response) return params;

  // Bound on-demand generation: the requested window, padded by a day on
  // each side so records that start just outside UTC midnight boundaries
  // (e.g. a sleep that began the previous evening) are not missed before
  // the instant-level filter runs. Default window is the full 90-day
  // dataset (day 0 = 2026-09-03 through day 89).
  let fromIndex = 0;
  let toIndex = 89;
  if (params.startMs !== null) {
    fromIndex = dateToIndex(utcDateOf(new Date(params.startMs).toISOString())) - 1;
  }
  if (params.endMs !== null) {
    toIndex = dateToIndex(utcDateOf(new Date(params.endMs).toISOString())) + 1;
  }
  if (toIndex - fromIndex > MAX_GENERATION_DAYS) {
    toIndex = fromIndex + MAX_GENERATION_DAYS;
  }

  const data = generateRange(fromIndex, toIndex);
  const byStart = (r: { start: string }) => Date.parse(r.start);
  if (isCycle) return collectionResponse(data.cycles, params, byStart);
  // Recovery records carry no start/end in WHOOP v2; the real API bounds
  // them by created_at, and so does the mock.
  if (isRecovery) {
    return collectionResponse(data.recoveries, params, (r) => Date.parse(r.created_at));
  }
  if (isWorkout) return collectionResponse(data.workouts, params, byStart);
  return collectionResponse(data.sleeps, params, byStart);
};

export const config = {
  path: [
    "/api/whoop/developer/v2/cycle",
    "/api/whoop/developer/v2/recovery",
    "/api/whoop/developer/v2/activity/workout",
    "/api/whoop/developer/v2/activity/sleep",
    "/api/whoop/developer/v2/user/measurement/body",
    "/api/whoop/developer/v2/user/profile/basic",
  ],
};
