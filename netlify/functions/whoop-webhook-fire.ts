// FuelForm mock WHOOP — test webhook sender.
//
// POST /api/whoop/test/fire-webhook  { "url": "https://…/api/whoop/webhook" }
//
// Sends a signed mock WHOOP event to the target URL so the app's webhook
// receiver path can be exercised end to end without a real WHOOP account.
// Mock-only: the real WHOOP API has no equivalent endpoint — WHOOP itself
// sends webhooks to the URL registered in the developer dashboard.
//
// Signing mirrors the real WHOOP webhook scheme (see whoop-webhook.ts):
// HMAC-SHA256 of `${x-whoop-timestamp}.${rawBody}` with the client secret,
// hex digest in the `x-whoop-signature` header, timestamp (epoch millis)
// in `x-whoop-timestamp`. The mock secret is the MOCK_WHOOP_WEBHOOK_SECRET
// env var when set, otherwise "fuelform-mock-secret".
//
// Optional JSON body fields: event_type (default "recovery.updated").

import { createHmac } from "node:crypto";
import { generateDay, MOCK_USER_ID } from "./whoop-data";

const DEFAULT_WEBHOOK_SECRET = "fuelform-mock-secret";

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}

export default async (req: Request): Promise<Response> => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }

  let body: { url?: unknown; event_type?: unknown };
  try {
    body = (await req.json()) as { url?: unknown; event_type?: unknown };
  } catch {
    return json({ error: "invalid_json" }, 400);
  }

  const target = typeof body.url === "string" ? body.url : "";
  let targetUrl: URL;
  try {
    targetUrl = new URL(target);
    if (targetUrl.protocol !== "http:" && targetUrl.protocol !== "https:") {
      throw new Error("bad protocol");
    }
  } catch {
    return json({ error: "invalid_url" }, 400);
  }

  const eventType =
    typeof body.event_type === "string" && body.event_type
      ? body.event_type
      : "recovery.updated";

  // Build the resource from today's generated dataset so the payload is a
  // real-shaped record the receiver can process.
  const today = generateDay(new Date().toISOString().slice(0, 10));
  let resource: unknown = null;
  let resourceId: string | number | null = null;
  if (eventType.startsWith("recovery") && today.recoveries[0]) {
    resource = today.recoveries[0];
    resourceId = today.recoveries[0].cycle_id;
  } else if (eventType.startsWith("workout") && today.workouts[0]) {
    resource = today.workouts[0];
    resourceId = today.workouts[0].id;
  } else if (eventType.startsWith("sleep") && today.sleeps[0]) {
    resource = today.sleeps[0];
    resourceId = today.sleeps[0].id;
  } else if (today.recoveries[0]) {
    resource = today.recoveries[0];
    resourceId = today.recoveries[0].cycle_id;
  }

  const payload = {
    user_id: MOCK_USER_ID,
    event_type: eventType,
    resource_id: resourceId,
    resource,
    trace_id: `mock-trace-${Date.now()}`,
  };
  const rawBody = JSON.stringify(payload);
  const timestamp = String(Date.now());
  const secret = process.env.MOCK_WHOOP_WEBHOOK_SECRET ?? DEFAULT_WEBHOOK_SECRET;
  const signature = createHmac("sha256", secret)
    .update(`${timestamp}.${rawBody}`)
    .digest("hex");

  try {
    const res = await fetch(targetUrl.toString(), {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-whoop-signature": signature,
        "x-whoop-timestamp": timestamp,
      },
      body: rawBody,
    });
    return json({
      delivered: true,
      target: targetUrl.toString(),
      target_status: res.status,
      event_type: eventType,
      signature,
      timestamp,
    });
  } catch (err) {
    return json(
      { delivered: false, target: targetUrl.toString(), error: String(err) },
      502
    );
  }
};

export const config = { path: "/api/whoop/test/fire-webhook" };
