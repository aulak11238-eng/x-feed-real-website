// AI provider integration point (OpenAI-compatible chat completions).
// Required secrets before real AI works: AI_PROVIDER_URL, AI_API_KEY, AI_MODEL.
// This is intentionally separate from the local feed assistant in index.html.
import { createClient } from "npm:@supabase/supabase-js@2";
import { corsHeaders, env, json, requireUser } from "../_shared/http.ts";

function configured() {
  return Boolean(env("AI_PROVIDER_URL") && env("AI_API_KEY") && env("AI_MODEL"));
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const body = await req.json().catch(() => ({}));
  if (body?.mode === "status") {
    return json({ configured: configured(), provider: "openai-compatible" });
  }

  const user = await requireUser(req, createClient);
  if (!user) return json({ error: "authentication_required" }, 401);
  if (!configured()) {
    return json({
      error: "provider_not_configured",
      message: "ยังไม่ได้เชื่อม AI provider ใน Supabase Edge Function secrets",
    }, 501);
  }

  const prompt = String(body?.prompt ?? "").trim().slice(0, 4000);
  if (!prompt) return json({ error: "prompt_required" }, 400);
  const context = String(body?.context ?? "").slice(0, 8000);

  const base = env("AI_PROVIDER_URL").replace(/\/+$/, "");
  const url = base.endsWith("/chat/completions") ? base : `${base}/chat/completions`;
  const response = await fetch(url, {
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
    }),
  });

  const data = await response.json().catch(() => ({}));
  if (!response.ok) {
    return json({ error: "provider_error", status: response.status }, 502);
  }
  const text = data?.choices?.[0]?.message?.content;
  if (typeof text !== "string" || !text.trim()) {
    return json({ error: "provider_empty_response" }, 502);
  }
  return json({ ok: true, text: text.slice(0, 12000), model: env("AI_MODEL") });
});
