import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, cache-control, pragma, x-supabase-api-version",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";

function secretApiKey(): string {
  const isSecretKey = (value: unknown): value is string =>
    typeof value === "string"
    && (value.startsWith("sb_secret_") || value.startsWith("eyJ"));
  const findSecretKey = (value: unknown): string => {
    if (isSecretKey(value)) return value;
    if (typeof value !== "object" || value === null) return "";
    for (const child of Object.values(value)) {
      const result = findSecretKey(child);
      if (result) return result;
    }
    return "";
  };
  const dictionary = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (dictionary) {
    try {
      const parsed = JSON.parse(dictionary) as Record<string, unknown>;
      const secret = findSecretKey(parsed);
      if (secret) return secret;
    } catch {
      // Fall through to legacy environment variables.
    }
  }
  const direct = Deno.env.get("SUPABASE_SECRET_KEY");
  if (direct) return direct;
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

const serviceRoleKey = secretApiKey();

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

function assertServiceKey(): void {
  if (serviceRoleKey.startsWith("sb_secret_")) return;
  if (serviceRoleKey.startsWith("eyJ")) {
    const role = jwtRole(serviceRoleKey);
    if (role === "service_role") return;
    throw new Error("Admin service key role is not service_role.");
  }
  throw new Error("Admin service key is unavailable.");
}
const avatarBucket = "learning-quest-avatars";

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function errorResponse(message: string, status = 400): Response {
  return jsonResponse({ error: message }, status);
}

function bearerToken(request: Request): string | null {
  const authorization = request.headers.get("Authorization") ?? "";
  const match = authorization.match(/^Bearer\s+(.+)$/i);
  return match?.[1] ?? null;
}

function validEmail(value: unknown): value is string {
  return typeof value === "string"
    && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
}

function validPassword(value: unknown): value is string {
  return typeof value === "string" && value.length >= 8;
}

function validUuid(value: unknown): value is string {
  return typeof value === "string"
    && /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
}

function avatarExtension(contentType: string): string {
  if (contentType === "image/jpeg") return "jpg";
  if (contentType === "image/png") return "png";
  if (contentType === "image/webp") return "webp";
  throw new Error("Only JPEG, PNG, and WebP avatars are supported.");
}

function decodeBase64(value: string): Uint8Array {
  const raw = value.includes(",") ? value.slice(value.indexOf(",") + 1) : value;
  const binary = atob(raw);
  const bytes = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index += 1) {
    bytes[index] = binary.charCodeAt(index);
  }
  return bytes;
}

function avatarPathFromUrl(value: unknown): string | null {
  if (typeof value !== "string" || !value) return null;
  try {
    const url = new URL(value);
    const marker = `/storage/v1/object/sign/${avatarBucket}/`;
    const index = url.pathname.indexOf(marker);
    if (index === -1) return null;
    return decodeURIComponent(url.pathname.slice(index + marker.length));
  } catch {
    return null;
  }
}

async function authorizedContext(request: Request) {
  assertServiceKey();
  const token = bearerToken(request);
  if (!token) throw Object.assign(new Error("Authentication required."), { status: 401 });

  const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: {
      headers: {
        apikey: serviceRoleKey,
        Authorization: `Bearer ${serviceRoleKey}`,
      },
    },
  });
  const callerClient = createClient(supabaseUrl, anonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: `Bearer ${token}` } },
  });

  const { data: authData, error: authError } = await serviceClient.auth.getUser(token);
  if (authError || !authData?.user) {
    throw Object.assign(new Error("The session is invalid."), { status: 401 });
  }

  const { data: roleResult, error: roleError } = await callerClient
    .rpc("is_super_admin", { p_user: authData.user.id });
  if (roleError || roleResult !== true) {
    throw Object.assign(new Error("Super Admin access required."), { status: 403 });
  }

  const { data: access, error: accessError } = await callerClient
    .rpc("get_my_access");
  if (accessError || access?.is_active !== true) {
    throw Object.assign(new Error("This account is not active."), { status: 403 });
  }

  return {
    caller: authData.user,
    callerClient,
    serviceClient,
  };
}

