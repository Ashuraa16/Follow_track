import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
function serviceApiKey(): string {
  const values: string[] = [];
  const collect = (value: unknown): void => {
    if (typeof value === "string") { values.push(value); return; }
    if (typeof value === "object" && value !== null) Object.values(value).forEach(collect);
  };
  const dictionary = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (dictionary) { try { collect(JSON.parse(dictionary)); } catch (_) {} }
  const namedService = values.find(value => value.startsWith("sb_secret_"));
  if (namedService) return namedService;
  const serviceJwt = values.find(value => {
    if (!value.startsWith("eyJ")) return false;
    try { const payload = value.split(".")[1]?.replace(/-/g, "+").replace(/_/g, "/"); return payload ? JSON.parse(atob(payload)).role === "service_role" : false; } catch (_) { return false; }
  });
  return serviceJwt || Deno.env.get("SUPABASE_SECRET_KEY") || Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
}
const serviceKey = serviceApiKey();

const admin = createClient(supabaseUrl, serviceKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const authClient = createClient(supabaseUrl, anonKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});

function response(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return response({ error: "Method not allowed." }, 405);
  if (!supabaseUrl || !anonKey || !serviceKey) {
    return response({ error: "Sign-in service is temporarily unavailable." }, 503);
  }

  try {
    const body = await request.json();
    const username = String(body?.username ?? "").trim().toLowerCase();
    const password = String(body?.password ?? "");
    if (!/^[a-z0-9][a-z0-9._-]{2,29}$/.test(username) || password.length < 1 || password.length > 1024) {
      return response({ error: "Email/username or password is incorrect." }, 400);
    }

    const { data: profile } = await admin
      .from("profiles")
      .select("id,is_active")
      .eq("username", username)
      .maybeSingle();

    let email = "invalid-" + username + "@invalid.followtrack.local";
    if (profile?.id && profile.is_active === true) {
      const { data: userData } = await admin.auth.admin.getUserById(profile.id);
      if (userData?.user?.email) email = userData.user.email;
    }

    // Always call GoTrue, including for unknown usernames, so responses do not
    // disclose whether a username exists. GoTrue enforces its password-grant limits.
    const { data, error } = await authClient.auth.signInWithPassword({ email, password });
    if (error || !data.session) {
      return response({ error: "Email/username or password is incorrect." }, 400);
    }

    return response({ session: data.session });
  } catch (error) {
    console.error("Username sign-in failed:", error);
    return response({ error: "Sign-in could not be completed. Try again." }, 400);
  }
});