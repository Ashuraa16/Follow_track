import { createClient } from "npm:@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const corsAllowedHeaders =
  "authorization, x-client-info, apikey, content-type, cache-control, pragma";

function getServiceKey(): string {
  const isSecret = (value: unknown): value is string =>
    typeof value === "string"
    && (value.startsWith("sb_secret_")
      || (value.startsWith("eyJ") && jwtRole(value) === "service_role"));

  const findSecret = (value: unknown): string => {
    if (isSecret(value)) return value;
    if (typeof value !== "object" || value === null) return "";
    for (const child of Object.values(value)) {
      const found = findSecret(child);
      if (found) return found;
    }
    return "";
  };

  const dictionary = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (dictionary) {
    try {
      const secret = findSecret(JSON.parse(dictionary));
      if (secret) return secret;
    } catch {
      // Continue to explicit server-side secret variables.
    }
  }
  const explicitCandidates = [
    Deno.env.get("SUPABASE_SECRET_KEY"),
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),
  ];
  return explicitCandidates.find(value => typeof value === "string" && isServiceKey(value)) ?? "";
}

const serviceKey = getServiceKey() || "";

function jwtRole(key: string): string | null {
  if (!key.startsWith("eyJ")) return null;
  try {
    const payload = key.split(".")[1]?.replace(/-/g, "+").replace(/_/g, "/");
    if (!payload) return null;
    const decoded = JSON.parse(atob(payload));
    return typeof decoded.role === "string" ? decoded.role : null;
  } catch {
    return null;
  }
}

function isServiceKey(key: string): boolean {
  if (key.startsWith("sb_secret_")) return true;
  return key.startsWith("eyJ") && jwtRole(key) === "service_role";
}

const serviceClient = supabaseUrl && isServiceKey(serviceKey)
  ? createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: {
      headers: {
        apikey: serviceKey,
        Authorization: "Bearer " + serviceKey,
      },
    },
  })
  : null;

function allowedOrigins(): Set<string> {
  const configured = (Deno.env.get("FOLLOWTRACK_ALLOWED_ORIGINS") ?? "")
    .split(",")
    .map(value => value.trim())
    .filter(Boolean);
  const defaults = [
    "https://followtrack-henna.vercel.app",
    "http://localhost:5500",
    "http://127.0.0.1:5500",
  ];
  return new Set(configured.length ? configured : defaults);
}

function corsHeaders(origin: string) {
  return {
    "Access-Control-Allow-Origin": origin,
    "Access-Control-Allow-Headers": corsAllowedHeaders,
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
}

function jsonResponse(
  body: unknown,
  status: number,
  origin: string,
  extraHeaders: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders(origin),
      "Content-Type": "application/json",
      ...extraHeaders,
    },
  });
}

function validEmail(value: unknown): value is string {
  return typeof value === "string"
    && value.length <= 254
    && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
}

function hmacHex(secret: string, value: string): Promise<string> {
  const encoder = new TextEncoder();
  return crypto.subtle.importKey(
    "raw",
    encoder.encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  ).then(key => crypto.subtle.sign("HMAC", key, encoder.encode(value)))
    .then(signature => Array.from(new Uint8Array(signature))
      .map(byte => byte.toString(16).padStart(2, "0"))
      .join(""));
}

function clientIp(request: Request): string {
  return request.headers.get("cf-connecting-ip")?.trim()
    || request.headers.get("x-real-ip")?.trim()
    || request.headers.get("x-forwarded-for")?.split(",")[0]?.trim()
    || "";
}

async function verifyTurnstile(
  token: string,
  ip: string,
  secret: string,
  origin: string,
): Promise<boolean> {
  const payload = new URLSearchParams({
    secret,
    response: token,
    remoteip: ip,
  });
  const response = await fetch(
    "https://challenges.cloudflare.com/turnstile/v0/siteverify",
    { method: "POST", body: payload },
  );
  if (!response.ok) return false;
  const result = await response.json() as {
    success?: boolean;
    hostname?: string;
  };
  if (result.success !== true || !result.hostname) return false;
  return result.hostname.toLowerCase() === new URL(origin).hostname.toLowerCase();
}

