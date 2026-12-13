# Phase 7 — Security review and release readiness

## Production baseline inspected (read-only)

The connected Supabase production project was inspected through catalog queries and the Supabase security issue report. No production schema, Auth setting, Edge Function, secret, or Vercel deployment was changed.

### Existing authorization controls

- All 38 public application tables inspected had RLS enabled.
- Direct anonymous reads of private account, curriculum, progress, and share-link tables were not granted.
- has_track_access(user_id, track_id) checks account activity, an existing user-track membership, Admin removal (admin_removed_at), and active track restrictions.
- Every existing admin_* SECURITY DEFINER function checked in the production catalog contains assert_super_admin(). The Supabase linter reports these because it detects the SECURITY DEFINER privilege boundary but does not reason about the function body.
- Three tables (account_restrictions, admin_audit_logs, user_roles) have RLS enabled and no direct policies. Their browser-role table privileges are revoked; this is an intentional deny-by-default configuration.

### Findings and staged remediation

1. **Public share endpoints did not consistently re-check current access.**
   - The original get_track_share, get_track_share_task_reviews, and legacy get_shared_progress checked active share-link state and non-archived membership, but did not call has_track_access.
   - This meant a link could remain readable after an Admin removed the member's access or blocked the account.
   - Staged migration: 20261213130000_share_access_revocation_hardening.sql.
   - It rewrites all three functions to call has_track_access, revokes the unused legacy get_shared_progress browser grant, and removes browser execution from unused check_username_available and internal rls_auto_enable.
   - The two current share-page RPCs remain anonymous by design because a share code is a read-only bearer link; the link now stops working as soon as canonical account/track access is revoked.

2. **Registration email rate-limit denial-of-service edge case.**
   - The first implementation consumed the per-email rate limit before CAPTCHA verification. Someone could submit invalid CAPTCHA attempts against another person's email and exhaust that email's quota.
   - The Edge Function now consumes the IP bucket first, verifies Turnstile, and only then consumes the email bucket.
   - The rate-limit table uses HMAC fingerprints only and performs bounded stale-row cleanup during rate-limit calls.

3. **Invitation acceptance was missing a dedicated password-setup page.**
   - Approved invitations now redirect to /pages/auth/invite.html.
   - The page verifies the invited session and active-account status before allowing password creation.
   - Browser tests cover valid invitation, expired invitation, and blocked account behavior.

4. **Topic progress mapping could omit child topics.**
   - The authenticated dashboard now loads all topic rows before constructing the same flattened topic ID order used by the curriculum renderer and guest migration.
   - Server-side mapping uses deterministic module, root, and child sort keys so duplicate positions do not cause progress to attach to the wrong topic.

5. **Auth leaked-password protection is disabled in the production project.**
   - Supabase's security report currently flags this setting.
   - Supabase documents that leaked-password protection uses the Have I Been Pwned Pwned Passwords API and is available on Pro plan and above.
   - This is an Auth Dashboard setting, not a migration. Enable it in Authentication → Settings if the project's plan supports it.

## CI verification

The GitHub Actions workflow on feature/platform-foundation-phase-1 runs:

- Node unit tests for guest storage and registration/security regression checks.
- JavaScript syntax checks for the dashboard, auth, Admin, route guard, guest storage, share import, and invitation acceptance code.
- Deno type checks for both Supabase Edge Functions.
- Playwright browser tests for invitation acceptance, expired links, and blocked accounts.

The workflow has completed successfully for the staged implementation commits. Re-run the quality gate after any final changes before release.

## Staging and production release blockers

The following are intentionally not performed:

- No Supabase production migration was applied.
- No Supabase Edge Function was deployed.
- No Auth provider or redirect setting was changed.
- No Vercel deployment was made.
- No production data was changed.

Before production rollout:

1. Create a disposable Supabase development branch and apply the new migrations in timestamp order.
2. Run all SQL security smoke tests against that isolated database, including registration, guest progress migration, Admin visibility, and share revocation.
3. Resolve the migration-history drift recorded in MIGRATION_HISTORY_AUDIT.md; do not blindly run supabase db push or migration repair.
4. Configure the Turnstile site key in assets/js/core/config.js.
5. Configure Edge Function secrets: TURNSTILE_SECRET_KEY, REGISTRATION_RATE_LIMIT_HMAC_SECRET, FOLLOWTRACK_ALLOWED_ORIGINS, and SIGNUP_INVITE_REDIRECT_URL. Confirm the existing Supabase server-side secret key is available to both Edge Functions.
6. Add https://followtrack-henna.vercel.app/pages/auth/invite.html to Supabase Auth's allowed redirect URLs.
7. Disable direct public signup in Supabase Auth settings. Admin-issued invitations remain the only intended path for new accounts.
8. Configure and test the invitation email template and SMTP delivery.
9. Enable leaked-password protection if supported by the project's Supabase plan.
10. Run end-to-end staging tests: request submission, duplicate handling, approval/rejection, invite acceptance, account blocking, public guest progress, backup/restore, guest-to-account migration, track assignment, share-link revocation, and Super Admin visibility changes.
11. Only after the owner approves the release, reconcile and deploy the production database, Edge Functions, and Vercel site together.

## Isolated database test limitation

A Supabase development branch was not created. The Supabase branch tool required a separate cost confirmation before provisioning because development branches can incur hourly compute charges. Therefore, SQL migrations and SQL smoke tests remain unexecuted; GitHub CI success is not a substitute for database execution.
