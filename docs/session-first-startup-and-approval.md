# Follow Track — Session-first startup and approval transition

## Scope

This release changes browser startup and the transition from pending approval to an active account. It intentionally reuses the existing Supabase access and track-submission APIs. No database schema change is required.

## Backend contract (existing)

- `get_my_access()` is the authoritative source for role, Special User capability, account status, and restrictions.
- `submit_learningquest_v1(p_pack)` submits a locally created track using the same review rules as normal track creation. Regular users' tracks remain subject to administrator review; Special Users retain the existing automatic-approval behavior.
- `user_tracks` membership is the signal that a submitted track has actually been assigned to the account.
- `merge_guest_track_progress(p_track, p_progress)` merges local progress only after the user has membership in the target track.
- The browser approval receipt remains a status reminder only. It does not authenticate a user or grant access.

## Frontend changes

1. The route guard now treats `pending_approval` as a valid authenticated-but-limited state and routes it to the learner dashboard. It does not sign the user out during its periodic access recheck.
2. Signup no longer immediately signs out a user when Supabase returns a valid session. A valid session opens the local-only dashboard; if email confirmation is required and no session is returned, the existing confirmation flow remains.
3. The dashboard starts an approval monitor for pending accounts. It checks every 20 seconds and checks again when the tab becomes visible. Transient network errors do not discard the local workspace or session.
4. When approval is detected, the dashboard reinitializes using the same session and checks for the pending local workspace.
5. The local track is submitted once and its returned cloud ID is written into the local snapshot before further sync work. This makes retries idempotent from the browser's perspective.
6. If the submitted track is awaiting administrator review, the local snapshot and progress are retained. Once the track is assigned to the user, progress is merged and the local snapshot is removed only after successful confirmation.

## Important behavior

- Approval of the account does not bypass the separate track-review workflow for regular users.
- A pending user's local track is submitted after account approval. It may remain unavailable in the cloud library until a Super Admin approves/assigns that track.
- A valid session is required for automatic in-app transition. If the user has signed out or the session has expired, they must sign in again. The approval receipt is not a login credential.
- Passwords and service-role credentials are never stored in browser storage.

## Manual test checklist

- [ ] Existing active regular user opens login URL while signed in: redirected to dashboard.
- [ ] Existing active Super Admin opens login URL while signed in: redirected to admin.
- [ ] Pending user opens login URL while signed in: redirected to dashboard without sign-out.
- [ ] Pending user opens dashboard: local workspace loads and remains editable.
- [ ] Pending user reloads dashboard: same local track and progress are restored.
- [ ] Pending user is approved while dashboard remains open: status changes without re-login and local track submission begins.
- [ ] Regular approved user with a local track: track is submitted for track review; local snapshot remains until track membership exists.
- [ ] Once track membership exists: local progress merges and snapshot is removed.
- [ ] Special User approval path: existing auto-approval behavior remains intact.
- [ ] Expired session: dashboard redirects to login; local snapshot is not deleted.
- [ ] Guest shared-track route remains usable without an authenticated session.
- [ ] Restricted/deactivated account remains blocked.
- [ ] Offline approval check: local workspace remains available; monitoring retries when connection/tab visibility returns.

## Release note

This is a frontend-only startup/authentication change. Existing database functions are reused; the migration history was checked and no new migration was applied.
