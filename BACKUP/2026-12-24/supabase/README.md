# Follow Path backup checkpoint — 2026-12-24

This checkpoint branch is based on the latest production GitHub commit, including the recent shared module-status fix and Follow Path rebrand.

- Source repository: https://github.com/Ashuraa16/Follow_track
- Backup branch: `backup/2026-12-24-follow-path`
- Source commit: `d237e169ac083a011f6f6f86743e1686501be50b`
- Active Supabase project: `fhgnnmaftduhmojcehfc` (ap-south-1)
- Live schema captured read-only on 2026-12-24: 44 public tables, 4 views, 57 recorded migrations, 4 active Edge Functions.

## Supabase snapshot files

- `schema-catalog.json`: live public tables/columns, constraints, indexes, views, extensions, and Storage bucket configuration.
- `security-and-routines.json`: public RLS policies, SQL routine definitions, and triggers.
- `migration-manifest.json`: the live migration ledger and deployed Edge Function versions/configuration metadata.
- `reference-schema-context-only.sql`: the schema text you supplied, preserved verbatim as a planning reference. It is explicitly not executable migration SQL and must be reconciled with the live catalog before use.

The previous 2026-12-23 snapshot had fewer recorded migrations and omitted the deployed `generate-learning-track` function from its inventory. This snapshot was re-read from the active production project.

## Important limits

This is an updated **source and schema-structure checkpoint**, not a complete restorable Supabase backup. It intentionally contains no live table rows, Auth user export, password/session data, Vault secrets, API keys, or Storage object bytes. The Storage bucket metadata is included, but avatars/files are not.

The deployed Edge Function source files are **not** copied into this public repository snapshot. A review check blocked copying the privileged `admin-auth` function source here because it contains account-management and service-key handling logic. Function versions and runtime settings are recorded in the migration manifest. Do not copy privileged source or secret values into this public repository.

The connected Supabase tools do not expose a complete database download. The current organization is on the Free plan, so do not assume managed daily database backups are available. For a complete off-site restore backup, create an encrypted private export with Supabase CLI/database tools and include database data, Auth configuration, Storage objects, and the latest function configuration/source. Keep that export out of this public repository and verify it by restoring to a separate project.

The deployed `generate-learning-track` function includes its own curriculum prompt file. Mother Prompt V6 was not found in this repository and is not included in this checkpoint; keep its frozen source as a separate artifact until its canonical file location is confirmed.

No production schema or data was changed while capturing this snapshot.
