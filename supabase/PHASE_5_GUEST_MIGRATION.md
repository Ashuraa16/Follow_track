# Phase 5 — Guest progress migration

## Eligibility and access

Guest progress is stored per canonical public track ID. After a user signs in, the app reads the local guest records and compares them with the user's current Super Admin-assigned track memberships.

Only records for tracks already assigned to that authenticated, active account are submitted to the migration RPC. Unassigned tracks remain in IndexedDB. A blocked account or revoked track access cannot migrate progress.

## Database migration

\`migrations/20261213110000_guest_progress_migration.sql\` adds:

- \`guest_migration_receipts\`: a private idempotency ledger keyed by user and migration UUID.
- \`migrate_guest_track_progress(uuid, uuid, jsonb)\`: an authenticated, SECURITY DEFINER RPC that validates account status, track assignment, content version, payload size, and per-list bounds.
- \`focus_sessions.origin\`: provenance distinguishing native sessions from imported guest sessions.
- Curriculum content-version triggers for track metadata, modules, topics, interview questions, practice tasks, and rewards.

The migration RPC computes canonical database IDs and syllabus ordering on the server. It does not trust IDs supplied by the browser. It merges progress by stable database IDs:

- completed topics are unioned; existing cloud completion is preserved;
- topic mastery uses the higher of the existing and imported mastery;
- interview question state uses the higher state;
- practice completion/review flags are merged;
- claimed rewards are inserted idempotently;
- completed focus sessions are imported with \`origin = guest_import\`;
- an active guest focus session is restored only if the account does not already have an active session for that track.

A receipt and all progress writes commit in one transaction. Repeating the same migration UUID and payload returns the original result. Reusing the UUID with a different payload is rejected.

## Integrity rules

- A guest snapshot is migrated only when its content version matches the current canonical track version. If curriculum content changed, the local snapshot is retained rather than mapping indexes to the wrong topics.
- Curriculum triggers increment \`learning_tracks.content_version\` for content and metadata edits, so the version check covers all exported curriculum tables.
- The current guest state stores completion indexes but not per-topic or per-task completion timestamps. Newly imported completion timestamps are therefore set to migration time; existing cloud timestamps are preserved. The migration does not fabricate an earlier completion history.
- The migration does not award XP or trust guest streaks, daily activity totals, or XP counters. Those remain server-owned. Imported focus sessions are marked as guest imports and do not award XP or inflate activity totals.
- Local data is deleted only after the RPC confirms a completed migration. If a focus session cannot be restored because another active session exists or its state is invalid, the completed progress is merged but the local record is retained for backup/review.
- Migration failures, missing assignments, and content-version mismatches never delete local guest records.

## Frontend integration

The authenticated initialization now:
1. loads the account profile and assigned tracks;
2. flushes any pending guest IndexedDB writes;
3. submits eligible guest track records with a persisted idempotency key;
4. deletes only successfully migrated local records;
5. reloads cloud progress if any migration completed.

The operation is best-effort and does not prevent a valid user from signing in. Failed records remain local and can be retried later.

## Verification status

- [x] Idempotent receipt and transactional merge path staged.
- [x] Track assignment and active-account checks included.
- [x] Content-version mismatch handling included.
- [x] Local deletion occurs only after confirmed completion.
- [x] XP/streak are not trusted from browser state.
- [x] Database privilege smoke test added.
- [ ] Execute database tests and browser migration scenarios against an isolated Supabase environment before production rollout.