async function recordAuthAction(
  callerClient: ReturnType<typeof createClient>,
  action: string,
  targetUser: string,
  metadata: Record<string, unknown> = {},
) {
  const { error } = await callerClient.rpc("admin_record_auth_action", {
    p_action: action,
    p_target_user: targetUser,
    p_metadata: metadata,
  });
  if (error) throw error;
}

async function getAuthUser(
  serviceClient: ReturnType<typeof createClient>,
  userId: string,
) {
  const { data, error } = await serviceClient.auth.admin.getUserById(userId);
  if (error) throw error;
  return data.user;
}

async function updateProfile(
  serviceClient: ReturnType<typeof createClient>,
  userId: string,
  changes: Record<string, unknown>,
) {
  const { error } = await serviceClient
    .from("profiles")
    .update({ ...changes, updated_at: new Date().toISOString() })
    .eq("id", userId);
  if (error) throw error;
}

async function createUser(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
  if (!validEmail(email) || !validPassword(body.password)) {
    throw new Error("A valid email and password of at least 8 characters are required.");
  }
  const displayName = typeof body.display_name === "string"
    ? body.display_name.trim()
    : "";
  const username = typeof body.username === "string"
    ? body.username.trim().toLowerCase()
    : "";
  const timezone = typeof body.timezone === "string"
    ? body.timezone.trim()
    : "UTC";
  if (!displayName || !username) {
    throw new Error("Display name and username are required.");
  }
  if (body.track_id !== undefined && !validUuid(body.track_id)) {
    throw new Error("A valid track ID is required.");
  }

  const { data: created, error: createError } =
    await context.serviceClient.auth.admin.createUser({
      email,
      password: body.password,
      email_confirm: true,
      user_metadata: { display_name: displayName, username },
    });
  if (createError || !created.user) {
    const errorMessage = createError instanceof Error ? createError.message : "";
    if (/already (?:been )?registered|already exists|duplicate key/i.test(errorMessage)) {
      throw new Error("This email already exists in Supabase Authentication. Search the Users directory; accounts without a profile are shown as Needs setup.");
    }
    throw createError ?? new Error("The user could not be created.");
  }

  try {
    const { error: profileError } = await context.serviceClient
      .from("profiles")
      .upsert({
        id: created.user.id,
        display_name: displayName,
        username,
        timezone,
        is_active: true,
      }, { onConflict: "id" });
    if (profileError) throw profileError;
    if (body.track_id) {
      const { error: linkError } = await context.callerClient.rpc(
        "admin_link_user_track",
        {
          p_user: created.user.id,
          p_track: body.track_id,
        },
      );
      if (linkError) throw linkError;
    }
    await recordAuthAction(
      context.callerClient,
      "user_created",
      created.user.id,
      { email },
    );
    return { user_id: created.user.id };
  } catch (error) {
    await context.serviceClient.auth.admin.deleteUser(created.user.id);
    throw error;
  }
}

async function promoteSuperAdmin(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  if (!validUuid(body.target_user)) {
    throw new Error("A valid target user is required.");
  }
  const { error } = await context.callerClient.rpc(
    "admin_promote_super_admin",
    { p_user: body.target_user },
  );
  if (error) throw error;
  return { user_id: body.target_user };
}

async function revokeSuperAdmin(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  if (!validUuid(body.target_user)) {
    throw new Error("A valid target user is required.");
  }
  const { error } = await context.callerClient.rpc(
    "admin_revoke_super_admin",
    { p_user: body.target_user },
  );
  if (error) throw error;
  return { user_id: body.target_user };
}

async function transferSuperAdmin(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  if (!validUuid(body.target_user) || body.target_user === context.caller.id) {
    throw new Error("Choose another active account to receive Super Admin access.");
  }
  const { data, error } = await context.callerClient.rpc(
    "admin_transfer_super_admin",
    { p_target: body.target_user },
  );
  if (error) throw error;
  return data;
}

