// Stripe webhook: the only path that grants/revokes Premium entitlement.
// verify_jwt=false in config.toml because Stripe sends no Supabase JWT;
// authenticity comes from the Stripe-Signature HMAC over the raw body.
import { createClient } from "npm:@supabase/supabase-js@2";
import { env, json, serviceClient } from "../_shared/http.ts";
import {
  stripeObjectId,
  stripeRequest,
  unixToIso,
  verifyStripeWebhook,
} from "../_shared/stripe.ts";

const DAY_MS = 24 * 60 * 60 * 1000;

async function refreshProfile(admin: any, userId: string) {
  const result = await admin.rpc("refresh_premium_profile", { p_user_id: userId });
  if (result.error) throw result.error;
}

async function userIdForCustomer(admin: any, customerId: string | null, metadata: any) {
  if (metadata?.supabase_user_id) return String(metadata.supabase_user_id);
  if (!customerId) return null;
  const row = await admin.from("premium_customers")
    .select("user_id").eq("stripe_customer_id", customerId).maybeSingle();
  if (row.error) throw row.error;
  return row.data?.user_id || null;
}

function subscriptionPeriod(sub: any) {
  const item = sub?.items?.data?.[0] || {};
  return {
    start: unixToIso(sub?.current_period_start || item.current_period_start),
    end: unixToIso(sub?.current_period_end || item.current_period_end),
    priceId: item.price?.id || null,
  };
}

async function upsertSubscription(admin: any, sub: any, eventId: string) {
  const customerId = stripeObjectId(sub.customer);
  const userId = await userIdForCustomer(admin, customerId, sub.metadata);
  if (!userId || !sub.id) return false;
  const period = subscriptionPeriod(sub);
  const cancelAtPeriodEnd = Boolean(sub.cancel_at_period_end || sub.cancel_at);
  const saved = await admin.from("premium_subscriptions").upsert({
    stripe_subscription_id: sub.id,
    user_id: userId,
    stripe_customer_id: customerId,
    stripe_price_id: period.priceId,
    status: sub.status || "incomplete",
    current_period_start: period.start,
    current_period_end: period.end,
    cancel_at_period_end: cancelAtPeriodEnd,
    canceled_at: unixToIso(sub.canceled_at),
    updated_at: new Date().toISOString(),
  }, { onConflict: "stripe_subscription_id" });
  if (saved.error) throw saved.error;

  const entitled = ["active", "trialing", "past_due"].includes(sub.status) ||
    (sub.status === "canceled" && period.end && Date.parse(period.end) > Date.now());
  const existing = await admin.from("premium_entitlements")
    .select("*").eq("user_id", userId).maybeSingle();
  if (existing.error) throw existing.error;
  const existingUntil = existing.data?.valid_until
    ? Date.parse(existing.data.valid_until)
    : 0;
  const periodUntil = period.end ? Date.parse(period.end) : 0;
  // Do not shorten a longer PromptPay pass when a subscription event arrives.
  const keepExisting = existing.data?.source === "stripe_promptpay" &&
    existingUntil > periodUntil && existingUntil > Date.now();
  if (!keepExisting) {
    const entitlement = await admin.from("premium_entitlements").upsert({
      user_id: userId,
      status: entitled
        ? (cancelAtPeriodEnd ? "canceled" : sub.status)
        : (sub.status === "canceled" ? "expired" : "inactive"),
      source: "stripe_subscription",
      valid_until: entitled ? period.end : (period.end || new Date().toISOString()),
      stripe_customer_id: customerId,
      stripe_subscription_id: sub.id,
      cancel_at_period_end: cancelAtPeriodEnd,
      last_event_id: eventId,
      updated_at: new Date().toISOString(),
    }, { onConflict: "user_id" });
    if (entitlement.error) throw entitlement.error;
  }
  await refreshProfile(admin, userId);
  return true;
}

