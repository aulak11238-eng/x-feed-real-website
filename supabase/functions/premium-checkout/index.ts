// Stripe Premium checkout + customer portal.
// Card = recurring monthly subscription. PromptPay = one-time 30-day pass
// because Stripe PromptPay cannot save a payment method or auto-charge.
// Entitlement is granted only by stripe-webhook after signature verification.
import { createClient } from "npm:@supabase/supabase-js@2";
import {
  corsGate,
  internalError,
  json,
  payloadTooLarge,
  readJsonBody,
  requireUser,
  serviceClient,
} from "../_shared/http.ts";

// Checkout/portal/status bodies are tiny ({mode, plan}); cap before parsing.
const MAX_BODY_BYTES = 16 * 1024;
import {
  lineItemForPlan,
  PremiumPlan,
  siteUrl,
  stripeConfigured,
  stripePriceSummary,
  stripeRequest,
} from "../_shared/stripe.ts";

async function statusPayload(admin: any, user: any | null) {
  const configured = stripeConfigured();
  let prices: any = null;
  let priceError = "";
  if (configured) {
    try {
      const [card, promptpay] = await Promise.all([
        stripePriceSummary("card_monthly"),
        stripePriceSummary("promptpay_30d"),
      ]);
      prices = { card_monthly: card, promptpay_30d: promptpay };
      if (
        !card.active || !promptpay.active || card.currency !== "thb" ||
        promptpay.currency !== "thb" || card.amount < 1000 ||
        promptpay.amount < 1000
      ) priceError = "price_not_ready";
    } catch {
      priceError = "price_lookup_failed";
    }
  }
  let entitlement = null;
  let subscription = null;
  if (admin && user) {
    const [entResult, subResult] = await Promise.all([
      admin.from("premium_entitlements").select("*").eq("user_id", user.id).maybeSingle(),
      admin.from("premium_subscriptions").select("*").eq("user_id", user.id)
        .order("updated_at", { ascending: false }).limit(1).maybeSingle(),
    ]);
    entitlement = entResult.data || null;
    subscription = subResult.data || null;
  }
  return {
    configured: configured && !priceError,
    provider: "stripe",
    checkoutImplemented: true,
    prices,
    priceError: priceError || null,
    entitlement,
    subscription,
  };
}

async function ensureCustomer(admin: any, user: any): Promise<string> {
  const existing = await admin.from("premium_customers")
    .select("stripe_customer_id").eq("user_id", user.id).maybeSingle();
  if (existing.error) throw existing.error;
  if (existing.data?.stripe_customer_id) return existing.data.stripe_customer_id;

  const customer = await stripeRequest("POST", "/v1/customers", {
    email: user.email || undefined,
    metadata: { supabase_user_id: user.id, app: "x-feed-real-website" },
  }, `xfeed-customer-${user.id}`);
  const saved = await admin.from("premium_customers").upsert({
    user_id: user.id,
    stripe_customer_id: customer.id,
    email: user.email || null,
    updated_at: new Date().toISOString(),
  }, { onConflict: "user_id" }).select("stripe_customer_id").single();
  if (saved.error) throw saved.error;
  return saved.data.stripe_customer_id;
}