async function updateEmail(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
  if (!validUuid(body.target_user) || !validEmail(email)) {
    throw new Error("A valid target user and email are required.");
  }
  const { error } = await context.serviceClient.auth.admin.updateUserById(
    body.target_user,
    { email, email_confirm: true },
  );
  if (error) throw error;
  await recordAuthAction(
    context.callerClient,
    "email_changed",
    body.target_user,
    {},
  );
  return { user_id: body.target_user };
}

async function setPassword(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  if (!validUuid(body.target_user) || !validPassword(body.password)) {
    throw new Error("A valid target user and password are required.");
  }
  const { error } = await context.serviceClient.auth.admin.updateUserById(
    body.target_user,
    { password: body.password },
  );
  if (error) throw error;
  await recordAuthAction(
    context.callerClient,
    "password_set",
    body.target_user,
    {},
  );
  return { user_id: body.target_user };
}

async function sendPasswordReset(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  if (!validUuid(body.target_user)) {
    throw new Error("A valid target user is required.");
  }
  const authUser = await getAuthUser(context.serviceClient, body.target_user);
  if (!authUser.email) {
    throw new Error("The target account does not have a login email.");
  }
  const redirectTo = Deno.env.get("PASSWORD_RESET_REDIRECT_URL")
    ?? "https://followtrack-henna.vercel.app/pages/auth/login.html";
  const { error } = await context.serviceClient.auth.resetPasswordForEmail(
    authUser.email,
    { redirectTo },
  );
  if (error) throw error;
  await recordAuthAction(
    context.callerClient,
    "password_reset_initiated",
    body.target_user,
    {},
  );
  return { user_id: body.target_user };
}

async function updateUser(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  if (!validUuid(body.target_user) || !body.changes
    || typeof body.changes !== "object" || Array.isArray(body.changes)) {
    throw new Error("A target user and profile changes are required.");
  }
  const changes = body.changes as Record<string, unknown>;
  const allowed = new Set([
    "display_name",
    "username",
    "timezone",
    "locale",
    "reward_preferences",
    "default_level",
    "default_goal",
    "settings",
    "active_track_id",
  ]);
  for (const key of Object.keys(changes)) {
    if (!allowed.has(key)) throw new Error(`Unsupported profile field: ${key}`);
  }

  const beforeAuth = await getAuthUser(context.serviceClient, body.target_user);
  const beforeMetadata = beforeAuth.user_metadata ?? {};
  const { data: beforeProfile, error: profileReadError } = await context.serviceClient
    .from("profiles")
    .select("*")
    .eq("id", body.target_user)
    .maybeSingle();
  if (profileReadError || !beforeProfile) {
    throw profileReadError ?? new Error("Profile not found.");
  }

  const profileChanges: Record<string, unknown> = {};
  const metadataChanges: Record<string, unknown> = {};
  for (const key of Object.keys(changes)) {
    profileChanges[key] = changes[key];
    if (["display_name", "username"].includes(key)) {
      metadataChanges[key] = changes[key];
    }
  }
  if (typeof profileChanges.username === "string") {
    profileChanges.username = profileChanges.username.trim().toLowerCase();
  }
  if (profileChanges.active_track_id !== undefined) {
    const activeTrack = profileChanges.active_track_id;
    if (activeTrack !== null && !validUuid(activeTrack)) {
      throw new Error("A valid active track ID is required.");
    }
    if (activeTrack !== null) {
      const { data: membership, error: membershipError } =
        await context.serviceClient
          .from("user_tracks")
          .select("track_id")
          .eq("user_id", body.target_user)
          .eq("track_id", activeTrack)
          .is("admin_removed_at", null)
          .maybeSingle();
      if (membershipError || !membership) {
        throw membershipError ?? new Error("The target account does not have that track.");
      }
    }
  }

  const { error: authError } = await context.serviceClient.auth.admin.updateUserById(
    body.target_user,
    { user_metadata: { ...beforeMetadata, ...metadataChanges } },
  );
  if (authError) throw authError;

  try {
    await updateProfile(context.serviceClient, body.target_user, profileChanges);
  } catch (error) {
    await context.serviceClient.auth.admin.updateUserById(
      body.target_user,
      { user_metadata: beforeMetadata },
    );
    throw error;
  }

  const { error: auditError } = await context.serviceClient
    .from("admin_audit_logs")
    .insert({
      actor_id: context.caller.id,
      action: "profile_updated",
      target_user_id: body.target_user,
      target_type: "user",
      target_id: body.target_user,
      before: beforeProfile,
      after: { ...beforeProfile, ...profileChanges },
      metadata: { source: "admin-auth" },
    });
  if (auditError) throw auditError;
  return { user_id: body.target_user };
}

