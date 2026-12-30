// One-time Web Push bootstrap.
//
// An admin (public.user_roles.role = 'admin') clicks one button in Settings.
// This function generates the VAPID key pair and the webhook secret on the
// server and stores them through the service-role-only
// store_push_bootstrap() RPC. The private key and webhook secret are never
// returned to the browser, never logged, and never written to the repo.
//
// The store is locked after the first success: later calls return the
// existing public key with created=false and cannot rotate the keys. There
// is deliberately no client-callable rotation endpoint.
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
} from "../_shared/http.ts";

// Status/bootstrap bodies are tiny ({mode, subject}); cap before parsing.
const MAX_BODY_BYTES = 16 * 1024;

function envConfigured() {
  return Boolean(env("VAPID_PUBLIC_KEY") && env("VAPID_PRIVATE_KEY") && env("VAPID_SUBJECT"));
}

function validSubject(value: unknown): string {
  const subject = String(value ?? "").trim().slice(0, 300);
  if (/^mailto:[^\s@]+@[^\s@]+$/.test(subject)) return subject;
  try {
    const url = new URL(subject);
    if (url.protocol === "https:") return url.toString();
  } catch {
    // fall through
  }
  return "";
}

function randomSecret(): string {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function handle(req: Request): Promise<Response> {
  const gate = corsGate(req);
  if (gate) return gate;
  if (req.method !== "POST") {
    return json(req, { error: "method_not_allowed" }, 405);
  }

  const body = await readJsonBody(req, MAX_BODY_BYTES);
  if (body === null) return payloadTooLarge(req);
  const mode = String(body?.mode ?? "status");

  const user = await requireUser(req, createClient);
  if (!user) return json(req, { error: "authentication_required" }, 401);

  const admin = serviceClient(createClient);
  if (!admin) return json(req, { error: "service_not_configured" }, 501);

  const adminUser = await isAdmin(admin, user.id);
  const stored = await loadPushPrivateConfig(admin);

  if (mode === "status") {
    if (stored) {
      return json(req, {
        configured: true,
        source: "bootstrap",
        vapidPublicKey: stored.vapid_public_key,
        configuredAt: stored.configured_at,
        isAdmin: adminUser,
        canBootstrap: false,
      });
    }
    if (envConfigured()) {
      return json(req, {
        configured: true,
        source: "env",
        vapidPublicKey: env("VAPID_PUBLIC_KEY"),
        isAdmin: adminUser,
        canBootstrap: false,
      });
    }
    return json(req, {
      configured: false,
      source: null,
      vapidPublicKey: null,
      isAdmin: adminUser,
      canBootstrap: adminUser,
    });
  }

  if (mode !== "bootstrap") return json(req, { error: "unknown_mode" }, 400);
  if (!adminUser) return json(req, { error: "admin_role_required" }, 403);

  if (stored) {
    return json(req, {
      ok: true,
      created: false,
      configured: true,
      source: "bootstrap",
      vapidPublicKey: stored.vapid_public_key,
      configuredAt: stored.configured_at,
    });
  }
  if (envConfigured()) {
    // Do not create a second, conflicting key pair next to env secrets.
    return json(req, {
      ok: true,
      created: false,
      configured: true,
      source: "env",
      vapidPublicKey: env("VAPID_PUBLIC_KEY"),
    });
  }

  const subject = validSubject(body?.subject) || validSubject(env("VAPID_SUBJECT"));
  if (!subject) {
    return json(req, {
      error: "subject_required",
      message: "ต้องมี VAPID subject เป็น https URL ของเว็บหรือ mailto: ของผู้ดูแล",
    }, 400);
  }
  const supabaseUrl = env("SUPABASE_URL").replace(/\/+$/, "");
  if (!/^https:\/\/[a-z0-9-]+\.supabase\.co$/i.test(supabaseUrl)) {
    return json(req, { error: "service_not_configured" }, 501);
  }

  const keys = webpush.generateVAPIDKeys();
  const { data, error } = await admin.rpc("store_push_bootstrap", {
    p_vapid_public_key: keys.publicKey,
    p_vapid_private_key: keys.privateKey,
    p_vapid_subject: subject,
    p_push_webhook_secret: randomSecret(),
    p_push_function_url: `${supabaseUrl}/functions/v1/send-push`,
    p_configured_by: user.id,
  });
  if (error) {
    console.error("push-bootstrap store failed", error.message ?? "unknown");
    return json(req, {
      error: "bootstrap_failed",
      message: "ตั้งค่า Web Push ไม่สำเร็จ กรุณาลองอีกครั้งหรือตรวจ log ฝั่งเซิร์ฟเวอร์",
    }, 500);
  }
  return json(req, {
    ok: true,
    created: Boolean(data?.created),
    configured: true,
    source: "bootstrap",
    vapidPublicKey: data?.vapid_public_key ?? null,
    configuredAt: data?.configured_at ?? null,
  });
}

Deno.serve(async (req) => {
  try {
    return await handle(req);
  } catch (error) {
    return internalError(req, "push-bootstrap failed", error);
  }
});
