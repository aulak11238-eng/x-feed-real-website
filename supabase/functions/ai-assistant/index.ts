// AI provider integration point (OpenAI-compatible chat completions).
// Required secrets before real AI works: AI_PROVIDER_URL, AI_API_KEY, AI_MODEL.
// This is intentionally separate from the local feed assistant in index.html.
//
// Abuse control is server-side and fail-closed: every non-status request
// must pass public.consume_ai_rate_limit() (service-role-only RPC, per-user
// sliding windows in Postgres) before the provider is called. If the limiter
// cannot be reached, the provider is not called. Optional env overrides:
// AI_RATE_LIMIT_PER_MINUTE (default 10), AI_RATE_LIMIT_PER_DAY (default 200);
// the RPC clamps both to sane bounds.
import { createClient } from "npm:@supabase/supabase-js@2";
import {
  corsGate,
  env,
  internalError,
  json,
  payloadTooLarge,
  readJsonBody,
  readResponseJson,
  requireUser,
  serviceClient,
} from "../_shared/http.ts";

// prompt (4000 chars) + context (8000 chars) of Thai UTF-8 is ~36KB;
// 64KB leaves headroom without letting callers buffer megabytes.
const MAX_BODY_BYTES = 64 * 1024;
const MAX_PROVIDER_RESPONSE_BYTES = 256 * 1024;

function configured() {
  return Boolean(env("AI_PROVIDER_URL") && env("AI_API_KEY") && env("AI_MODEL"));
}

function rateLimit(name: string, fallback: number): number {
  const raw = Number(env(name));
  return Number.isInteger(raw) && raw > 0 ? raw : fallback;
}

async function handle(req: Request): Promise<Response> {
  const gate = corsGate(req);
  if (gate) return gate;
  if (req.method !== "POST") {
    return json(req, { error: "method_not_allowed" }, 405);
  }

  const body = await readJsonBody(req, MAX_BODY_BYTES);
  if (body === null) return payloadTooLarge(req);
  if (body?.mode === "status") {
    return json(req, { configured: configured(), provider: "openai-compatible" });
  }

  const user = await requireUser(req, createClient);
  if (!user) return json(req, { error: "authentication_required" }, 401);
  if (!configured()) {
    return json(req, {
      error: "provider_not_configured",
      message: "ยังไม่ได้เชื่อม AI provider ใน Supabase Edge Function secrets",
    }, 501);
  }

  const prompt = String(body?.prompt ?? "").trim().slice(0, 4000);
  if (!prompt) return json(req, { error: "prompt_required" }, 400);
  const context = String(body?.context ?? "").slice(0, 8000);

  const admin = serviceClient(createClient);
  if (!admin) return json(req, { error: "server_not_configured" }, 503);
  const limit = await admin.rpc("consume_ai_rate_limit", {
    p_user_id: user.id,
    p_limit_per_minute: rateLimit("AI_RATE_LIMIT_PER_MINUTE", 10),
    p_limit_per_day: rateLimit("AI_RATE_LIMIT_PER_DAY", 200),
  });
  if (limit.error || !limit.data) {
    // Fail closed: never spend provider quota when the limiter is down.
    console.error(
      "ai-assistant rate limit check failed",
      limit.error?.message ?? "empty_result",
    );
    return json(req, { error: "rate_limit_unavailable" }, 503);
  }
  if (limit.data.allowed !== true) {
    const retryAfter = Math.max(
      1,
      Math.min(86400, Number(limit.data.retry_after_seconds) || 60),
    );
    return json(req, {
      error: "rate_limited",
      message: "ใช้ AI บ่อยเกินไป กรุณารอสักครู่แล้วลองอีกครั้ง",
      retryAfterSeconds: retryAfter,
    }, 429, { "Retry-After": String(retryAfter) });
  }

  const base = env("AI_PROVIDER_URL").replace(/\/+$/, "");
  const url = base.endsWith("/chat/completions") ? base : `${base}/chat/completions`;
  let response: Response;
  try {
    response = await fetch(url, {
      method: "POST",
      signal: AbortSignal.timeout(60000),
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${env("AI_API_KEY")}`,
      },
      body: JSON.stringify({
        model: env("AI_MODEL"),
        messages: [
          {
            role: "system",
            content:
              "You are an assistant inside a small X-like feed website. Answer in Thai unless asked otherwise. Do not claim to be Grok or X.",
          },
          ...(context ? [{ role: "user", content: `Feed context:\n${context}` }] : []),
          { role: "user", content: prompt },
        ],
        temperature: 0.7,
        max_tokens: 2000,
      }),
    });
  } catch {
    return json(req, { error: "provider_unreachable" }, 502);
  }

  const data = await readResponseJson(response, MAX_PROVIDER_RESPONSE_BYTES);
  if (!response.ok) {
    return json(req, { error: "provider_error", status: response.status }, 502);
  }
  const text = data?.choices?.[0]?.message?.content;
  if (typeof text !== "string" || !text.trim()) {
    return json(req, { error: "provider_empty_response" }, 502);
  }
  return json(req, { ok: true, text: text.slice(0, 12000), model: env("AI_MODEL") });
}

Deno.serve(async (req) => {
  try {
    return await handle(req);
  } catch (error) {
    return internalError(req, "ai-assistant failed", error);
  }
});
