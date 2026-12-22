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


## Access-state navigation model (December 2026)

The application treats access mode as an explicit state, not as a single signed-in boolean.

| State | Authority / persistence | Navigation contract |
|---|---|---|
| Offline learner | Browser local storage; no authenticated account | Learning workspace, local track library, sign in, create account. No sign-out action. |
| Shared-track guest | Shared-track guest snapshot in browser storage | Shared learning experience and account creation/sign-in entry points. No account-only actions. |
| Pending account | Supabase-authenticated identity, but learning content and progress remain local until approval | Learning and local track actions, visible pending status, sign out. No cloud track management or admin controls. |
| Approved learner | Supabase Auth + profile, membership and cloud progress | Full learner navigation and cloud sync. |
| Approved Super Admin | Approved account with `super_admin` role | Learner workspace plus admin dashboard return action and admin-only live notification bell. |
| Rejected / removed account | No active account session; browser rejection marker and preserved local snapshot | Offline learning, sign in with another account, create account. Explain that administrator contact is required for review. |

### State-transition rules

- A pending account must not be signed out merely because an approval receipt exists in local storage. The receipt is a status-check capability, not proof that the current session is pending.
- A rejected account transition preserves the user-scoped local snapshot, stores a browser-side rejected-state marker, signs out the revoked session, and opens the offline workspace with an explicit rejected-state label.
- Signing out from the learner dashboard returns to the offline workspace, not to a dead-end login screen.
- A fresh signup or successful active-account login clears a stale rejected-state marker.
- A transient network/API failure is not a rejection. Keep the current workspace and retry access validation.
- Offline and shared-track guest sessions never expose account sign-out or cloud-only track-management actions.
- Pending accounts retain their local workspace and can sign out to continue in offline mode.
- The one-track offline limit remains enforced locally; additional cloud tracks require an approved account.

### Additional regression checks

- [ ] Offline learner has no Sign out option in any menu or navbar.
- [ ] Offline learner can navigate from learning to sign in/sign up and return without losing local progress.
- [ ] Pending account keeps its session and workspace on reload; the pending status is visible in navigation.
- [ ] Pending account can sign out and continue offline with the same local track and progress.
- [ ] Rejected account receives a clear explanation and can continue offline after session revocation.
- [ ] Rejected marker is cleared after a fresh signup or a successful approved login.
- [ ] Approved user gets cloud library actions; Super Admin additionally gets admin return navigation and the admin notification bell while learning.
- [ ] A network failure during access validation does not sign the user out or erase local data.
