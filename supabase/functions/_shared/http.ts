// Shared HTTP helpers for Edge Functions.
//
// CORS policy (allowlist, never "*"):
//   * https://aulak11238-eng.github.io  (production GitHub Pages site)
//   * http://localhost[:port] and http://127.0.0.1[:port]  (local dev)
//   * Origin "null" (page opened via file:// or a sandboxed frame). This is
//     safe here only because responses never use credentialed CORS
//     (no Access-Control-Allow-Credentials) and every sensitive mode still
//     requires a bearer JWT / webhook secret / Stripe signature that a
//     foreign page does not have. Remove "null" if file:// use is dropped.
// Requests with no Origin header (Stripe webhook, pg_net cron/trigger calls,
// curl) are not CORS requests: they are processed normally and simply get no
// Access-Control-Allow-Origin header back. Requests whose Origin is present
// but not allowlisted are rejected with 403 before any handler logic runs.

const ALLOWED_ORIGINS = new Set(["https://aulak11238-eng.github.io"]);
const LOOPBACK_ORIGIN = /^http:\/\/(localhost|127\.0\.0\.1)(:\d{1,5})?$/;

export function allowedOrigin(req: Request): string | null {
  const origin = req.headers.get("Origin");
  if (!origin) return null;
  if (ALLOWED_ORIGINS.has(origin) || LOOPBACK_ORIGIN.test(origin)) {
    return origin;
  }
  if (origin === "null") return "null";
  return null;
}

export function corsHeadersFor(req: Request): Record<string, string> {
  const origin = allowedOrigin(req);
  if (!origin) return {};
  return {
    "Access-Control-Allow-Origin": origin,
    "Access-Control-Allow-Headers":
      "authorization, x-client-info, apikey, content-type, x-webhook-secret",
    "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
    "Access-Control-Max-Age": "600",
    "Vary": "Origin",
  };
}

// Call first in every handler. Returns a Response when the request must not
// proceed (CORS preflight, or a disallowed Origin), otherwise null.
export function corsGate(req: Request): Response | null {
  const origin = req.headers.get("Origin");
  if (origin && !allowedOrigin(req)) {
    return json(req, { error: "origin_not_allowed" }, 403);
  }
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeadersFor(req) });
  }
  return null;
}

export function json(
  req: Request,
  body: unknown,
  status = 200,
  extraHeaders: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeadersFor(req),
      "Content-Type": "application/json",
      "X-Content-Type-Options": "nosniff",
      "Cache-Control": "no-store",
      ...extraHeaders,
    },
  });
}

// Generic 500 for clients; the detail goes to server logs only, never into
// the response body.
export function internalError(
  req: Request,
  label: string,
  error: unknown,
): Response {
  console.error(
    label,
    error instanceof Error ? error.message : "unknown_error",
  );
  return json(req, { error: "internal_error" }, 500);
}

// ---------------------------------------------------------------------------
// Body-size caps. Every request body is read through one of these helpers so
// an oversized payload is rejected (413) before JSON/form/text parsing and
// before it is fully buffered. A lying/absent Content-Length cannot bypass
// the cap: the stream is counted as it is read and cancelled past the limit.
// ---------------------------------------------------------------------------

async function readStreamCapped(
  stream: ReadableStream<Uint8Array> | null,
  maxBytes: number,
): Promise<Uint8Array | null> {
  if (!stream) return new Uint8Array(0);
  const reader = stream.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!value) continue;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel().catch(() => {});
        return null;
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  const out = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    out.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return out;
}

// Returns null when the body exceeds maxBytes.
export async function readBodyBytes(
  req: Request,
  maxBytes: number,
): Promise<Uint8Array | null> {
  const declared = Number(req.headers.get("content-length") || "");
  if (Number.isFinite(declared) && declared > maxBytes) {
    await req.body?.cancel().catch(() => {});
    return null;
  }
  return readStreamCapped(req.body, maxBytes);
}

// Returns null when too large; {} for an empty or unparseable body (the
// handlers' mode defaults rely on that previous behaviour).
export async function readJsonBody(
  req: Request,
  maxBytes: number,
): Promise<any | null> {
  const bytes = await readBodyBytes(req, maxBytes);
  if (bytes === null) return null;
  if (bytes.byteLength === 0) return {};
  try {
    return JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    return {};
  }
}

// Returns null when too large.
export async function readTextBody(
  req: Request,
  maxBytes: number,
): Promise<string | null> {
  const bytes = await readBodyBytes(req, maxBytes);
  if (bytes === null) return null;
  return new TextDecoder().decode(bytes);
}

// Returns undefined when too large, null when the form cannot be parsed.
export async function readFormDataBody(
  req: Request,
  maxBytes: number,
): Promise<FormData | null | undefined> {
  const bytes = await readBodyBytes(req, maxBytes);
  if (bytes === null) return undefined;
  try {
    const replay = new Request(req.url, {
      method: "POST",
      headers: req.headers,
      body: bytes,
    });
    return await replay.formData();
  } catch {
    return null;
  }
}

// Capped JSON read for upstream provider responses; {} on any failure.
export async function readResponseJson(
  response: Response,
  maxBytes: number,
): Promise<any> {
  try {
    const bytes = await readStreamCapped(response.body, maxBytes);
    if (bytes === null || bytes.byteLength === 0) return {};
    return JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    return {};
  }
}

export function payloadTooLarge(req: Request): Response {
  return json(req, { error: "payload_too_large" }, 413);
}

export function env(name: string): string {
  return Deno.env.get(name)?.trim() ?? "";
}

export function serviceClient(createClient: any): any {
  const url = env("SUPABASE_URL");
  const key = env("SUPABASE_SERVICE_ROLE_KEY") || env("SUPABASE_SECRET_KEY");
  if (!url || !key) return null;
  return createClient(url, key, { auth: { persistSession: false } });
}

export async function requireUser(req: Request, createClient: any): Promise<any | null> {
  const url = env("SUPABASE_URL");
  const anon = env("SUPABASE_ANON_KEY") || env("SUPABASE_PUBLISHABLE_KEY");
  const auth = req.headers.get("Authorization") ?? "";
  if (!url || !anon || !auth.toLowerCase().startsWith("bearer ")) return null;
  const client = createClient(url, anon, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false },
  });
  const { data, error } = await client.auth.getUser();
  return error ? null : data.user;
}

export async function isAdmin(admin: any, userId: string): Promise<boolean> {
  if (!admin || !userId) return false;
  const { data, error } = await admin
    .from("user_roles")
    .select("role")
    .eq("user_id", userId)
    .eq("role", "admin")
    .maybeSingle();
  return !error && Boolean(data);
}

// Reads the server-only push config stored by the one-time admin bootstrap.
// Returns null when bootstrap has not run (callers may fall back to env
// secrets). The result contains private material: never return it to a
// client, log it, or include it in an error message.
export async function loadPushPrivateConfig(admin: any): Promise<any | null> {
  if (!admin) return null;
  const { data, error } = await admin.rpc("get_push_private_config");
  if (error || !data) return null;
  return data;
}

export function timingSafeEqual(a: string, b: string): boolean {
  if (!a || !b || a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