async function grantPromptPay(admin: any, session: any, eventId: string) {
  if (session.payment_status !== "paid") return false;
  const row = await admin.from("premium_checkout_sessions")
    .select("*").eq("stripe_checkout_session_id", session.id).maybeSingle();
  if (row.error) throw row.error;
  const userId = row.data?.user_id || session.metadata?.supabase_user_id ||
    session.client_reference_id;
  if (!userId) return false;
  if (row.data?.entitlement_granted_at) return true;
  if (row.data && row.data.plan !== "promptpay_30d") return false;
  if (
    row.data?.amount_total != null && session.amount_total != null &&
    Number(row.data.amount_total) !== Number(session.amount_total)
  ) throw new Error("checkout_amount_mismatch");
  if (String(session.currency || "thb").toLowerCase() !== "thb") {
    throw new Error("checkout_currency_mismatch");
  }

  const existing = await admin.from("premium_entitlements")
    .select("*").eq("user_id", userId).maybeSingle();
  if (existing.error) throw existing.error;
  const existingUntil = existing.data?.valid_until
    ? Date.parse(existing.data.valid_until)
    : 0;
  const base = Math.max(Date.now(), existingUntil);
  const validUntil = new Date(base + 30 * DAY_MS).toISOString();
  const customerId = stripeObjectId(session.customer);
  const entitlement = await admin.from("premium_entitlements").upsert({
    user_id: userId,
    status: "active",
    source: "stripe_promptpay",
    valid_until: validUntil,
    stripe_customer_id: customerId,
    stripe_subscription_id: existing.data?.stripe_subscription_id || null,
    cancel_at_period_end: false,
    last_event_id: eventId,
    updated_at: new Date().toISOString(),
  }, { onConflict: "user_id" });
  if (entitlement.error) throw entitlement.error;

  const checkout = await admin.from("premium_checkout_sessions").upsert({
    stripe_checkout_session_id: session.id,
    user_id: userId,
    stripe_customer_id: customerId,
    plan: "promptpay_30d",
    status: session.status || "complete",
    payment_status: session.payment_status,
    amount_total: session.amount_total ?? row.data?.amount_total ?? null,
    currency: session.currency || "thb",
    stripe_payment_intent_id: stripeObjectId(session.payment_intent),
    entitlement_granted_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
  }, { onConflict: "stripe_checkout_session_id" });
  if (checkout.error) throw checkout.error;
  await refreshProfile(admin, userId);
  return true;
}

async function handleCheckout(admin: any, session: any, event: any) {
  const plan = session.metadata?.plan;
  const customerId = stripeObjectId(session.customer);
  const userId = session.metadata?.supabase_user_id || session.client_reference_id ||
    await userIdForCustomer(admin, customerId, session.metadata);
  if (userId) {
    const saved = await admin.from("premium_checkout_sessions").upsert({
      stripe_checkout_session_id: session.id,
      user_id: userId,
      stripe_customer_id: customerId,
      plan: plan === "promptpay_30d" ? "promptpay_30d" : "card_monthly",
      status: session.status || "complete",
      payment_status: session.payment_status || null,
      amount_total: session.amount_total ?? null,
      currency: session.currency || "thb",
      stripe_payment_intent_id: stripeObjectId(session.payment_intent),
      stripe_subscription_id: stripeObjectId(session.subscription),
      updated_at: new Date().toISOString(),
    }, { onConflict: "stripe_checkout_session_id" });
    if (saved.error) throw saved.error;
  }
  if (plan === "promptpay_30d" || session.mode === "payment") {
    return grantPromptPay(admin, session, event.id);
  }
  const subscriptionId = stripeObjectId(session.subscription);
  if (subscriptionId) {
    const sub = await stripeRequest(
      "GET",
      `/v1/subscriptions/${encodeURIComponent(subscriptionId)}`,
    );
    return upsertSubscription(admin, sub, event.id);
  }
  return false;
}

async function handleRefund(admin: any, object: any, event: any) {
  const paymentIntentId = stripeObjectId(object.payment_intent) ||
    (object.object === "payment_intent" ? object.id : null);
  if (!paymentIntentId) return false;
  const row = await admin.from("premium_checkout_sessions")
    .select("*").eq("stripe_payment_intent_id", paymentIntentId).maybeSingle();
  if (row.error) throw row.error;
  if (!row.data) return false;
  const fullyRefunded = object.amount_refunded != null && object.amount != null
    ? Number(object.amount_refunded) >= Number(object.amount)
    : object.status === "succeeded" || event.type === "charge.refunded";
  if (!fullyRefunded) return false;
  const entitlement = await admin.from("premium_entitlements")
    .select("*").eq("user_id", row.data.user_id).maybeSingle();
  if (entitlement.error) throw entitlement.error;
  if (entitlement.data?.source === "stripe_promptpay") {
    const updated = await admin.from("premium_entitlements").update({
      status: "refunded",
      valid_until: new Date().toISOString(),
      last_event_id: event.id,
      updated_at: new Date().toISOString(),
    }).eq("user_id", row.data.user_id);
    if (updated.error) throw updated.error;
    await refreshProfile(admin, row.data.user_id);
  }
  return true;
}

