import { createClient } from "npm:@supabase/supabase-js@2.49.4";
import webpush from "npm:web-push@3.6.7";

const database = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false } },
);
const allowed = new Set([
  "fcm.googleapis.com",
  "updates.push.services.mozilla.com",
  "web.push.apple.com",
]);
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
Deno.serve(async (request) => {
  const key = request.headers.get("x-wasl-hook");
  if (request.method !== "POST" || !key || !/^[a-f0-9]{64}$/.test(key)) return new Response(null, { status: 403 });
  const body = await request.json().catch(() => null);
  if (typeof body?.id !== "string" || !uuid.test(body.id)) return new Response(null, { status: 400 });
  const { data, error } = await database.rpc("wasl_push_delivery", { hook_key: key, message_id: body.id });
  if (error) return new Response(null, { status: 503 });
  if (!data) return new Response(null, { status: 403 });
  for (let offset = 0; offset < data.devices.length; offset += 10) {
    await Promise.allSettled(data.devices.slice(offset, offset + 10).map(async device => {
      const endpoint = new URL(device.endpoint);
      if (!allowed.has(endpoint.hostname) || endpoint.protocol !== "https:" ||
        endpoint.port || endpoint.username || endpoint.password) return;
      try {
        await webpush.sendNotification({
          endpoint: device.endpoint,
          keys: { p256dh: device.p256dh, auth: device.auth_key },
        }, JSON.stringify({ kind: "message" }), {
          TTL: 120,
          timeout: 5000,
          vapidDetails: {
            subject: "https://alhammedy65-boop.github.io/wasl-chat/",
            publicKey: data.publicKey,
            privateKey: data.privateKey,
          },
        });
      } catch (failure) {
        if (failure.statusCode === 404 || failure.statusCode === 410) {
          await database.from("wasl_push_devices").delete().eq("user_id", device.user_id).eq("endpoint", device.endpoint);
        }
      }
    }));
  }
  return new Response(null, { status: 204 });
});
