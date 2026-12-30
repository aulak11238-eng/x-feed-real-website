import { env, readResponseJson } from "./http.ts";

export type PremiumPlan = "card_monthly" | "promptpay_30d";

export function stripeSecretKey(): string {
  return env("STRIPE_SECRET_KEY");
}

export function premiumAmountSatang(): number {
  const raw = Number(env("STRIPE_PREMIUM_AMOUNT_SATANG"));
  return Number.isInteger(raw) && raw >= 1000 ? raw : 0;
}

export function premiumPriceId(plan: PremiumPlan): string {
  return plan === "card_monthly"
    ? env("STRIPE_PRICE_ID")
    : env("STRIPE_PROMPTPAY_PRICE_ID");
}

export function stripeConfigured(): boolean {
  return Boolean(
    stripeSecretKey() &&
      (premiumPriceId("card_monthly") || premiumAmountSatang()) &&
      (premiumPriceId("promptpay_30d") || premiumAmountSatang()),
  );
}

export function siteUrl(): string {
  const configured = env("XFEED_SITE_URL") || env("SITE_URL");
  return (configured || "https://aulak11238-eng.github.io/x-feed-real-website/")
    .replace(/\/?$/, "/");
}

function encodeForm(value: unknown, prefix: string, out: URLSearchParams) {
  if (value === undefined || value === null) return;
  if (Array.isArray(value)) {
    value.forEach((item, index) => encodeForm(item, `${prefix}[${index}]`, out));
    return;
  }
  if (typeof value === "object") {
    Object.entries(value as Record<string, unknown>).forEach(([key, item]) =>
      encodeForm(item, prefix ? `${prefix}[${key}]` : key, out)
    );
    return;
  }
  out.append(prefix, String(value));
}

export async function stripeRequest(
  method: "GET" | "POST",
  path: string,
  params?: Record<string, unknown>,
  idempotencyKey?: string,
): Promise<any> {
  const key = stripeSecretKey();
  if (!key) throw new Error("stripe_not_configured");
  const headers: Record<string, string> = {
    Authorization: `Bearer ${key}`,
  };
  let url = `https://api.stripe.com${path}`;
  let body: URLSearchParams | undefined;
  if (method === "GET" && params) {
    const query = new URLSearchParams();
    encodeForm(params, "", query);
    url += `?${query.toString()}`;
  } else if (params) {
    body = new URLSearchParams();
    encodeForm(params, "", body);
    headers["Content-Type"] = "application/x-www-form-urlencoded";
  }
  if (idempotencyKey) headers["Idempotency-Key"] = idempotencyKey;
  const response = await fetch(url, {
    method, headers, body, signal: AbortSignal.timeout(30000),
  });
  // Cap the upstream body before parsing; Stripe objects used here are
  // a few KB, 512KB is generous headroom.
  const data = await readResponseJson(response, 512 * 1024);
  if (!response.ok) {
    const message = data?.error?.message || `Stripe request failed (${response.status})`;
    const error = new Error(message) as Error & { status?: number; code?: string };
    error.status = response.status;
    error.code = data?.error?.code;
    throw error;
  }
  return data;
}

export async function stripePriceSummary(plan: PremiumPlan) {
  const priceId = premiumPriceId(plan);
  if (priceId) {
    const price = await stripeRequest("GET", `/v1/prices/${encodeURIComponent(priceId)}`);
    return {
      priceId,
      amount: Number(price.unit_amount || 0),
      currency: String(price.currency || "thb").toLowerCase(),
      interval: price.recurring?.interval || null,
      active: price.active !== false,
    };
  }
  return {
    priceId: null,
    amount: premiumAmountSatang(),
    currency: "thb",
    interval: plan === "card_monthly" ? "month" : null,
    active: premiumAmountSatang() > 0,
  };
}

export function lineItemForPlan(plan: PremiumPlan, summary: any) {
  if (summary.priceId) return { price: summary.priceId, quantity: 1 };
  return {
    quantity: 1,
    price_data: {
      currency: "thb",
      unit_amount: summary.amount,
      product_data: {
        name: plan === "card_monthly" ? "Premium รายเดือน" : "Premium 30 วัน (PromptPay)",
        description: plan === "card_monthly"
          ? "สมาชิก Premium ต่ออายุอัตโนมัติทุกเดือน ยกเลิกได้"
          : "Premium 30 วัน จ่ายครั้งเดียว ไม่ต่ออายุอัตโนมัติ",
      },
      ...(plan === "card_monthly" ? { recurring: { interval: "month" } } : {}),
    },
  };
}

function hex(bytes: ArrayBuffer): string {
  return Array.from(new Uint8Array(bytes))
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

function timingSafeEqualText(a: string, b: string): boolean {
  if (!a || a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

// Stripe webhook signature: HMAC-SHA256 over "<timestamp>.<raw body>".
// The raw body must be verified before any JSON parsing/re-serialization.
export async function verifyStripeWebhook(
  rawBody: string,
  signatureHeader: string,
  secret: string,
  toleranceSeconds = 300,
  nowSeconds = Math.floor(Date.now() / 1000),
): Promise<any> {
  if (!secret || !signatureHeader) throw new Error("missing_stripe_signature");
  const parts = Object.fromEntries(
    signatureHeader.split(",").map((part) => {
      const index = part.indexOf("=");
      return [part.slice(0, index).trim(), part.slice(index + 1).trim()];
    }),
  );
  const timestamp = Number(parts.t);
  const signatures = signatureHeader.split(",")
    .map((part) => part.trim())
    .filter((part) => part.startsWith("v1="))
    .map((part) => part.slice(3));
  if (!Number.isFinite(timestamp) || !signatures.length) {
    throw new Error("invalid_stripe_signature_header");
  }
  if (Math.abs(nowSeconds - timestamp) > toleranceSeconds) {
    throw new Error("stale_stripe_signature");
  }
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const digest = await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(`${timestamp}.${rawBody}`),
  );
  const expected = hex(digest);
  if (!signatures.some((signature) => timingSafeEqualText(signature, expected))) {
    throw new Error("stripe_signature_mismatch");
  }
  return JSON.parse(rawBody);
}

export function stripeObjectId(value: unknown): string | null {
  if (typeof value === "string") return value;
  if (value && typeof value === "object" && "id" in value) {
    return String((value as any).id || "") || null;
  }
  return null;
}

export function unixToIso(value: unknown): string | null {
  const seconds = Number(value);
  return Number.isFinite(seconds) && seconds > 0
    ? new Date(seconds * 1000).toISOString()
    : null;
}
