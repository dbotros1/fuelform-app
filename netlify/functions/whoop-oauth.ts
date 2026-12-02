// FuelForm mock WHOOP — OAuth 2.0 endpoints.
//
// Mirrors the official WHOOP OAuth flow so the app can run its identical
// live code path against the mock:
//   GET  /api/whoop/oauth/oauth2/auth   (real: https://api.prod.whoop.com/oauth/oauth2/auth)
//   POST /api/whoop/oauth/oauth2/token  (real: https://api.prod.whoop.com/oauth/oauth2/token)
//
// Demo credentials (see netlify/MOCK-WHOOP.md):
//   client_id     fuelform-mock-client
//   client_secret fuelform-mock-secret
//   redirect_uri  fuelform://whoop-callback
//   demo user     sara.demo@example.com
//
// The consent page issues codes of the form mock-code-<state>. Using
// state=expired therefore yields the special code "mock-code-expired",
// which exchanges successfully but issues an already-expired access token
// (expires_in: 1) so clients are forced through the refresh path.
//
// Note on state: Netlify runs each function in its own process, so token
// issuance counters and the code→scope map below are per-function-instance
// conveniences only. The API function validates tokens structurally (see
// whoop-api.ts), which keeps the mock working across cold starts.

export const MOCK_CLIENT_ID = "fuelform-mock-client";
export const MOCK_CLIENT_SECRET = "fuelform-mock-secret";
export const MOCK_REDIRECT_URI = "fuelform://whoop-callback";
export const DEFAULT_SCOPE =
  "read:cycles read:workout read:recovery read:sleep read:profile read:body_measurement offline";

import { EXPIRED_TOKEN_BASE } from "./whoop-data";

let tokenCounter = 0;
const scopeByCode = new Map<string, string>();
const scopeByRefreshToken = new Map<string, string>();

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}