async function processEvent(admin: any, event: any): Promise<boolean> {
  const object = event.data?.object || {};
  switch (event.type) {
    case "checkout.session.completed":
    case "checkout.session.async_payment_succeeded":
      return handleCheckout(admin, object, event);
    case "checkout.session.async_payment_failed":
    case "checkout.session.expired": {
      const updated = await admin.from("premium_checkout_sessions").update({
        status: event.type.endsWith("expired") ? "expired" : "failed",
        payment_status: object.payment_status || "unpaid",
        updated_at: new Date().toISOString(),
      }).eq("stripe_checkout_session_id", object.id);
      if (updated.error) throw updated.error;
      return true;
    }
    case "customer.subscription.created":
    case "customer.subscription.updated":
    case "customer.subscription.deleted":
      return upsertSubscription(admin, object, event.id);
    case "invoice.paid":
    case "invoice.payment_failed": {
      const subscriptionId = stripeObjectId(
        object.subscription || object.parent?.subscription_details?.subscription,
      );
      if (!subscriptionId) return false;
      const sub = await stripeRequest(
        "GET",
        `/v1/subscriptions/${encodeURIComponent(subscriptionId)}`,
      );
      return upsertSubscription(admin, sub, event.id);
    }
    case "charge.refunded":
      return handleRefund(admin, object, event);
    default:
      return false;
  }
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const admin = serviceClient(createClient);
  if (!admin) return json({ error: "server_not_configured" }, 503);
  const secret = env("STRIPE_WEBHOOK_SECRET");
  if (!secret) return json({ error: "webhook_not_configured" }, 503);

  const rawBody = await req.text();
  let event: any;
  try {
    event = await verifyStripeWebhook(
      rawBody,
      req.headers.get("Stripe-Signature") || "",
      secret,
    );
  } catch {
    return json({ error: "invalid_signature" }, 400);
  }
  if (!event?.id || !event?.type) return json({ error: "invalid_event" }, 400);

  const objectId = event.data?.object?.id || null;
  const claim = await admin.from("payment_events").insert({
    stripe_event_id: event.id,
    event_type: event.type,
    livemode: Boolean(event.livemode),
    stripe_object_id: objectId,
    processing_status: "processing",
  }).select("stripe_event_id").maybeSingle();

  if (claim.error) {
    const existing = await admin.from("payment_events")
      .select("processing_status,attempts").eq("stripe_event_id", event.id).maybeSingle();
    if (existing.error || !existing.data) {
      return json({ error: "event_claim_failed" }, 500);
    }
    if (existing.data.processing_status === "processed" ||
        existing.data.processing_status === "ignored") {
      return json({ received: true, duplicate: true });
    }
    const retry = await admin.from("payment_events").update({
      processing_status: "processing",
      attempts: Number(existing.data.attempts || 1) + 1,
      error_message: null,
      updated_at: new Date().toISOString(),
    }).eq("stripe_event_id", event.id)
      .in("processing_status", ["failed", "processing"]);
    if (retry.error) return json({ error: "event_claim_failed" }, 500);
  }

  try {
    const handled = await processEvent(admin, event);
    const done = await admin.from("payment_events").update({
      processing_status: handled ? "processed" : "ignored",
      processed_at: new Date().toISOString(),
      error_message: null,
      updated_at: new Date().toISOString(),
    }).eq("stripe_event_id", event.id);
    if (done.error) throw done.error;
    return json({ received: true, handled });
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    await admin.from("payment_events").update({
      processing_status: "failed",
      error_message: message.slice(0, 500),
      updated_at: new Date().toISOString(),
    }).eq("stripe_event_id", event.id);
    console.error("stripe-webhook failed", event.type, message);
    return json({ error: "webhook_processing_failed" }, 500);
  }
});