Deno.serve(async request => {
  const origin = request.headers.get("Origin") ?? "";
  const origins = allowedOrigins();

  if (!origin || !origins.has(origin)) {
    return new Response("Origin not allowed.", { status: 403 });
  }
  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: corsHeaders(origin) });
  }
  if (request.method !== "POST") {
    return jsonResponse({ error: "Method not allowed." }, 405, origin);
  }

  try {
    if (!serviceClient) {
      return jsonResponse({ error: "Registration service is not configured." }, 503, origin);
    }

    const contentLength = Number(request.headers.get("Content-Length") ?? 0);
    if (contentLength > 16_384) {
      return jsonResponse({ error: "Request is too large." }, 413, origin);
    }
    if (!(request.headers.get("Content-Type") ?? "").toLowerCase().includes("application/json")) {
      return jsonResponse({ error: "A JSON request is required." }, 415, origin);
    }

    const rawBody = await request.text();
    if (new TextEncoder().encode(rawBody).byteLength > 16_384) {
      return jsonResponse({ error: "Request is too large." }, 413, origin);
    }
    const body = JSON.parse(rawBody) as Record<string, unknown>;

    const displayName = typeof body.display_name === "string" ? body.display_name.trim() : "";
    const username = typeof body.username === "string" ? body.username.trim().toLowerCase() : "";
    const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
    const requestNote = typeof body.request_note === "string" ? body.request_note.trim() : "";
    const turnstileToken = typeof body.turnstile_token === "string" ? body.turnstile_token : "";

    if (displayName.length < 2 || displayName.length > 80) {
      return jsonResponse({ error: "Enter a name between 2 and 80 characters." }, 400, origin);
    }
    if (!/^[a-z0-9][a-z0-9._-]{2,29}$/.test(username)) {
      return jsonResponse({ error: "Choose a username using 3–30 letters, numbers, dots, underscores, or hyphens." }, 400, origin);
    }
    if (!validEmail(email)) {
      return jsonResponse({ error: "Enter a valid email address." }, 400, origin);
    }
    if (requestNote.length > 500) {
      return jsonResponse({ error: "The optional note must be 500 characters or fewer." }, 400, origin);
    }

    const ip = clientIp(request);
    const hmacSecret = Deno.env.get("REGISTRATION_RATE_LIMIT_HMAC_SECRET") ?? "";
    const captchaSecret = Deno.env.get("TURNSTILE_SECRET_KEY") ?? "";
    if (!ip || hmacSecret.length < 32 || !captchaSecret) {
      return jsonResponse({ error: "Registration security verification is not configured." }, 503, origin);
    }

    const ipFingerprint = await hmacHex(hmacSecret, "ip:" + ip);
    const ipLimit = await serviceClient.rpc("consume_registration_request_rate_limit", {
      p_subject_hash: ipFingerprint,
      p_max_requests: 20,
      p_window_seconds: 3600,
    });
    if (ipLimit.error) {
      console.error("Registration IP rate limiter unavailable.");
      return jsonResponse({ error: "Registration is temporarily unavailable. Try again later." }, 503, origin);
    }
    if (ipLimit.data?.allowed !== true) {
      const retryAfter = Math.max(Number(ipLimit.data?.retry_after_seconds || 0), 1);
      return jsonResponse(
        { error: "Too many registration attempts. Wait before trying again." },
        429,
        origin,
        { "Retry-After": String(retryAfter) },
      );
    }

    const captchaValid = await verifyTurnstile(turnstileToken, ip, captchaSecret, origin);
    if (!captchaValid) {
      return jsonResponse({ error: "Complete the security verification and try again." }, 403, origin);
    }

    // Consume the per-email limit only after CAPTCHA succeeds. Otherwise an
    // attacker could lock a victim's email out by submitting invalid tokens.
    const emailFingerprint = await hmacHex(hmacSecret, "email:" + email);
    const emailLimit = await serviceClient.rpc("consume_registration_request_rate_limit", {
      p_subject_hash: emailFingerprint,
      p_max_requests: 3,
      p_window_seconds: 86400,
    });
    if (emailLimit.error) {
      console.error("Registration email rate limiter unavailable.");
      return jsonResponse({ error: "Registration is temporarily unavailable. Try again later." }, 503, origin);
    }
    if (emailLimit.data?.allowed !== true) {
      const retryAfter = Math.max(Number(emailLimit.data?.retry_after_seconds || 0), 1);
      return jsonResponse(
        { error: "Too many registration attempts. Wait before trying again." },
        429,
        origin,
        { "Retry-After": String(retryAfter) },
      );
    }

    const { data, error } = await serviceClient.rpc("submit_registration_request", {
      p_display_name: displayName,
      p_username: username,
      p_email: email,
      p_request_note: requestNote || null,
    });
    if (error) {
      console.error("Registration request could not be stored.", error.message);
      return jsonResponse({ error: "The registration request could not be saved. Try again later." }, 500, origin);
    }
    if (data?.submitted !== true) {
      return jsonResponse({ error: "The registration request could not be completed." }, 500, origin);
    }

    return jsonResponse(
      {
        submitted: true,
        message: "Your request has been received. If approved, you will receive an invitation email.",
      },
      202,
      origin,
    );
  } catch (error) {
    console.error("Registration request endpoint failed.", error instanceof Error ? error.message : "unknown");
    return jsonResponse({ error: "The registration request could not be completed. Try again later." }, 500, origin);
  }
});
