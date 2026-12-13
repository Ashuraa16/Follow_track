# Phase 6 — Super Admin access and visibility enforcement

## Authority model

The canonical track access model remains Admin-controlled:

- A creator may submit a learning track into the canonical database.
- Submission does not grant the creator membership or ownership authority.
- Only the Super Admin can assign/remove user-track membership, block accounts, restrict track access, or change a track between \`public\` and \`private\`.
- Public tracks are guest-readable through the scoped catalogue RPCs.
- Private tracks are visible only to users with an active Super Admin assignment.
- A share code never grants access.

## Changes

- Added \`admin_set_track_visibility(uuid,text)\`, which calls \`assert_super_admin()\`, validates the visibility value, updates the track, and writes an audit-log entry.
- Added a public/private control to each Super Admin track card. It displays the current guest visibility and explains the access consequences.
- Added \`resolve_track_share_for_member(text)\`. It resolves a share code only when the signed-in user already has access to the referenced track.
- Updated the share-code login flow to use the resolver instead of the revoked \`import_track_from_share\` RPC. Users without an assignment receive a clear instruction to contact the Super Admin; the pending code is retained for a later retry.
- Kept direct share-based membership import revoked.

## Verification

- [x] Admin-only visibility RPC and UI staged.
- [x] Share resolution checks active account and existing track assignment.
- [x] No share-code path inserts \`user_tracks\` membership.
- [x] Tests added for RPC grants, SECURITY DEFINER checks, and mutation-policy boundaries.
- [x] Admin, auth, route-guard, share-import, guest-storage, and dashboard JavaScript syntax checks passed.
- [ ] Run SQL policy tests against an isolated Supabase database.
- [ ] Verify end-to-end Super Admin visibility changes and share-code denial/acceptance in a browser.
