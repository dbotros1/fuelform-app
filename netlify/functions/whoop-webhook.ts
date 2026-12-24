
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