async function handle(req: Request): Promise<Response> {
  const gate = corsGate(req);
  if (gate) return gate;
  if (req.method !== "POST") {
    return json(req, { error: "method_not_allowed" }, 405);
  }

  const body = await readJsonBody(req, MAX_BODY_BYTES);
  if (body === null) return payloadTooLarge(req);
  const mode = String(body?.mode || "status");
  const admin = serviceClient(createClient);
  const user = await requireUser(req, createClient);

  if (mode === "status") {
    if (!admin) {
      return json(req, {
        configured: false,
        provider: "stripe",
        checkoutImplemented: true,
        prices: null,
        entitlement: null,
        subscription: null,
      });
    }
    return json(req, await statusPayload(admin, user));
  }

  if (!user) return json(req, { error: "authentication_required" }, 401);
  if (!admin) return json(req, { error: "server_not_configured" }, 503);
  if (!stripeConfigured()) {
    return json(req, {
      error: "provider_not_configured",
      message: "ผู้ดูแลยังไม่ได้ตั้งค่า Stripe และราคา Premium จึงยังไม่มีการเรียกเก็บเงิน",
    }, 501);
  }

  try {
    if (mode === "portal" || mode === "cancel") {
      const customerRow = await admin.from("premium_customers")
        .select("stripe_customer_id").eq("user_id", user.id).maybeSingle();
      if (customerRow.error) throw customerRow.error;
      if (!customerRow.data?.stripe_customer_id) {
        return json(req, { error: "stripe_customer_not_found" }, 404);
      }
      let flowData: any = undefined;
      if (mode === "cancel") {
        const sub = await admin.from("premium_subscriptions")
          .select("stripe_subscription_id,status").eq("user_id", user.id)
          .in("status", ["active", "trialing", "past_due"])
          .order("updated_at", { ascending: false }).limit(1).maybeSingle();
        if (sub.error) throw sub.error;
        if (!sub.data?.stripe_subscription_id) {
          return json(req, { error: "active_subscription_not_found" }, 404);
        }
        flowData = {
          type: "subscription_cancel",
          subscription_cancel: { subscription: sub.data.stripe_subscription_id },
        };
      }
      const portal = await stripeRequest("POST", "/v1/billing_portal/sessions", {
        customer: customerRow.data.stripe_customer_id,
        return_url: `${siteUrl()}#/premium`,
        flow_data: flowData,
      });
      return json(req, { url: portal.url });
    }

    if (mode !== "checkout") return json(req, { error: "invalid_mode" }, 400);
    const plan = String(body?.plan || "") as PremiumPlan;
    if (plan !== "card_monthly" && plan !== "promptpay_30d") {
      return json(req, { error: "invalid_plan" }, 400);
    }

    const entitlement = await admin.from("premium_entitlements")
      .select("*").eq("user_id", user.id).maybeSingle();
    if (entitlement.error) throw entitlement.error;
    const activeUntil = entitlement.data?.valid_until
      ? Date.parse(entitlement.data.valid_until)
      : 0;
    if (
      plan === "card_monthly" && entitlement.data?.source === "stripe_subscription" &&
      activeUntil > Date.now() &&
      ["active", "trialing", "past_due", "canceled"].includes(entitlement.data.status)
    ) {
      return json(req, {
        error: "subscription_already_active",
        message: "คุณมี Premium รายเดือนอยู่แล้ว ใช้ปุ่มจัดการการชำระเงินแทน",
      }, 409);
    }

    const summary = await stripePriceSummary(plan);
    if (!summary.active || summary.currency !== "thb" || summary.amount < 1000) {
      return json(req, { error: "price_not_ready" }, 501);
    }
    if (plan === "card_monthly" && summary.priceId && summary.interval !== "month") {
      return json(req, { error: "recurring_price_required" }, 501);
    }
    if (plan === "promptpay_30d" && summary.priceId && summary.interval) {
      return json(req, { error: "one_time_price_required" }, 501);
    }

    const customerId = await ensureCustomer(admin, user);
    const metadata = {
      supabase_user_id: user.id,
      app: "x-feed-real-website",
      plan,
    };
    const session = await stripeRequest("POST", "/v1/checkout/sessions", {
      mode: plan === "card_monthly" ? "subscription" : "payment",
      customer: customerId,
      client_reference_id: user.id,
      payment_method_types: [plan === "card_monthly" ? "card" : "promptpay"],
      line_items: [lineItemForPlan(plan, summary)],
      success_url: `${siteUrl()}#/premium?checkout=success&session_id={CHECKOUT_SESSION_ID}`,
      cancel_url: `${siteUrl()}#/premium?checkout=canceled`,
      metadata,
      ...(plan === "card_monthly"
        ? { subscription_data: { metadata } }
        : { payment_intent_data: { metadata } }),
    });

    const saved = await admin.from("premium_checkout_sessions").upsert({
      stripe_checkout_session_id: session.id,
      user_id: user.id,
      stripe_customer_id: customerId,
      plan,
      status: session.status || "open",
      payment_status: session.payment_status || null,
      amount_total: session.amount_total ?? summary.amount,
      currency: session.currency || "thb",
      stripe_payment_intent_id: typeof session.payment_intent === "string"
        ? session.payment_intent
        : session.payment_intent?.id || null,
      stripe_subscription_id: typeof session.subscription === "string"
        ? session.subscription
        : session.subscription?.id || null,
      expires_at: session.expires_at
        ? new Date(session.expires_at * 1000).toISOString()
        : null,
      updated_at: new Date().toISOString(),
    }, { onConflict: "stripe_checkout_session_id" });
    if (saved.error) throw saved.error;

    return json(req, { url: session.url, sessionId: session.id, plan });
  } catch (error) {
    console.error("premium-checkout failed", error instanceof Error ? error.message : error);
    return json(req, {
      error: "stripe_checkout_failed",
      message: "สร้างหน้าชำระเงินไม่สำเร็จ กรุณาลองอีกครั้งหรือติดต่อผู้ดูแล",
    }, 502);
  }
}

Deno.serve(async (req) => {
  try {
    return await handle(req);
  } catch (error) {
    return internalError(req, "premium-checkout failed", error);
  }
});
