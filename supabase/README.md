# followTrack Supabase setup

## Frontend structure

The browser app is served from the workspace root over HTTP:

- `index.html` is the public landing page.
- `pages/auth/login.html`, `pages/auth/signup.html`, and `pages/auth/forgot-password.html` are public authentication pages.
- `pages/app/dashboard.html` is the protected dashboard.
- `pages/admin/index.html` is the protected Super Admin control center.
- `assets/js/core/supabase-client.js` creates the only shared browser Supabase client.
- `assets/js/core/auth-manager.js` owns the browser authentication subscription.
- `assets/js/core/access-manager.js` reads trusted role and account status through `get_my_access()`.
- `assets/js/core/route-guard.js` controls public/private URL behavior.

Serve the root at `http://127.0.0.1:5500/` and open `index.html`. The protected dashboard redirects logged-out visitors to `/pages/auth/login.html` and does not initialize private dashboard state before authentication is resolved.

The Super Admin route uses the same login and Supabase client as the learner app. Login and landing-page routing use the `get_my_access()` RPC response; `/pages/admin/index.html` checks the same trusted role before exposing admin data. Normal accounts are redirected to the dashboard. Apply and verify `migrations/follow_track_super_admin_20261212.sql` before enabling this route in a deployed app. The current control center supports overview, user/profile and account-access operations, track listing, per-track access actions, and audit-log viewing; Auth Admin API operations and canonical content/progress editing require additional server-side functions and are not implemented by this migration.

The tracker uses the Supabase project `followTrack` in Mumbai. Its browser client uses the public publishable key in `assets/js/core/config.js`; never put a `sb_secret_` key or database password in the HTML.

## Database

The tracker uses normalized profile, track, membership, content, and per-track progress tables. [`schema.sql`](./schema.sql) is the baseline schema snapshot; the dated SQL files add the related RPCs, constraints, and policies. The legacy `follow_track_data` table is retained for migration compatibility and is not the active track library.

Apply SQL files only to a project whose schema matches their assumptions. Do not apply a fresh-backend setup file over an existing production project.

## Shared progress

Apply [`follow_track_get_track_share_20261211.sql`](./migrations/follow_track_get_track_share_20261211.sql) to install the public `get_track_share(text)` RPC used by `pages/share.html`. It grants RPC execution to `anon` and `authenticated` without granting direct access to progress tables.

## Track library removal

Apply [`follow_track_safe_library_removal.sql`](./migrations/follow_track_safe_library_removal.sql) to install the authenticated `remove_track_from_library(uuid)` and `set_workspace_item_progress(uuid,text)` RPCs and the user-scoped `workspace_item_progress` table. Installing the migration does not remove any data.

**Remove Track** deletes only the signed-in user's membership and track-specific data. Existing foreign-key cascades remove that member's progress, focus sessions, reward claims, history, share links, and workspace progress; the RPC also clears that user's active-track pointer and track-scoped daily activity. Shared track content, other members' access and progress, and account-wide XP, achievements, rank, and league history are preserved. An owner cannot remove their membership while other active members remain; transfer ownership or resolve those memberships first.

Workspace completion is now stored per user. Legacy `workspace_items.status` and `completed_at` values remain in place but are not used to initialize personal progress because their original owner cannot be determined. The dashboard reads and writes only the signed-in user's workspace progress.

The migration also extends `reset_track_progress(uuid)` to clear that user's workspace progress for the selected track.

## Run and sign in

Open `/pages/app/dashboard.html` through an HTTP server (for example, VS Code Live Server), not as a `file://` page. Supabase email confirmation requires an HTTP/HTTPS redirect URL.

In Supabase, open **Authentication → URL Configuration** and set the Site URL to your Live Server origin. Add the corresponding redirect URL, for example:

- `http://127.0.0.1:5500/**`
- `http://localhost:5500/**`

Use the port and host shown by your Live Server if they differ. Add the deployed HTTPS origin to the redirect allow-list before using a deployment.

Create an account in the tracker with email and password. If email confirmation is enabled, confirm the email first, then sign in. Follow Track never imports browser-local data automatically. If you recognize data saved on this browser, expand **Recover browser-only data**, confirm that it belongs to you, and download the available track and progress backups. Import them only after signing into the account that should own them.

`file://` and Live Server have separate browser storage origins. If your old data is on the `file://` page, open that page, sign in or open the sign-in card, then use **Recover browser-only data** to download the backups before switching origins. On Live Server, sign in, import the track file first, then import the progress backup.

## Missing profile recovery

The app validates an existing Supabase session before loading account data. If a valid Auth user has no `public.profiles` row, apply [`follow_track_profile_recovery_20261209.sql`](./follow_track_profile_recovery_20261209.sql) to install the authenticated-only `ensure_current_profile()` RPC, then use **Retry profile recovery** in the app. The RPC derives the user ID from `auth.uid()`, returns an existing profile unchanged, and creates only the missing profile row. Review the SQL against the live schema before applying it; it does not delete or reset existing data.
