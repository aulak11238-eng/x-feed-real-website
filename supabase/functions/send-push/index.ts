// Web Push sender.
//
// Config resolution order:
// 1. The private bootstrap row (public.app_private_config), read through the
//    service-role-only get_push_private_config() RPC. This is the normal
//    path: an admin bootstraps once from Settings and no human ever sees or
//    types the VAPID private key / webhook secret.
// 2. Edge Function environment secrets (VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY,
//    VAPID_SUBJECT, PUSH_WEBHOOK_SECRET) as a legacy/operator fallback.
//
// SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY are provided by Supabase.
// Private material is never returned to clients or logged; the status mode
// exposes only `configured`, the source, and the VAPID public key.
import { createClient } from "npm:@supabase/supabase-js@2";
import webpush from "npm:web-push@3";
import {
  corsGate,
  env,
  internalError,
  isAdmin,
  json,
  loadPushPrivateConfig,
  payloadTooLarge,
  readJsonBody,
  requireUser,
  serviceClient,
  timingSafeEqual,
} from "../_shared/http.ts";

// Status/test/webhook bodies are tiny; cap before parsing. Database
// trigger/cron calls send no Origin header and are unaffected by CORS.
const MAX_BODY_BYTES = 16 * 1024;

type PushConfig = {
  publicKey: string;
  privateKey: string;
  subject: string;
  webhookSecret: string;
  source: "bootstrap" | "env";
};

async function loadConfig(admin: any): Promise<PushConfig | null> {
  const stored = await loadPushPrivateConfig(admin);
  if (stored?.vapid_public_key && stored?.vapid_private_key && stored?.vapid_subject) {
    return {
      publicKey: stored.vapid_public_key,
      privateKey: stored.vapid_private_key,
      subject: stored.vapid_subject,
      webhookSecret: stored.push_webhook_secret ?? "",
      source: "bootstrap",
    };
  }
  if (env("VAPID_PUBLIC_KEY") && env("VAPID_PRIVATE_KEY") && env("VAPID_SUBJECT")) {
    return {
      publicKey: env("VAPID_PUBLIC_KEY"),
      privateKey: env("VAPID_PRIVATE_KEY"),
      subject: env("VAPID_SUBJECT"),
      webhookSecret: env("PUSH_WEBHOOK_SECRET"),
      source: "env",
    };
  }
  return null;
}

async function sendToUser(admin: any, userId: string, payload: Record<string, unknown>) {
  const { data: subs, error } = await admin
    .from("push_subscriptions")
    .select("id, endpoint, p256dh, auth")
    .eq("user_id", userId)
    .eq("enabled", true);
  if (error) throw error;

  let sent = 0;
  let removed = 0;
  const failures: string[] = [];
  for (const sub of subs ?? []) {
    try {
      await webpush.sendNotification(
        { endpoint: sub.endpoint, keys: { p256dh: sub.p256dh, auth: sub.auth } },
        JSON.stringify(payload),
        { TTL: 60 * 60 * 24 },
      );
      sent++;
      await admin.from("push_subscriptions")
        .update({ last_success_at: new Date().toISOString() }).eq("id", sub.id);
    } catch (err: any) {
      const status = Number(err?.statusCode ?? err?.status ?? 0);
      if (status === 404 || status === 410) {
        removed++;
        await admin.from("push_subscriptions").delete().eq("id", sub.id);
      } else {
        failures.push(status ? `http_${status}` : "delivery_error");
        await admin.from("push_subscriptions")
          .update({ last_failure_at: new Date().toISOString() }).eq("id", sub.id);
      }
    }
  }
  return { subscriptions: subs?.length ?? 0, sent, removed, failures };
}

