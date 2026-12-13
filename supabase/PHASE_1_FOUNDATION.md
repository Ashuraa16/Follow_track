# Phase 1 — Backend foundation

This phase adds the database contract for admin-reviewed account registration. It is staged on the Git branch `feature/platform-foundation-phase-1`; it has **not** been applied to the live Supabase project and has **not** been deployed to Vercel.

## New migration

`migrations/20261213090000_registration_request_foundation.sql`

### Database objects

- `public.registration_requests`: stores applicant identity, review state, invitation state, reviewer, timestamps, and bounded reviewer/request notes. It does not store passwords or invitation tokens.
- `public.registration_request_rate_limits`: stores only opaque HMAC fingerprints and fixed-window counters. It does not store raw IP addresses or raw email addresses.
- `public.consume_registration_request_rate_limit(text, integer, integer)`: atomically consumes a server-side rate-limit bucket.
- `public.submit_registration_request(text, text, text, text)`: validates and records a request without creating an Auth user or profile.
- `public.admin_get_registration_request_summary()`: returns pending and invitation-retry counts for the Super Admin dashboard.
- `public.admin_list_registration_requests(text, text, integer, integer)`: returns a paginated, searchable request queue.
- `public.admin_review_registration_request(uuid, text, text)`: approves or rejects a pending request and writes an immutable admin audit event.

## Security model

- RLS is enabled on both new tables.
- `anon` and `authenticated` receive no direct table privileges.
- Public RPCs are not granted to `anon`. The future public Edge Function must validate input, enforce CAPTCHA and IP/email throttling, then call the submission and rate-limit RPCs with a server-side secret key.
- Rate-limit keys must be HMAC-SHA-256 fingerprints produced inside the Edge Function using a dedicated `REGISTRATION_RATE_LIMIT_HMAC_SECRET`. Never send raw IP addresses to Postgres or expose the HMAC secret to the browser.
- Admin RPCs require the existing `public.assert_super_admin()` guard and are executable only by authenticated callers. The guard verifies both the Super Admin role and active account status.
- Approval only changes the review state to `approved` and invitation state to `pending`. It does not create an Auth user. A later trusted Edge Function action must send the Supabase Auth invitation. This keeps account creation behind the approval boundary.
- Existing account/profile creation triggers remain unchanged. They run only after the approved invitation creates an Auth user.

## Subsequent phases implemented on the feature branch

The planned follow-on work is now staged on the same isolated feature branch:

1. Public registration Edge Function with origin validation, request-size limits, Cloudflare Turnstile verification, HMAC IP/email throttling, and service-role-only request submission.
2. Super Admin request queue with pending counts, applicant details, approval/rejection, invitation retry, and audit records.
3. Admin-issued Supabase Auth invitations and a dedicated invitation password-acceptance page. Direct public signup is disabled in the repository configuration.
4. Public guest dashboard using scoped public-track RPCs and IndexedDB with localStorage fallback, export, and restore.
5. Idempotent guest-progress migration restricted to tracks already assigned by the Super Admin. XP and streak totals remain server-owned.
6. Super Admin-only public/private visibility controls and share-link resolution that never grants membership.
7. Security hardening so existing share links stop working when the owner loses account or track access.

See PHASE_2_REGISTRATION_ADMIN.md through PHASE_7_SECURITY_RELEASE_READINESS.md for the implementation details and remaining release gates.

## Migration-history blocker

The remote project currently reports 12 applied migration versions, ending at `20261212180634`. The repository contains many legacy SQL files without timestamp-prefixed migration names, and also contains later timestamped/unregistered changes. Some of those changes appear to be represented in the live schema, but the remote migration ledger does not record all repository files.

Do not run `supabase db push`, migration repair, or apply this migration to production until the team has:

- mapped each remote migration version to its exact source SQL;
- compared the live schema with the repository's unregistered changes;
- determined whether each unregistered change was applied manually or through another workflow;
- created a clean, timestamped migration history without replaying existing DDL;
- run the migration against a disposable Supabase development branch or local database;
- reviewed a dry-run plan before production deployment.

Supabase migration history and Git migration files are separate records. Reconciliation must be completed before any production migration push.

## Phase 1 verification status

- [x] Live schema, RLS, trigger, function, and migration history inspected.
- [x] New migration staged on an isolated Git feature branch.
- [x] Public table access revoked; admin operations guarded by the existing Super Admin authorization function.
- [x] Public submission RPC restricted to `service_role`; no direct anonymous database write path.
- [x] No live database schema changes made.
- [x] No Vercel production deployment made.
- [ ] Execute migration on an isolated database and run permission/constraint tests. This requires a disposable Supabase branch or local database; no such isolated database has been provisioned in this phase.
