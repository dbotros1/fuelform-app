# Mock WHOOP Service

A mock of the **official WHOOP Developer API v2**, hosted as Netlify
functions in this repo (`netlify/functions/`). It exists so FuelForm can be
developed and tested end to end — including the sister-in-law test flow —
over the *identical code path* as live WHOOP: same paths (under the mock
base), same JSON shapes, same OAuth 2.0 flow, same pagination, rate
limits, error codes, and kilojoule units. Point the app's WHOOP base URL
at the deployed site origin and nothing else changes.

Files:

| File | Role |
| --- | --- |
| `whoop-oauth.ts` | OAuth authorize + token endpoints |
| `whoop-api.ts` | Developer API v2 data endpoints |
| `whoop-data.ts` | Deterministic dataset generator (no database) |
| `whoop-webhook-fire.ts` | Test sender for signed webhook events |
| `whoop-webhook.ts` | The app's (dormant) webhook receiver — unchanged |

## Endpoint parity

Mock base: the deployed Netlify site origin (paths below are exact).

| Mock path | Real WHOOP path | Notes |
| --- | --- | --- |
| `GET /api/whoop/oauth/oauth2/auth` | `GET https://api.prod.whoop.com/oauth/oauth2/auth` | Mock consent page (HTML) instead of a WHOOP login |
| `POST /api/whoop/oauth/oauth2/token` | `POST https://api.prod.whoop.com/oauth/oauth2/token` | `application/x-www-form-urlencoded`, same grant types |
| `GET /api/whoop/developer/v2/cycle` | `GET https://api.prod.whoop.com/developer/v2/cycle` | Paginated collection |
| `GET /api/whoop/developer/v2/recovery` | `GET https://api.prod.whoop.com/developer/v2/recovery` | Paginated collection |
| `GET /api/whoop/developer/v2/activity/workout` | `GET https://api.prod.whoop.com/developer/v2/activity/workout` | Paginated collection |
| `GET /api/whoop/developer/v2/activity/sleep` | `GET https://api.prod.whoop.com/developer/v2/activity/sleep` | Paginated collection |
| `GET /api/whoop/developer/v2/user/measurement/body` | `GET https://api.prod.whoop.com/developer/v2/user/measurement/body` | Single object, no envelope |
| `GET /api/whoop/developer/v2/user/profile/basic` | `GET https://api.prod.whoop.com/developer/v2/user/profile/basic` | Single object, no envelope (demo user) |
| `POST /api/whoop/test/fire-webhook` | — (mock only) | Real WHOOP *sends* webhooks; this endpoint fakes that send so the receiver path can be tested |

Behavior matched to the real API:

- Records use WHOOP v2 JSON shapes: snake_case keys, `score_state`,
  ISO8601 `Z` timestamps, energy in **kilojoules** (never kcal).
- Collections return `{"records": [...], "next_token": "<opaque>" | null}`;
  `next_token` is base64 of the next offset. Query params: `start`, `end`
  (ISO8601, filter on each record's start instant — recovery records have
  no start in v2, so they are bounded by `created_at`, as in the real API),
  `limit` (default 25, max 25), `next_token`.
- Errors: `401 {"error":"invalid_token"}`, `401 {"error":"invalid_client"}`,
  `400 {"error":"invalid_grant"}`, `400 {"error":"invalid_request"}`,
  `429 {"error":"rate_limit_exceeded"}` with `Retry-After: 2`.

## Demo credentials

