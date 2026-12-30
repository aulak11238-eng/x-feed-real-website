// Premium payment integration point.
// No charge is made by this code as shipped. Real checkout requires a chosen
// provider plus PAYMENT_PROVIDER, PAYMENT_SECRET_KEY and PAYMENT_PRICE_ID
// in Edge Function secrets, and a provider-specific session implementation.
import { createClient } from "npm:@supabase/supabase-js@2";
import { corsHeaders, env, json, requireUser } from "../_shared/http.ts";

function configured() {
  return Boolean(
    env("PAYMENT_PROVIDER") && env("PAYMENT_SECRET_KEY") && env("PAYMENT_PRICE_ID"),
  );
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const body = await req.json().catch(() => ({}));
  if (body?.mode === "status") {
    return json({
      configured: configured(),
      provider: env("PAYMENT_PROVIDER") || null,
      checkoutImplemented: false,
    });
  }

  const user = await requireUser(req, createClient);
  if (!user) return json({ error: "authentication_required" }, 401);
  if (!configured()) {
    return json({
      error: "provider_not_configured",
      message: "ยังไม่ได้เชื่อม payment provider จึงยังไม่มีการเรียกเก็บเงินจริง",
    }, 501);
  }

  // Deliberate stop point: do not invent a checkout for an unspecified provider.
  return json({
    error: "checkout_not_implemented_for_provider",
    provider: env("PAYMENT_PROVIDER"),
    message: "ต้อง implement checkout/webhook ของ provider ที่เลือกก่อนเปิดใช้จริง",
  }, 501);
});