async function uploadAvatar(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  if (!validUuid(body.target_user) || typeof body.image !== "string"
    || typeof body.content_type !== "string") {
    throw new Error("A target user, image, and content type are required.");
  }
  const extension = avatarExtension(body.content_type);
  const bytes = decodeBase64(body.image);
  if (bytes.length === 0 || bytes.length > 5 * 1024 * 1024) {
    throw new Error("Avatar size must be between 1 byte and 5 MB.");
  }

  const beforeAuth = await getAuthUser(context.serviceClient, body.target_user);
  const beforeMetadata = beforeAuth.user_metadata ?? {};
  const { data: beforeProfile, error: profileReadError } = await context.serviceClient
    .from("profiles")
    .select("avatar_url,avatar_removed_at")
    .eq("id", body.target_user)
    .maybeSingle();
  if (profileReadError || !beforeProfile) {
    throw profileReadError ?? new Error("Profile not found.");
  }

  const path = `${body.target_user}/avatar-${crypto.randomUUID()}.${extension}`;
  const { error: uploadError } = await context.serviceClient.storage
    .from(avatarBucket)
    .upload(path, bytes, {
      contentType: body.content_type,
      cacheControl: "3600",
      upsert: false,
    });
  if (uploadError) throw uploadError;

  const { data: signed, error: signedError } = await context.serviceClient.storage
    .from(avatarBucket)
    .createSignedUrl(path, 60 * 60 * 24 * 365);
  if (signedError || !signed?.signedUrl) {
    await context.serviceClient.storage.from(avatarBucket).remove([path]);
    throw signedError ?? new Error("Avatar URL could not be created.");
  }

  const { error: authError } = await context.serviceClient.auth.admin.updateUserById(
    body.target_user,
    {
      user_metadata: {
        ...beforeMetadata,
        avatar_url: signed.signedUrl,
      },
    },
  );
  if (authError) {
    await context.serviceClient.storage.from(avatarBucket).remove([path]);
    throw authError;
  }

  try {
    await updateProfile(context.serviceClient, body.target_user, {
      avatar_url: signed.signedUrl,
      avatar_removed_at: null,
    });
  } catch (error) {
    await context.serviceClient.auth.admin.updateUserById(
      body.target_user,
      { user_metadata: beforeMetadata },
    );
    await context.serviceClient.storage.from(avatarBucket).remove([path]);
    throw error;
  }

  const oldPath = avatarPathFromUrl(beforeProfile.avatar_url);
  if (oldPath && oldPath !== path) {
    const { error: cleanupError } = await context.serviceClient.storage
      .from(avatarBucket)
      .remove([oldPath]);
    if (cleanupError) {
      throw new Error("Avatar updated, but old storage cleanup failed.");
    }
  }
  await recordAuthAction(
    context.callerClient,
    "avatar_uploaded",
    body.target_user,
    {},
  );
  return { user_id: body.target_user, avatar_url: signed.signedUrl };
}

