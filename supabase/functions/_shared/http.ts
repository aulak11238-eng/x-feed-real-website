export const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-webhook-secret",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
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