async function processOutbox(admin: any, notificationId?: string) {
  // Atomic claim (FOR UPDATE SKIP LOCKED in the RPC) prevents the trigger,
  // the cron poller, and a manual run from sending the same row twice.
  const { data: rows, error } = await admin.rpc("claim_push_outbox", {
    p_limit: 50,
    p_notification_id: notificationId ?? null,
  });
  if (error) throw error;

  const results = [];
  for (const row of rows ?? []) {
    try {
      const result = await sendToUser(admin, row.user_id, row.payload ?? {});
      const status = result.subscriptions === 0
        ? "skipped"
        : result.sent > 0
        ? "sent"
        : "failed";
      const attempts = Number(row.attempts ?? 1);
      const backoffMinutes = Math.min(60, 2 ** attempts);
      await admin.from("push_outbox").update({
        status,
        processed_at: new Date().toISOString(),
        claimed_at: null,
        next_attempt_at: status === "failed" && attempts < 5
          ? new Date(Date.now() + backoffMinutes * 60_000).toISOString()
          : null,
        last_error: result.failures.join("; ").slice(0, 500) || null,
      }).eq("id", row.id);
      results.push({ id: row.id, status, ...result });
    } catch (err) {
      // Detail stays in server logs; push_outbox.last_error is owner-readable.
      console.error(
        "send-push outbox row failed",
        err instanceof Error ? err.message : "unknown_error",
      );
      const attempts = Number(row.attempts ?? 1);
      await admin.from("push_outbox").update({
        status: "failed",
        processed_at: new Date().toISOString(),
        claimed_at: null,
        next_attempt_at: attempts < 5
          ? new Date(Date.now() + Math.min(60, 2 ** attempts) * 60_000).toISOString()
          : null,
        last_error: "push_processing_failed",
      }).eq("id", row.id);
      results.push({ id: row.id, status: "failed" });
    }
  }
  return results;
}

async function handle(req: Request): Promise<Response> {
  const gate = corsGate(req);
  if (gate) return gate;
  if (req.method !== "POST") {
    return json(req, { error: "method_not_allowed" }, 405);
  }

  const body = await readJsonBody(req, MAX_BODY_BYTES);
  if (body === null) return payloadTooLarge(req);
  const admin = serviceClient(createClient);
  const config = await loadConfig(admin);

  if (body?.mode === "status") {
    return json(req, {
      configured: Boolean(config),
      provider: "web-push-vapid",
      source: config?.source ?? null,
      vapidPublicKey: config?.publicKey ?? null,
    });
  }
  if (!config) {
    return json(req, {
      error: "provider_not_configured",
      message: "ยังไม่ได้ตั้งค่า Web Push ให้ผู้ดูแล (admin) กดตั้งค่าอัตโนมัติใน Settings ก่อน",
    }, 501);
  }
  if (!admin) return json(req, { error: "service_not_configured" }, 501);

  webpush.setVapidDetails(config.subject, config.publicKey, config.privateKey);

  const isWebhook = Boolean(
    config.webhookSecret &&
      timingSafeEqual(req.headers.get("x-webhook-secret") ?? "", config.webhookSecret),
  );

  try {
    if (body?.mode === "test") {
      const user = await requireUser(req, createClient);
      if (!user) return json(req, { error: "authentication_required" }, 401);
      const result = await sendToUser(admin, user.id, {
        title: "X Feed",
        body: "ทดสอบ Web Push จากเซิร์ฟเวอร์สำเร็จ",
        url: "./#/notifications",
        tag: "xfeed-test",
      });
      return json(req, { ok: result.sent > 0, ...result });
    }

    if (body?.mode === "notification" || body?.mode === "process_outbox") {
      // Database trigger/cron uses the webhook secret; an admin may also run
      // the drain manually with their own JWT. Nobody else can.
      let allowed = isWebhook;
      if (!allowed) {
        const user = await requireUser(req, createClient);
        allowed = Boolean(user && await isAdmin(admin, user.id));
      }
      if (!allowed) return json(req, { error: "webhook_secret_or_admin_required" }, 401);
      const results = await processOutbox(
        admin,
        typeof body.notification_id === "string" ? body.notification_id : undefined,
      );
      return json(req, { ok: true, results });
    }

    if (body?.mode === "user" && typeof body.user_id === "string") {
      if (!isWebhook) return json(req, { error: "webhook_secret_required" }, 401);
      const result = await sendToUser(admin, body.user_id, {
        title: String(body.title ?? "X Feed").slice(0, 120),
        body: String(body.body ?? "มีการแจ้งเตือนใหม่").slice(0, 500),
        url: String(body.url ?? "./#/notifications").slice(0, 500),
        tag: String(body.tag ?? "xfeed-notification").slice(0, 120),
      });
      return json(req, { ok: result.sent > 0, ...result });
    }

    return json(req, { error: "unknown_mode" }, 400);
  } catch (err) {
    console.error(
      "send-push failed",
      err instanceof Error ? err.message : "unknown_error",
    );
    return json(req, {
      error: "push_failed",
      message: "ส่ง Web Push ไม่สำเร็จ กรุณาลองอีกครั้ง",
    }, 500);
  }
}

Deno.serve(async (req) => {
  try {
    return await handle(req);
  } catch (error) {
    return internalError(req, "send-push failed", error);
  }
});