async function removeAvatar(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  if (!validUuid(body.target_user)) {
    throw new Error("A valid target user is required.");
  }
  const beforeAuth = await getAuthUser(context.serviceClient, body.target_user);
  const beforeMetadata = beforeAuth.user_metadata ?? {};
  const { data: beforeProfile, error: profileReadError } = await context.serviceClient
    .from("profiles")
    .select("avatar_url,avatar_removed_at")
    .eq("id", body.target_user)
    .maybeSingle();
  if (profileReadError || !beforeProfile) {
    throw profileReadError ?? new Error("Profile not found.");
  }

  const { data: files, error: listError } = await context.serviceClient.storage
    .from(avatarBucket)
    .list(body.target_user, { limit: 100 });
  if (listError) throw listError;
  const paths = (files ?? []).map((file) => `${body.target_user}/${file.name}`);

  const { error: authError } = await context.serviceClient.auth.admin.updateUserById(
    body.target_user,
    {
      user_metadata: {
        ...beforeMetadata,
        avatar_url: null,
      },
    },
  );
  if (authError) throw authError;

  try {
    await updateProfile(context.serviceClient, body.target_user, {
      avatar_url: null,
      avatar_removed_at: new Date().toISOString(),
    });
  } catch (error) {
    await context.serviceClient.auth.admin.updateUserById(
      body.target_user,
      { user_metadata: beforeMetadata },
    );
    throw error;
  }

  if (paths.length > 0) {
    const { error: removeError } = await context.serviceClient.storage
      .from(avatarBucket)
      .remove(paths);
    if (removeError) {
      throw new Error("Avatar removed from profile, but storage cleanup failed.");
    }
  }

  await recordAuthAction(
    context.callerClient,
    "avatar_removed",
    body.target_user,
    {},
  );
  return { user_id: body.target_user };
}

async function suspendUser(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  if (!validUuid(body.target_user)) {
    throw new Error("A valid target user is required.");
  }
  const { error: authError } = await context.serviceClient.auth.admin.updateUserById(
    body.target_user,
    { ban_duration: "876000h" },
  );
  if (authError) throw authError;
  const { error: accessError } = await context.callerClient.rpc(
    "admin_set_account_access",
    {
      p_user: body.target_user,
      p_action: "suspend",
      p_reason: typeof body.reason === "string" ? body.reason : null,
      p_expires_at: null,
    },
  );
  if (accessError) {
    await context.serviceClient.auth.admin.updateUserById(
      body.target_user,
      { ban_duration: "none" },
    );
    throw accessError;
  }
  await recordAuthAction(
    context.callerClient,
    "account_banned",
    body.target_user,
    {},
  );
  return { user_id: body.target_user };
}

async function reactivateUser(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  if (!validUuid(body.target_user)) {
    throw new Error("A valid target user is required.");
  }
  const { error: authError } = await context.serviceClient.auth.admin.updateUserById(
    body.target_user,
    { ban_duration: "none" },
  );
  if (authError) throw authError;
  const { error: accessError } = await context.callerClient.rpc(
    "admin_set_account_access",
    {
      p_user: body.target_user,
      p_action: "restore",
      p_reason: null,
      p_expires_at: null,
    },
  );
  if (accessError) {
    await context.serviceClient.auth.admin.updateUserById(
      body.target_user,
      { ban_duration: "876000h" },
    );
    throw accessError;
  }
  await recordAuthAction(
    context.callerClient,
    "account_unbanned",
    body.target_user,
    {},
  );
  return { user_id: body.target_user };
}

async function revokeSessions(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  if (!validUuid(body.target_user)) {
    throw new Error("A valid target user is required.");
  }
  const { error: banError } = await context.serviceClient.auth.admin.updateUserById(
    body.target_user,
    { ban_duration: "1s" },
  );
  if (banError) throw banError;
  const { error: unbanError } = await context.serviceClient.auth.admin.updateUserById(
    body.target_user,
    { ban_duration: "none" },
  );
  if (unbanError) throw unbanError;

  const { error: auditError } = await context.serviceClient
    .from("admin_audit_logs")
    .insert({
      actor_id: context.caller.id,
      action: "sessions_revoked",
      target_user_id: body.target_user,
      target_type: "user",
      target_id: body.target_user,
      metadata: {},
    });
  if (auditError) throw auditError;
  return { user_id: body.target_user };
}

