// Manual Premium payments: TrueMoney gift voucher + bank/PromptPay slip.
// External APIs are called only from this Edge Function. Gift links, slip
// images, sender names, and full references are never logged or stored;
// replay protection stores SHA-256 hashes only.
import { createClient } from "npm:@supabase/supabase-js@2";
import {
  corsHeaders,
  env,
  json,
  requireUser,
  serviceClient,
} from "../_shared/http.ts";

const DAY_MS = 24 * 60 * 60 * 1000;

function priceSatang(): number {
  const raw = Number(env("PREMIUM_PRICE_SATANG"));
  return Number.isInteger(raw) && raw >= 100 ? raw : 9900;
}
function receiverPhone(): string {
  return (env("PREMIUM_RECEIVER_PHONE") || "0969732390").replace(/\D/g, "");
}
function receiverTail(): string {
  return receiverPhone().slice(-4);
}
async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(value),
  );
  return Array.from(new Uint8Array(digest))
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}
async function refreshProfile(admin: any, userId: string) {
  const result = await admin.rpc("refresh_premium_profile", { p_user_id: userId });
  if (result.error) throw result.error;
}
async function grant30Days(
  admin: any,
  userId: string,
  source: "truemoney_gift" | "bank_slip",
  paymentId: string,
) {
  const existing = await admin.from("premium_entitlements")
    .select("*").eq("user_id", userId).maybeSingle();
  if (existing.error) throw existing.error;
  const existingUntil = existing.data?.valid_until
    ? Date.parse(existing.data.valid_until)
    : 0;
  const validUntil = new Date(Math.max(Date.now(), existingUntil) + 30 * DAY_MS)
    .toISOString();
  const saved = await admin.from("premium_entitlements").upsert({
    user_id: userId,
    status: "active",
    source,
    valid_until: validUntil,
    stripe_customer_id: existing.data?.stripe_customer_id || null,
    stripe_subscription_id: existing.data?.stripe_subscription_id || null,
    cancel_at_period_end: false,
    last_event_id: paymentId,
    updated_at: new Date().toISOString(),
  }, { onConflict: "user_id" }).select("*").single();
  if (saved.error) throw saved.error;
  await refreshProfile(admin, userId);
  return saved.data;
}
async function statusPayload(admin: any, user: any | null) {
  let entitlement = null;
  if (admin && user) {
    const result = await admin.from("premium_entitlements")
      .select("*").eq("user_id", user.id).maybeSingle();
    entitlement = result.data || null;
  }
  return {
    configured: true,
    provider: "manual",
    priceSatang: priceSatang(),
    currency: "thb",
    receiverPhone: receiverPhone(),
    receiverTail: receiverTail(),
    entitlement,
  };
}
function extractVoucherCode(giftLink: string): string | null {
  try {
    const url = new URL(giftLink);
    if (url.protocol !== "https:" || url.hostname !== "gift.truemoney.com") return null;
    const code = url.searchParams.get("v") || "";
    return /^[A-Za-z0-9]{8,128}$/.test(code) ? code : null;
  } catch {
    return null;
  }
}
async function handleTrueMoney(admin: any, user: any, body: any) {
  const giftLink = String(body?.giftLink || "").trim();
  const voucherCode = extractVoucherCode(giftLink);
  if (!voucherCode) {
    return json({ error: "invalid_gift_link", message: "ลิงก์ซองอั่งเปาไม่ถูกต้อง" }, 400);
  }
  const voucherHash = await sha256Hex(voucherCode);
  const reserved = await admin.from("premium_manual_payments").insert({
    user_id: user.id,
    method: "truemoney_gift",
    status: "pending",
    voucher_hash: voucherHash,
    receiver_tail: receiverTail(),
  }).select("id").maybeSingle();
  if (reserved.error || !reserved.data) {
    return json({
      error: "voucher_already_used",
      message: "ซองอั่งเปานี้ถูกใช้ยืนยัน Premium ไปแล้ว",
    }, 409);
  }
  const paymentId = reserved.data.id;
  try {
    const url = new URL("https://foryou.xworms.xyz/api.php");
    url.searchParams.set("phone", receiverPhone());
    url.searchParams.set("giftLink", giftLink);
    const response = await fetch(url, {
      method: "GET",
      signal: AbortSignal.timeout(70000),
    });
    const data = await response.json().catch(() => ({}));
    if (!response.ok || data?.success !== true) {
      const code = String(data?.error || "truemoney_failed").slice(0, 80);
      await admin.from("premium_manual_payments").update({
        status: "rejected",
        error_code: code,
        updated_at: new Date().toISOString(),
      }).eq("id", paymentId);
      return json({
        error: code,
        message: "รับซองอั่งเปาไม่สำเร็จ ซองอาจถูกใช้ หมดอายุ หรือลิงก์ไม่ถูกต้อง",
      }, 422);
    }
    const amountSatang = Math.round(Number(data.amount || 0) * 100);
    const responseCode = String(data.voucherCode || voucherCode);
    const responseHash = await sha256Hex(responseCode);
    if (responseHash !== voucherHash) {
      await admin.from("premium_manual_payments").update({
        status: "failed",
        amount_satang: amountSatang || null,
        error_code: "voucher_mismatch",
        updated_at: new Date().toISOString(),
      }).eq("id", paymentId);
      return json({ error: "voucher_mismatch" }, 502);
    }
    if (!Number.isFinite(amountSatang) || amountSatang < priceSatang()) {
      await admin.from("premium_manual_payments").update({
        status: "rejected",
        amount_satang: amountSatang || null,
        error_code: "amount_below_price",
        verified_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      }).eq("id", paymentId);
      return json({
        error: "amount_below_price",
        amountSatang,
        message: `ซองมีมูลค่าไม่ถึง ${priceSatang() / 100} บาท จึงยังเปิด Premium ไม่ได้`,
      }, 422);
    }
    const entitlement = await grant30Days(admin, user.id, "truemoney_gift", paymentId);
    await admin.from("premium_manual_payments").update({
      status: "verified",
      amount_satang: amountSatang,
      verified_at: new Date().toISOString(),
      entitlement_granted_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
    }).eq("id", paymentId);
    return json({ ok: true, amountSatang, entitlement });
  } catch (error) {
    await admin.from("premium_manual_payments").update({
      status: "failed",
      error_code: "truemoney_network_error",
      updated_at: new Date().toISOString(),
    }).eq("id", paymentId);
    console.error("premium-manual truemoney failed");
    return json({
      error: "truemoney_network_error",
      message: "เชื่อมต่อระบบรับซองไม่สำเร็จ กรุณาติดต่อผู้ดูแลก่อนลองซองเดิมซ้ำ",
    }, 502);
  }
}

