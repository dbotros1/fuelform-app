// FuelForm WHOOP webhook receiver — DORMANT.
//
// WHOOP sends near-real-time events (recovery/sleep/workout updates) to a
// registered webhook URL. This receiver is intentionally inert until:
//   1. Danny registers a WHOOP developer app (developer.whoop.com) and
//      registers this URL in the WHOOP dashboard, and
//   2. The WHOOP_CLIENT_SECRET is set in the Netlify environment so the
//      signature check below can actually verify events.
// Until then it accepts nothing: every request gets 503 so no unverified
// data can ever be ingested. The app itself syncs by polling the official
// API, so webhooks are an enhancement, not a dependency.
//
// When the secret IS set, every event's signature is verified before the
// event is accepted: `x-whoop-signature` must equal the hex HMAC-SHA256
// of `${x-whoop-timestamp}.${rawBody}` keyed with the client secret,
// compared in constant time. Unverified events get 401.

import { createHmac, timingSafeEqual } from "node:crypto";

export default async (req: Request): Promise<Response> => {
  const secret = process.env.WHOOP_CLIENT_SECRET;
  if (!secret) {
    return new Response(
      JSON.stringify({ status: "dormant", detail: "WHOOP webhook is not configured." }),
      { status: 503, headers: { "content-type": "application/json" } }
    );
  }
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }
  const signature = req.headers.get("x-whoop-signature");
  const timestamp = req.headers.get("x-whoop-timestamp");
  if (!signature || !timestamp) {
    return new Response("Missing signature", { status: 401 });
  }
  const rawBody = await req.text();
  const expected = createHmac("sha256", secret)
    .update(`${timestamp}.${rawBody}`)
    .digest("hex");
  const expectedBytes = Buffer.from(expected, "utf8");
  const givenBytes = Buffer.from(signature, "utf8");
  if (expectedBytes.length !== givenBytes.length ||
      !timingSafeEqual(expectedBytes, givenBytes)) {
    return new Response("Invalid signature", { status: 401 });
  }
  // Signature verified. Persistence/enqueue for the sync worker is the
  // remaining activation step; until it exists, acknowledge the event.
  return new Response(
    JSON.stringify({ status: "received" }),
    { status: 200, headers: { "content-type": "application/json" } }
  );
};

export const config = { path: "/api/whoop/webhook" };
