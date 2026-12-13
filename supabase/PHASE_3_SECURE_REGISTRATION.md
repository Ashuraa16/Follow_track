# Phase 3 — Secure public registration and authentication

## Public registration flow

The signup page no longer calls \`supabase.auth.signUp()\`. It submits a request to the \`registration-request\` Edge Function. The function:

- accepts only configured browser origins;
- enforces JSON content type and a 16 KB request limit;
- validates and normalizes applicant fields;
- requires Cloudflare Turnstile verification;
- HMACs the client IP and normalized email with a server-only pepper;
- applies atomic IP and email rate limits through the Phase 1 database RPC;
- stores the request through the service-role-only submission RPC;
- returns a generic accepted response that does not reveal whether an email or username already exists.

No password is collected or stored. No Auth user/profile is created at submission time.

## Required Supabase secrets and public setting

Before production rollout, disable direct public signup in Supabase Authentication settings (Email provider: turn off **Allow new users to sign up**). The repository's `supabase/config.toml` also sets `[auth].enable_signup = false` for local/config-managed environments. Admin-issued invitations remain the only intended way to create a new Auth identity.

Before enabling registration, configure these Edge Function secrets in the Supabase project:

- \`TURNSTILE_SECRET_KEY\`: Cloudflare Turnstile server secret.
- \`REGISTRATION_RATE_LIMIT_HMAC_SECRET\`: a randomly generated secret with at least 32 characters. Keep it private and stable so rate-limit fingerprints remain consistent.
- \`FOLLOWTRACK_ALLOWED_ORIGINS\`: comma-separated exact origins, including the production HTTPS origin and any development origin that should be allowed.
- \`SUPABASE_SECRET_KEY\` or the project's supported server-side service key environment variable. The existing \`admin-auth\` function already uses the project's secret-key discovery pattern.

Set the public Turnstile site key in \`assets/js/core/config.js\` as \`turnstileSiteKey\`. It is intentionally blank in this branch because a site key must be created for the owner's Cloudflare account. The page fails closed while the site key or server secret is missing.

Do not put the Turnstile secret or Supabase secret key in frontend files.

## Invitation and login

- The Super Admin approves or rejects the request.
- Approval marks the request as approved and invitation pending.
- The Super Admin Edge Function action sends the Supabase Auth invitation.
- Supabase creates the unconfirmed Auth identity only at this point. The existing \`on_auth_user_created\` trigger initializes the profile and related account rows.
- The invitation redirects to the dedicated `/pages/auth/invite.html` acceptance page. That page verifies the invited session, checks that the account is active, and requires the applicant to set and confirm a password before redirecting to the learner dashboard.
- Configure the exact invitation redirect URL in Supabase Auth's allowed redirect URLs and set `SIGNUP_INVITE_REDIRECT_URL=https://followtrack-henna.vercel.app/pages/auth/invite.html` in the Edge Function environment.
- Existing accounts can continue using the current login and password recovery pages.

## Deployment state

All changes are staged on \`feature/platform-foundation-phase-1\`. The public Edge Function and updated \`admin-auth\` source have not been deployed. No database migration has been applied to production and no Vercel production deployment has been made.

Registration cannot be enabled until the owner supplies/configures the Cloudflare Turnstile site and secret keys and the Supabase migration-history blocker in \`PHASE_1_FOUNDATION.md\` is resolved.
