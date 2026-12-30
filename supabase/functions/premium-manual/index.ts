// Manual Premium payments: TrueMoney gift voucher + bank/PromptPay slip.
// External APIs are called only from this Edge Function. Gift links, slip
// images, sender names, and full references are never logged or stored;
// replay protection stores SHA-256 hashes only.
import { createClient } from "npm:@supabase/supabase-js@2";
import {
  corsGate,
  env,
  internalError,
  json,
  payloadTooLarge,
  readFormDataBody,
  readJsonBody,
  readResponseJson,
  requireUser,
  serviceClient,
} from "../_shared/http.ts";

const DAY_MS = 24 * 60 * 60 * 1000;
// Body caps, enforced before parsing: status/TrueMoney JSON is tiny; the
// slip upload is a <=5MB image plus multipart overhead.
const MAX_JSON_BODY_BYTES = 16 * 1024;
const MAX_SLIP_FORM_BYTES = Math.floor(5.5 * 1024 * 1024);
const MAX_PROVIDER_RESPONSE_BYTES = 64 * 1024;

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
async function grant30Days(
  admin: any,
  userId: string,
  _source: "truemoney_gift" | "bank_slip",
  paymentId: string,
) {
  // Atomic in Postgres: locks the payment row, extends entitlement from the
  // later of now/existing expiry, and marks the payment granted in the same
  // transaction. Safe to retry after a partial failure.
  const granted = await admin.rpc("grant_manual_entitlement", {
    p_payment_id: paymentId,
  });
  if (granted.error) throw granted.error;
  const result = await admin.from("premium_entitlements")
    .select("*").eq("user_id", userId).maybeSingle();
  if (result.error) throw result.error;
  return result.data;
}
async function rateLimited(admin: any, userId: string): Promise<boolean> {
  const since = new Date(Date.now() - 60 * 60 * 1000).toISOString();
  const result = await admin.from("premium_manual_payments")
    .select("id", { count: "exact", head: true })
    .eq("user_id", userId).gte("created_at", since);
  return !result.error && Number(result.count || 0) >= 10;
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
async function handleTrueMoney(req: Request, admin: any, user: any, body: any) {
  const giftLink = String(body?.giftLink || "").trim();
  const voucherCode = extractVoucherCode(giftLink);
  if (!voucherCode) {
    return json(req, { error: "invalid_gift_link", message: "ลิงก์ซองอั่งเปาไม่ถูกต้อง" }, 400);
  }
  if (await rateLimited(admin, user.id)) {
    return json(req, { error: "rate_limited", message: "ลองชำระเงินบ่อยเกินไป กรุณารอสักครู่" }, 429);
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
    return json(req, {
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
    const data = await readResponseJson(response, MAX_PROVIDER_RESPONSE_BYTES);
    if (!response.ok || data?.success !== true) {
      const rawCode = String(data?.error || "");
      const code = /^[a-z0-9_]{1,80}$/.test(rawCode)
        ? rawCode
        : "truemoney_failed";
      await admin.from("premium_manual_payments").update({
        status: "rejected",
        error_code: code,
        updated_at: new Date().toISOString(),
      }).eq("id", paymentId);
      return json(req, {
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
      return json(req, { error: "voucher_mismatch" }, 502);
    }
    if (!Number.isFinite(amountSatang) || amountSatang < priceSatang()) {
      await admin.from("premium_manual_payments").update({
        status: "rejected",
        amount_satang: amountSatang || null,
        error_code: "amount_below_price",
        verified_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      }).eq("id", paymentId);
      return json(req, {
        error: "amount_below_price",
        amountSatang,
        message: `ซองมีมูลค่าไม่ถึง ${priceSatang() / 100} บาท จึงยังเปิด Premium ไม่ได้`,
      }, 422);
    }
    await admin.from("premium_manual_payments").update({
      amount_satang: amountSatang,
      updated_at: new Date().toISOString(),
    }).eq("id", paymentId);
    const entitlement = await grant30Days(admin, user.id, "truemoney_gift", paymentId);
    return json(req, { ok: true, amountSatang, entitlement });
  } catch (error) {
    await admin.from("premium_manual_payments").update({
      status: "failed",
      error_code: "truemoney_network_error",
      updated_at: new Date().toISOString(),
    }).eq("id", paymentId);
    console.error("premium-manual truemoney failed");
    return json(req, {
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
  ].filter(Boolean).map(String);
  const digits = candidates.map((value) => value.replace(/\D/g, ""));
  if (digits.some((value) => value.endsWith(tail) && value.length >= 4)) return true;
  const expectedName = env("PREMIUM_EXPECTED_RECEIVER_NAME").trim().toLowerCase();
  if (
    expectedName &&
    String(data?.receiver_name || "").trim().toLowerCase() === expectedName
  ) return true;
  // Some slips mask the destination entirely. Only then, and only when the
  // provider-side expected_receiver_name/account checks are configured (the
  // provider rejects mismatches), accept a slip with no account digits.
  return Boolean(
    env("PREMIUM_EXPECTED_RECEIVER_NAME") || env("PREMIUM_EXPECTED_ACCOUNT_NO"),
  ) && candidates.length === 0;
}

async function handleSlip(
  req: Request,
  admin: any,
  user: any,
  form: FormData | null,
) {
  const file = form?.get("file");
  if (!(file instanceof File)) {
    return json(req, { error: "slip_file_required", message: "กรุณาเลือกรูปสลิป" }, 400);
  }
  if (file.size > 5 * 1024 * 1024) {
    return json(req, { error: "slip_too_large", message: "รูปสลิปต้องไม่เกิน 5MB" }, 413);
  }
  if (!/^image\/(jpeg|png|webp)$/.test(file.type)) {
    return json(req, { error: "slip_type_invalid", message: "รองรับ JPG, PNG หรือ WEBP" }, 400);
  }
  // file.type is client-chosen; verify the real format from magic bytes.
  const head = new Uint8Array(await file.slice(0, 12).arrayBuffer());
  const isJpeg = head[0] === 0xff && head[1] === 0xd8 && head[2] === 0xff;
  const isPng = head[0] === 0x89 && head[1] === 0x50 && head[2] === 0x4e &&
    head[3] === 0x47;
  const isWebp = head[0] === 0x52 && head[1] === 0x49 && head[2] === 0x46 &&
    head[3] === 0x46 && head[8] === 0x57 && head[9] === 0x45 &&
    head[10] === 0x42 && head[11] === 0x50;
  if (!isJpeg && !isPng && !isWebp) {
    return json(req, { error: "slip_type_invalid", message: "ไฟล์ไม่ใช่รูป JPG, PNG หรือ WEBP จริง" }, 400);
  }
  if (await rateLimited(admin, user.id)) {
    return json(req, { error: "rate_limited", message: "ลองชำระเงินบ่อยเกินไป กรุณารอสักครู่" }, 429);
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
    data = await readResponseJson(response, MAX_PROVIDER_RESPONSE_BYTES);
    if (!response.ok || data?.success !== true) {
      return json(req, {
        error: "slip_verify_failed",
        message: "ตรวจสลิปไม่สำเร็จ กรุณาใช้รูปสลิปที่ชัดเจนและยังไม่เกิน 1 เดือน",
      }, 422);
    }
  } catch {
    return json(req, {
      error: "slip_network_error",
      message: "เชื่อมต่อระบบตรวจสลิปไม่สำเร็จ กรุณาลองอีกครั้ง",
    }, 502);
  }

  const slip = data.data || data;
  const refNo = String(slip.ref_no || slip.refNo || "").trim();
  const amountSatang = Math.round(Number(slip.amount || 0) * 100);
  const transferredAt = slip.transferred_at ? Date.parse(slip.transferred_at) : NaN;
  if (!refNo) return json(req, { error: "slip_ref_missing" }, 422);
  if (data.duplicate === true || slip.duplicate === true) {
    return json(req, { error: "slip_duplicate", message: "สลิปนี้ถูกใช้ไปแล้ว" }, 409);
  }
  if (!Number.isFinite(amountSatang) || amountSatang < priceSatang()) {
    return json(req, {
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
    return json(req, {
      error: "slip_time_invalid",
      message: "สลิปเก่าเกิน 1 เดือนหรือเวลาโอนไม่สมเหตุสมผล",
    }, 422);
  }
  if (!receiverMatches(slip)) {
    return json(req, {
      error: "receiver_mismatch",
      message: `ผู้รับในสลิปไม่ตรงเบอร์ลงท้าย ${receiverTail()}`,
    }, 422);
  }

  const slipRefHash = await sha256Hex(refNo);
  const reserved = await admin.from("premium_manual_payments").insert({
    user_id: user.id,
    method: "bank_slip",
    status: "pending",
    amount_satang: amountSatang,
    slip_ref_hash: slipRefHash,
    receiver_tail: receiverTail(),
    transferred_at: new Date(transferredAt).toISOString(),
    verified_at: new Date().toISOString(),
  }).select("id").maybeSingle();
  let paymentId = reserved.data?.id;
  if (reserved.error || !paymentId) {
    // Replay of a slip whose grant previously failed mid-flight: finish the
    // grant for the same owner instead of burning the slip. Any other case
    // (already granted, or another user's slip) stays rejected.
    const existing = await admin.from("premium_manual_payments")
      .select("id,user_id,entitlement_granted_at")
      .eq("slip_ref_hash", slipRefHash).maybeSingle();
    if (
      existing.data && existing.data.user_id === user.id &&
      !existing.data.entitlement_granted_at
    ) {
      paymentId = existing.data.id;
    } else {
      return json(req, { error: "slip_already_used", message: "สลิปนี้ถูกใช้ยืนยัน Premium ไปแล้ว" }, 409);
    }
  }
  const entitlement = await grant30Days(admin, user.id, "bank_slip", paymentId);
  return json(req, { ok: true, amountSatang, entitlement });
}

async function handle(req: Request): Promise<Response> {
  const gate = corsGate(req);
  if (gate) return gate;
  if (req.method !== "POST") {
    return json(req, { error: "method_not_allowed" }, 405);
  }
  const admin = serviceClient(createClient);
  if (!admin) return json(req, { error: "server_not_configured" }, 503);
  const user = await requireUser(req, createClient);
  const contentType = req.headers.get("content-type") || "";

  if (contentType.includes("multipart/form-data")) {
    // Authenticate before buffering up to 5.5MB of upload.
    if (!user) return json(req, { error: "authentication_required" }, 401);
    const form = await readFormDataBody(req, MAX_SLIP_FORM_BYTES);
    if (form === undefined) return payloadTooLarge(req);
    return handleSlip(req, admin, user, form);
  }
  const body = await readJsonBody(req, MAX_JSON_BODY_BYTES);
  if (body === null) return payloadTooLarge(req);
  if (body?.mode === "status") {
    return json(req, await statusPayload(admin, user));
  }
  if (!user) return json(req, { error: "authentication_required" }, 401);
  if (body?.mode === "truemoney") return handleTrueMoney(req, admin, user, body);
  return json(req, { error: "invalid_mode" }, 400);
}

Deno.serve(async (req) => {
  try {
    return await handle(req);
  } catch (error) {
    return internalError(req, "premium-manual failed", error);
  }
});