| Item | Value |
| --- | --- |
| `client_id` | `fuelform-mock-client` |
| `client_secret` | `fuelform-mock-secret` |
| `redirect_uri` | `fuelform://whoop-callback` |
| Demo user (consent page) | `sara.demo@example.com` |
| Default scope | `read:cycles read:workout read:recovery read:sleep read:profile read:body_measurement offline` (matches the app's `WhoopConfig.scopes`) |
| Webhook signing secret | `fuelform-mock-secret` (override with env `MOCK_WHOOP_WEBHOOK_SECRET`) |

### OAuth flow

1. `GET /api/whoop/oauth/oauth2/auth?response_type=code&client_id=fuelform-mock-client&redirect_uri=fuelform://whoop-callback&scope=…&state=<state>`
   renders a tiny consent page for the demo user. **Approve** redirects to
   `redirect_uri?code=mock-code-<state>&state=<state>`; **Deny** redirects
   with `error=access_denied`. An unknown `client_id` gets a
   `400 invalid_client` page. This page is how a tester "logs in" to the
   mock — there is no password.
2. `POST /api/whoop/oauth/oauth2/token` with
   `grant_type=authorization_code`, `code`, `client_id`, `client_secret`,
   `redirect_uri=fuelform://whoop-callback` returns
   `{access_token: "mock-access-<n>", token_type: "Bearer", expires_in: 3600, refresh_token: "mock-refresh-<n>", scope}`.
   Wrong secret → `401 invalid_client`; unknown/expired code or wrong
   redirect URI → `400 invalid_grant`.
3. `grant_type=refresh_token` with a valid `mock-refresh-<n>` returns a
   fresh pair.

## Token lifetime rules (test hooks)

- An access token expires after **3600 seconds** of wall time **or after
  25 API calls**, whichever comes first. An expired token gets
  `401 {"error":"invalid_token"}` — tests use the 25-call rule to force
  the 401 → refresh → retry path quickly.
- **Special code `mock-code-expired`**: authorize with `state=expired`
  and the consent page issues exactly this code. It exchanges
  successfully but with `expires_in: 1`, and the API treats the issued
  token as already expired — the client's first call gets a 401 and it
  must refresh. (Implementation: those tokens carry a numeric part
  ≥ 900000, which `whoop-api.ts` rejects on sight.)
- Rate limit: **50 requests/minute per token** → `429` with
  `Retry-After: 2`. The window counts every request with that token,
  including ones rejected after the 25-call expiry, so a client that
  keeps hammering a dead token sees 401s and then a 429.
- Token validation is structural (any well-formed `mock-access-<n>` is
  honored; first-seen time and call counts are tracked per token in the
  API function). This is deliberate: Netlify runs each function in its
  own process, so there is no shared token store to check against.

## Dataset

Deterministic generator (`whoop-data.ts`): a seeded PRNG (mulberry32,
seed derived from the date string) produces records for a 30-year-old
female persona for **any** date range on demand — no stored DB, and the
same range always returns byte-identical records. Day 0 = **2026-09-03**;
the canonical dataset spans 90 days (through 2026-12-01).

Daily shape: cycle scored ~85% of days (strain 7–19, higher on workout
days; 7500–13500 kJ scaled with strain; avg HR 68–82, max HR 130–185);
recovery most scored days (score 34–97, RHR 52–63, HRV 55–115 ms,
SpO2 96–100, skin temp 32.8–34.2 °C); sleep nightly (in bed 6.2–9.1 h,
stages summing consistently — light ≈45–55%, SWS ≈15–22%, REM ≈18–25%,
awake the remainder; performance 62–99, efficiency 88–98, respiratory
rate 13.5–15.5); workouts 4–6/week rotating Lifting (45–75 min),
Running (25–55 min, with `distance_meter`), HIIT (20–35 min), Walking
(30–60 min), strain 8–17, 900–3200 kJ. Body: height 1.68 m, weight
64.5 kg, max HR 188.

### Edge-case days

Day index is counted from 2026-09-03 (day 0). Tests should target these:

| Day | Date | Case |
| --- | --- | --- |
| 12 | 2026-09-15 | NOT WORN — no cycle, recovery, sleep, or workout records |
| 13 | 2026-09-16 | NOT WORN — same gap |
| 20 | 2026-09-23 | Running workout 07:00–07:45 local that duplicates a typical Apple Watch entry (pair with a manual HealthKit-side twin for dedupe tests); it is the day's only workout |
| 30 | 2026-10-03 | TRAVEL — `timezone_offset` becomes `+01:00` (from `-05:00`), cycle times shift accordingly |
| 31 | 2026-10-04 | TRAVEL — `+01:00` |
| 32 | 2026-10-05 | TRAVEL — `+01:00` |
| 41 | 2026-10-14 | Cycle `score_state: "PENDING_SCORE"` with `score: null` |
| 55 | 2026-10-28 | CORRUPT — cycle `kilojoules: -450`, recovery `hrv_rmssd_milli: 0`, one workout with `end` before `start`. The app must survive all three |
| 70 | 2026-11-12 | PARTIAL — cycle scored, but no recovery record that day |
| 89 | 2026-12-01 | Last of the 90 — normal |

## Webhook test sender

`POST /api/whoop/test/fire-webhook` with JSON body `{"url": "<target>"}`
(optionally `"event_type"`, default `recovery.updated`) sends a
WHOOP-shaped event (`{user_id, event_type, resource_id, resource,
trace_id}`) to the target, signed exactly like real WHOOP webhooks:
`x-whoop-signature` = hex HMAC-SHA256 of
`` `${x-whoop-timestamp}.${rawBody}` `` with the mock secret, and
`x-whoop-timestamp` in epoch millis. The response reports
`{delivered, target_status, event_type, signature, timestamp}` so a test
can verify what the receiver got. Point it at the deployed
`/api/whoop/webhook` receiver (which stays dormant until
`WHOOP_CLIENT_SECRET` is set — for a full round trip, set the receiver's
secret and `MOCK_WHOOP_WEBHOOK_SECRET` to the same value).

## Deploy

No configuration needed: each function declares its paths via
`export const config = { path: … }` (arrays where a file serves several
paths), and `netlify.toml` already points Netlify at
`netlify/functions`. Deploy the site the usual way (Netlify build/deploy
from this repo) and the mock is live at:

- `<site>/api/whoop/oauth/oauth2/auth`
- `<site>/api/whoop/oauth/oauth2/token`
- `<site>/api/whoop/developer/v2/…`
- `<site>/api/whoop/test/fire-webhook`

Optional env var: `MOCK_WHOOP_WEBHOOK_SECRET` (defaults to
`fuelform-mock-secret`). No other env vars, no npm dependencies — the
functions use only the Web `Request`/`Response` runtime and Node's
built-in `node:crypto`.