function escapeHtml(text: string): string {
  return text
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function issueTokenPair(scope: string, expired: boolean): Response {
  tokenCounter += 1;
  const n = tokenCounter;
  const accessToken = expired
    ? `mock-access-${EXPIRED_TOKEN_BASE + n}`
    : `mock-access-${n}`;
  const refreshToken = `mock-refresh-${n}`;
  scopeByRefreshToken.set(refreshToken, scope);
  return json({
    access_token: accessToken,
    token_type: "Bearer",
    expires_in: expired ? 1 : 3600,
    refresh_token: refreshToken,
    scope,
  });
}

// ---------------------------------------------------------------------------
// GET /oauth/oauth2/auth — mock consent page
// ---------------------------------------------------------------------------

function handleAuth(url: URL): Response {
  const params = url.searchParams;
  const clientId = params.get("client_id") ?? "";
  const redirectUri = params.get("redirect_uri") ?? "";
  const responseType = params.get("response_type") ?? "code";
  const scope = params.get("scope") ?? DEFAULT_SCOPE;
  const state = params.get("state") ?? "";

  if (clientId !== MOCK_CLIENT_ID) {
    return new Response(
      `<!doctype html><html><body style="font-family:sans-serif;padding:2rem">` +
        `<h1>Mock WHOOP</h1><p>Error: <strong>invalid_client</strong> — ` +
        `unknown client_id &quot;${escapeHtml(clientId)}&quot;.</p></body></html>`,
      { status: 400, headers: { "content-type": "text/html; charset=utf-8" } }
    );
  }
  if (!redirectUri) {
    return new Response("Missing redirect_uri", { status: 400 });
  }
  if (responseType !== "code") {
    const sep = redirectUri.includes("?") ? "&" : "?";
    const target =
      `${redirectUri}${sep}error=unsupported_response_type` +
      (state ? `&state=${encodeURIComponent(state)}` : "");
    return Response.redirect(target, 302);
  }

  const code = `mock-code-${state || "nostate"}`;
  scopeByCode.set(code, scope);
  const sep = redirectUri.includes("?") ? "&" : "?";
  const approveUrl =
    `${redirectUri}${sep}code=${encodeURIComponent(code)}` +
    (state ? `&state=${encodeURIComponent(state)}` : "");
  const denyUrl =
    `${redirectUri}${sep}error=access_denied` +
    (state ? `&state=${encodeURIComponent(state)}` : "");
  const scopeItems = scope
    .split(" ")
    .filter(Boolean)
    .map((s) => `<li>${escapeHtml(s)}</li>`)
    .join("");

  const html = `<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><title>Mock WHOOP — Authorize</title></head>
<body style="font-family:sans-serif;background:#101418;color:#f5f5f5;padding:2rem;max-width:34rem;margin:auto">
  <h1 style="font-size:1.4rem">Mock WHOOP</h1>
  <p>Demo user <strong>sara.demo@example.com</strong></p>
  <p><strong>FuelForm (mock client)</strong> is requesting access to:</p>
  <ul>${scopeItems}</ul>
  <p style="margin-top:2rem">
    <a href="${escapeHtml(approveUrl)}" style="background:#00c853;color:#000;padding:0.7rem 1.4rem;border-radius:0.4rem;text-decoration:none;font-weight:bold">Approve</a>
    <a href="${escapeHtml(denyUrl)}" style="color:#ff8a80;margin-left:1.2rem">Deny</a>
  </p>
  <p style="color:#9aa0a6;font-size:0.85rem">This is a mock consent page for local testing. No real WHOOP account is involved.</p>
</body>
</html>`;
  return new Response(html, {
    status: 200,
    headers: { "content-type": "text/html; charset=utf-8" },
  });
}

// ---------------------------------------------------------------------------
// POST /oauth/oauth2/token — code exchange + refresh
// ---------------------------------------------------------------------------

async function handleToken(req: Request): Promise<Response> {
  const form = new URLSearchParams(await req.text());
  let clientId = form.get("client_id") ?? "";
  let clientSecret = form.get("client_secret") ?? "";

  // WHOOP also accepts HTTP Basic client auth; support it as a fallback.
  if (!clientId) {
    const basic = req.headers.get("authorization");
    if (basic?.startsWith("Basic ")) {
      try {
        const decoded = atob(basic.slice(6));
        const idx = decoded.indexOf(":");
        if (idx >= 0) {
          clientId = decoded.slice(0, idx);
          clientSecret = decoded.slice(idx + 1);
        }
      } catch {
        // fall through to invalid_client below
      }
    }
  }

  if (clientId !== MOCK_CLIENT_ID || clientSecret !== MOCK_CLIENT_SECRET) {
    return json({ error: "invalid_client" }, 401);
  }

  const grantType = form.get("grant_type") ?? "";
  if (!grantType) {
    return json({ error: "invalid_request" }, 400);
  }

  if (grantType === "authorization_code") {
    const code = form.get("code") ?? "";
    const redirectUri = form.get("redirect_uri") ?? "";
    if (redirectUri !== MOCK_REDIRECT_URI) {
      return json({ error: "invalid_grant" }, 400);
    }
    if (!code.startsWith("mock-code-") || code === "mock-code-") {
      return json({ error: "invalid_grant" }, 400);
    }
    const scope = scopeByCode.get(code) ?? DEFAULT_SCOPE;
    // "mock-code-expired" (auth with state=expired) issues a token that is
    // already expired server-side, forcing a refresh on first API use.
    return issueTokenPair(scope, code === "mock-code-expired");
  }

  if (grantType === "refresh_token") {
    const refreshToken = form.get("refresh_token") ?? "";
    if (!/^mock-refresh-\d+$/.test(refreshToken)) {
      return json({ error: "invalid_grant" }, 400);
    }
    const scope = scopeByRefreshToken.get(refreshToken) ?? DEFAULT_SCOPE;
    return issueTokenPair(scope, false);
  }

  return json({ error: "unsupported_grant_type" }, 400);
}

// ---------------------------------------------------------------------------
// Entry point — route by path suffix
// ---------------------------------------------------------------------------

export default async (req: Request): Promise<Response> => {
  const url = new URL(req.url);
  if (url.pathname.endsWith("/oauth2/auth")) {
    if (req.method !== "GET") return new Response("Method not allowed", { status: 405 });
    return handleAuth(url);
  }
  if (url.pathname.endsWith("/oauth2/token")) {
    if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
    return handleToken(req);
  }
  return new Response("Not found", { status: 404 });
};

export const config = {
  path: ["/api/whoop/oauth/oauth2/auth", "/api/whoop/oauth/oauth2/token"],
};
