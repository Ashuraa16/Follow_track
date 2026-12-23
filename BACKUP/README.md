# Follow Track recovery checkpoint — 2026-12-23

This branch is a source-code checkpoint based on the repository's `main` branch. It is **not** yet a complete independent Git mirror or a full Supabase backup.

## GitHub source checkpoint

- Original repository: https://github.com/Ashuraa16/Follow_track
- Checkpoint branch: `backup/2026-12-23`
- Branch base: `main`
- The original repository is public. Do not put database rows, user exports, credentials, service-role keys, JWT secrets, Storage object bytes, or private backup dumps in this repository.
- To make a separate private mirror, create a private empty repository named `Follow_track-backup`, then run locally:

```bash
git clone --mirror https://github.com/Ashuraa16/Follow_track.git
cd Follow_track.git
git push --mirror https://github.com/<YOUR_GITHUB_USERNAME>/Follow_track-backup.git
```

This preserves all Git refs that are available to the mirror clone (branches, tags and commit history). Verify the default branch and refs in the destination after pushing.

## Supabase source project inventory

- Project ref: `fhgnnmaftduhmojcehfc`
- Region: `ap-south-1`
- Observed public schema: 42 tables and 4 views.
- Applied migrations observed: 42.
- Deployed Edge Functions observed: `admin-auth`, `username-auth`, `python-progress`.
- Auth users observed: 2.
- Storage: one private bucket (`learning-quest-avatars`) with one object.
- Extensions include `pgcrypto`, `uuid-ossp`, `pg_stat_statements`, `supabase_vault` and `plpgsql`.

## Required full Supabase export

The connected Supabase project tools can inspect schema, SQL catalogs, migrations and Edge Function source, but they do not provide a complete downloadable physical/logical backup, full Auth export, or Storage object download. Do not treat schema inventory or generated TypeScript types as a restorable backup.

Use the official Supabase CLI and a database connection string from the Supabase Dashboard (never commit it):

```bash
supabase login
supabase link --project-ref fhgnnmaftduhmojcehfc
supabase db dump --linked --schema public -f supabase-backup/public-schema.sql
supabase db dump --linked --data-only --schema public -f supabase-backup/public-data.sql
supabase migration list --linked
supabase functions list --project-ref fhgnnmaftduhmojcehfc
```

Also export each deployed Edge Function source and its configuration into `supabase/functions/<function-name>/`, export bucket metadata, and download every Storage object while preserving its bucket and object path. Record Auth provider settings and redirect URLs separately; export user identities only through an approved secure Auth export procedure. Never copy active sessions, refresh tokens, Vault secrets, API keys or passwords into Git.

## Private backup storage

Store SQL data dumps, Auth exports and Storage object bytes in an encrypted private location (for example an encrypted local backup or private object storage), not in this public repository. Keep secrets in a password manager. Verify checksums and perform a restore into a separate disposable Supabase project before relying on the backup.

## Current completion status

- [x] Create a dated source checkpoint branch in the existing repository.
- [x] Inspect the live Supabase project and record structural inventory/counts.
- [ ] Create a separate private GitHub mirror repository and push all refs.
- [x] Capture live schema catalog, constraints, indexes, views, enums, extensions, RLS policies, SQL routines, triggers and migration manifest in `BACKUP/2026-12-23/supabase/`.
- [ ] Export complete database row data.
- [ ] Export Auth users/configuration securely.
- [ ] Download Storage object bytes.
- [x] Save source snapshots for `admin-auth` v24, `username-auth` v3 and `python-progress` v5.
- [ ] Capture remaining project settings and function secrets (names only in Git; values kept securely).
- [ ] Verify restoration into a separate project.

No production data, schema, users, files, functions, secrets, or project settings were modified by this checkpoint.
