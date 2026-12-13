import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const read = path => readFile(new URL("../" + path, import.meta.url), "utf8");

test("public signup creates a review request, not an Auth identity", async () => {
  const source = await read("assets/js/pages/auth-pages.js");
  assert.match(source, /client\.functions\.invoke\(\s*"registration-request"/);
  assert.doesNotMatch(source, /client\.auth\.signUp\s*\(/);
  assert.match(source, /No account is created until approval/);
});

test("email rate limiting occurs only after Turnstile succeeds", async () => {
  const source = await read("supabase/functions/registration-request/index.ts");
  const captcha = source.indexOf("const captchaValid = await verifyTurnstile");
  const emailLimit = source.indexOf('const emailLimit = await serviceClient.rpc("consume_registration_request_rate_limit"');
  const submit = source.indexOf('serviceClient.rpc("submit_registration_request"');
  assert.ok(captcha > 0 && emailLimit > captcha && submit > emailLimit);
});

test("registration Edge Function only accepts a service-role key", async () => {
  const source = await read("supabase/functions/registration-request/index.ts");
  assert.match(source, /value\.startsWith\("sb_secret_"\)/);
  assert.match(source, /jwtRole\(value\) === "service_role"/);
  assert.match(source, /if \(!serviceClient\)/);
});

test("approved invitations use the dedicated password acceptance page", async () => {
  const edge = await read("supabase/functions/admin-auth/index.ts");
  const page = await read("pages/auth/invite.html");
  const script = await read("assets/js/pages/invite-acceptance.js");
  assert.match(edge, /pages\/auth\/invite\.html/);
  assert.match(page, /invite-acceptance\.js/);
  assert.match(script, /auth\.client\.auth\.updateUser\(\{ password \}\)/);
  assert.match(script, /get_my_access/);
});

test("public share endpoints enforce current Admin-controlled membership", async () => {
  const migration = await read("supabase/migrations/20261213130000_share_access_revocation_hardening.sql");
  assert.equal((migration.match(/has_track_access\(sl\.user_id, sl\.track_id\)/g) || []).length, 1);
  assert.match(migration, /get_track_share_task_reviews/);
  assert.match(migration, /get_shared_progress/);
  assert.match(migration, /revoke all on function public\.get_shared_progress/);
});
