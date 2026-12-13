# Supabase migration history audit — 2026-12-13

## Scope

This audit compares the connected project's migration registry with the repository's \`supabase/migrations\` directory. It is a release gate. No production migration, schema mutation, Edge Function deployment, or Vercel deployment was performed as part of this audit.

## Remote migration registry

The connected project reports these recorded versions:

| Version | Remote name | Repository source |
|---|---|---|
| 20261211210540 | repair_idempotent_track_import_membership | No exact local filename found |
| 20261211211112 | follow_track_super_admin_20261212 | \`follow_track_super_admin_20261212.sql\` |
| 20261212082845 | admin_super_admin_transfer_safety_20261212 | \`admin_super_admin_transfer_safety_20261212.sql\` |
| 20261212085613 | admin_user_directory_repair_20261212 | \`admin_user_directory_repair_20261212.sql\` |
| 20261212090900 | admin_bulk_delete_and_create_fix_20261212 | \`admin_bulk_delete_and_create_fix_20261212.sql\` |
| 20261212091316 | admin_username_precheck_20261212 | \`admin_username_precheck_20261212.sql\` |
| 20261212092505 | track_guide_public_catalogue_20261212 | \`track_guide_public_catalogue_20261212.sql\` |
| 20261212095806 | follow_track_prevent_admin_deleted_reimport_20261212 | \`follow_track_prevent_admin_deleted_reimport_20261212.sql\` |
| 20261212101013 | follow_track_user_track_realtime_20261212 | \`follow_track_user_track_realtime_20261212.sql\` |
| 20261212172041 | follow_track_member_visibility_and_assignment_notice_20261213 | Candidate: \`follow_track_member_visibility_and_assignment_notice_20261212.sql\` (date suffix differs; not treated as a confirmed match) |
| 20261212180628 | fix_shared_track_import_and_lossless_export_20261212 | No exact local filename found; nearby share/export scripts are not assumed equivalent |
| 20261212180634 | install_shared_track_import_rpc_20261212 | No exact local filename found; \`follow_track_import_track_from_share_20261212.sql\` is a candidate only |

## Live schema cross-check

Read-only inspection of the connected database confirms:

- \`has_track_access(uuid,uuid)\` is present and checks active account state, a valid \`user_tracks\` membership, admin removal, and active track restrictions.
- \`is_track_member(uuid)\` delegates to \`has_track_access(auth.uid(), track)\`.
- \`submit_learningquest_v1(jsonb)\` is present. It creates/imports the canonical track but removes a creator's membership when no existing membership is present. This preserves Admin-controlled assignment.
- \`remove_track_from_library(uuid)\` is present and deletes the current user's membership/progress without deleting shared canonical track content.
- RLS policies on \`learning_tracks\` and \`user_tracks\` restrict insert/update/delete to \`is_super_admin()\`.
- Curriculum mutation policies on modules, topics, questions, tasks, workspace items/sections, and share links are Super Admin-only.
- The new registration, guest catalogue, guest migration, visibility, and share-resolution RPCs are not present in production; they remain branch-only.

The live Admin-only policy set corresponds to the local `20261213000000_admin_controlled_track_access.sql`, but that version is not recorded in the remote migration registry. The live membership-removal function corresponds to the local unversioned `follow_track_membership_removal_independent_20261213.sql`, also absent from the registry.

These observations show that some local SQL scripts were applied to the live schema without corresponding migration-registry entries, or the registry/source history has drifted.

## Why automatic migration push is blocked

The repository currently contains numerous SQL files under \`supabase/migrations\` without the 14-digit timestamp prefix expected by the Supabase migration workflow. In addition, two remote migration names do not have an exact source file in the current directory, and some live schema changes are absent from the remote migration registry.

Blindly running \`supabase db push\`, renaming files, or using \`migration repair\` could replay DDL, skip missing changes, or falsely mark a migration as applied. Do not use those commands until the source/history mapping is reconciled.

## Safe rollout sequence

1. Recover the original SQL for the two unmatched recorded remote migrations, or obtain an authoritative schema/migration export.
2. Verify the date-mismatched member-visibility file against the live function and policy definitions.
3. Move non-versioned historical scripts into a clearly named archive outside \`supabase/migrations\`, retaining their original contents and dates.
4. Establish a reproducible baseline for fresh environments and record which baseline components are already present in the connected project.
5. Apply the new timestamped migrations to an isolated staging project in order and run the SQL tests.
6. Deploy Edge Functions and configure secrets/Auth settings in staging.
7. Run browser and data-migration tests in staging.
8. Only after explicit release approval, reconcile the production migration registry and deploy the production schema/functions/site.

## Current safety status

- All implementation commits are on \`feature/platform-foundation-phase-1\`.
- Production Supabase schema and migration history have only been read.
- Production Edge Functions and Vercel deployment have not been changed.
- The branch quality gate runs frontend unit/syntax checks and Deno type checks.