async function deleteUser(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  if (!validUuid(body.target_user)) {
    throw new Error("A valid target user is required.");
  }
  if (body.target_user === context.caller.id) {
    throw new Error("You cannot delete your own account.");
  }

  const { error: prepareError } = await context.callerClient.rpc(
    "admin_prepare_user_deletion",
    { p_user: body.target_user },
  );
  if (prepareError) throw prepareError;

  const { data: authUser, error: getError } =
    await context.serviceClient.auth.admin.getUserById(body.target_user);
  if (getError && getError.message !== "User not found") throw getError;
  if (authUser?.user) {
    const { error: deleteError } =
      await context.serviceClient.auth.admin.deleteUser(body.target_user);
    if (deleteError) throw deleteError;
  } else {
    const { error: profileDeleteError } = await context.serviceClient
      .from("profiles")
      .delete()
      .eq("id", body.target_user);
    if (profileDeleteError) throw profileDeleteError;
  }

  await recordAuthAction(
    context.callerClient,
    "user_deleted",
    body.target_user,
    {},
  );
  return { user_id: body.target_user };
}

async function repairUserProfile(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  if (!validUuid(body.target_user)) {
    throw new Error("A valid target user is required.");
  }
  const { data, error } = await context.callerClient.rpc(
    "admin_repair_user_profile",
    { p_user: body.target_user },
  );
  if (error) throw error;
  const { error: auditError } = await context.serviceClient
    .from("admin_audit_logs")
    .insert({
      actor_id: context.caller.id,
      action: "user_profile_repaired",
      target_user_id: body.target_user,
      target_type: "user",
      target_id: body.target_user,
      metadata: { source: "admin-auth" },
    });
  if (auditError) throw auditError;
  return data;
}

async function getUserDetails(
  context: Awaited<ReturnType<typeof authorizedContext>>,
  body: Record<string, unknown>,
) {
  if (!validUuid(body.target_user)) {
    throw new Error("A valid target user is required.");
  }
  const { data, error } = await context.callerClient.rpc(
    "admin_get_user_details",
    { p_user: body.target_user },
  );
  if (error) throw error;
  const result = data as {
    profile?: { avatar_url?: string };
  };
  const path = avatarPathFromUrl(result?.profile?.avatar_url);
  if (path && result.profile) {
    const { data: signed, error: signedError } = await context.serviceClient.storage
      .from(avatarBucket)
      .createSignedUrl(path, 60 * 60);
    if (!signedError && signed?.signedUrl) {
      result.profile.avatar_url = signed.signedUrl;
    }
  }
  return result;
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return errorResponse("Method not allowed.", 405);
  }

  try {
    const context = await authorizedContext(request);
    const body = await request.json() as Record<string, unknown>;
    const action = typeof body.action === "string" ? body.action : "";

    if (action === "create_user") return jsonResponse(await createUser(context, body));
    if (action === "promote_super_admin") {
      return jsonResponse(await promoteSuperAdmin(context, body));
    }
    if (action === "revoke_super_admin") {
      return jsonResponse(await revokeSuperAdmin(context, body));
    }
    if (action === "transfer_super_admin") {
      return jsonResponse(await transferSuperAdmin(context, body));
    }
    if (action === "update_email") return jsonResponse(await updateEmail(context, body));
    if (action === "set_password") return jsonResponse(await setPassword(context, body));
    if (action === "send_password_reset") {
      return jsonResponse(await sendPasswordReset(context, body));
    }
    if (action === "update_user") return jsonResponse(await updateUser(context, body));
    if (action === "upload_avatar") return jsonResponse(await uploadAvatar(context, body));
    if (action === "remove_avatar") return jsonResponse(await removeAvatar(context, body));
    if (action === "suspend_user") return jsonResponse(await suspendUser(context, body));
    if (action === "reactivate_user") return jsonResponse(await reactivateUser(context, body));
    if (action === "revoke_sessions") return jsonResponse(await revokeSessions(context, body));
    if (action === "delete_user") return jsonResponse(await deleteUser(context, body));
    if (action === "repair_user_profile") {
      return jsonResponse(await repairUserProfile(context, body));
    }
    if (action === "get_user_details") return jsonResponse(await getUserDetails(context, body));
    return errorResponse("Unsupported action.", 400);
  } catch (error) {
    const status = typeof error === "object" && error !== null && "status" in error
      ? Number((error as { status?: number }).status)
      : 400;
    const message = error instanceof Error
      ? error.message
      : typeof error === "object" && error !== null && "message" in error
        ? String((error as { message?: unknown }).message ?? "The request failed.")
        : "The request failed.";
    return errorResponse(message, status || 400);
  }
});