function receiverMatches(data: any): boolean {
  const tail = receiverTail();
  const candidates = [
    data?.receiver_account_no,
    data?.receiver_account,
    data?.receiver_phone,
    data?.receiver_promptpay,
    data?.receiver_name,
    data?.receiver_bank,
  ].filter(Boolean).map(String);
  const digits = candidates.map((value) => value.replace(/\D/g, ""));
  if (digits.some((value) => value.endsWith(tail) && value.length >= 4)) return true;
  const expectedName = env("PREMIUM_EXPECTED_RECEIVER_NAME").trim().toLowerCase();
  if (
    expectedName &&
    String(data?.receiver_name || "").trim().toLowerCase() === expectedName
  ) return true;
  // Some slips mask the destination entirely. In that case the provider-side
  // expected_receiver_name/account checks are the authority when configured.
  return Boolean(
    env("PREMIUM_EXPECTED_RECEIVER_NAME") || env("PREMIUM_EXPECTED_ACCOUNT_NO"),
  ) && candidates.length > 0;
}

async function handleSlip(admin: any, user: any, req: Request) {
  const form = await req.formData().catch(() => null);
  const file = form?.get("file");
  if (!(file instanceof File)) {
    return json({ error: "slip_file_required", message: "กรุณาเลือกรูปสลิป" }, 400);
  }
  if (file.size > 5 * 1024 * 1024) {
    return json({ error: "slip_too_large", message: "รูปสลิปต้องไม่เกิน 5MB" }, 413);
  }
  if (!/^image\/(jpeg|png|webp)$/.test(file.type)) {
    return json({ error: "slip_type_invalid", message: "รองรับ JPG, PNG หรือ WEBP" }, 400);
  }

  const outbound = new FormData();
  outbound.append("file", file, file.name || "slip.jpg");
  const expectedName = env("PREMIUM_EXPECTED_RECEIVER_NAME");
  const expectedBank = env("PREMIUM_EXPECTED_BANK_CODE");
  const expectedAccount = env("PREMIUM_EXPECTED_ACCOUNT_NO");
  if (expectedName) outbound.append("expected_receiver_name", expectedName);
  if (expectedBank) outbound.append("expected_bank_code", expectedBank);
  if (expectedAccount) outbound.append("expected_account_no", expectedAccount);

  let data: any;
  try {
    const response = await fetch("https://slip.x-plan.xyz/api/verify", {
      method: "POST",
      body: outbound,
      signal: AbortSignal.timeout(30000),
    });
    data = await response.json().catch(() => ({}));
    if (!response.ok || data?.success !== true) {
      return json({
        error: "slip_verify_failed",
        message: "ตรวจสลิปไม่สำเร็จ กรุณาใช้รูปสลิปที่ชัดเจนและยังไม่เกิน 1 เดือน",
      }, 422);
    }
  } catch {
    return json({
      error: "slip_network_error",
      message: "เชื่อมต่อระบบตรวจสลิปไม่สำเร็จ กรุณาลองอีกครั้ง",
    }, 502);
  }

  const slip = data.data || data;
  const refNo = String(slip.ref_no || slip.refNo || "").trim();
  const amountSatang = Math.round(Number(slip.amount || 0) * 100);
  const transferredAt = slip.transferred_at ? Date.parse(slip.transferred_at) : NaN;
  if (!refNo) return json({ error: "slip_ref_missing" }, 422);
  if (data.duplicate === true || slip.duplicate === true) {
    return json({ error: "slip_duplicate", message: "สลิปนี้ถูกใช้ไปแล้ว" }, 409);
  }
  if (!Number.isFinite(amountSatang) || amountSatang < priceSatang()) {
    return json({
      error: "amount_below_price",
      amountSatang,
      message: `ยอดโอนต้องอย่างน้อย ${priceSatang() / 100} บาท`,
    }, 422);
  }
  if (
    !Number.isFinite(transferredAt) ||
    transferredAt > Date.now() + 10 * 60 * 1000 ||
    transferredAt < Date.now() - 31 * DAY_MS
  ) {
    return json({
      error: "slip_time_invalid",
      message: "สลิปเก่าเกิน 1 เดือนหรือเวลาโอนไม่สมเหตุสมผล",
    }, 422);
  }
  if (!receiverMatches(slip)) {
    return json({
      error: "receiver_mismatch",
      message: `ผู้รับในสลิปไม่ตรงเบอร์ลงท้าย ${receiverTail()}`,
    }, 422);
  }

  const slipRefHash = await sha256Hex(refNo);
  const reserved = await admin.from("premium_manual_payments").insert({
    user_id: user.id,
    method: "bank_slip",
    status: "verified",
    amount_satang: amountSatang,
    slip_ref_hash: slipRefHash,
    receiver_tail: receiverTail(),
    transferred_at: new Date(transferredAt).toISOString(),
    verified_at: new Date().toISOString(),
  }).select("id").maybeSingle();
  if (reserved.error || !reserved.data) {
    return json({ error: "slip_already_used", message: "สลิปนี้ถูกใช้ยืนยัน Premium ไปแล้ว" }, 409);
  }
  const entitlement = await grant30Days(admin, user.id, "bank_slip", reserved.data.id);
  await admin.from("premium_manual_payments").update({
    entitlement_granted_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
  }).eq("id", reserved.data.id);
  return json({ ok: true, amountSatang, entitlement });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const admin = serviceClient(createClient);
  if (!admin) return json({ error: "server_not_configured" }, 503);
  const user = await requireUser(req, createClient);
  const contentType = req.headers.get("content-type") || "";

  if (contentType.includes("multipart/form-data")) {
    if (!user) return json({ error: "authentication_required" }, 401);
    return handleSlip(admin, user, req);
  }
  const body = await req.json().catch(() => ({}));
  if (body?.mode === "status") return json(await statusPayload(admin, user));
  if (!user) return json({ error: "authentication_required" }, 401);
  if (body?.mode === "truemoney") return handleTrueMoney(admin, user, body);
  return json({ error: "invalid_mode" }, 400);
});
