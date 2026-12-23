# Follow Track — Supabase schema backup

Snapshot date: 2026-12-23
Project ref: `fhgnnmaftduhmojcehfc`
Region: `ap-south-1`

These files document the live database structure captured using read-only catalog queries. They are **schema documentation, not a complete database backup**: no table rows, Auth credentials, Storage object bytes, Vault contents or project secrets are included.

## Contents
- `schema-catalog.json`: tables and columns, constraints, indexes, views, enums and installed extensions.
- `security-and-routines.json`: RLS policies, SQL function definitions and triggers.
- `migration-manifest.json`: migration versions/names currently recorded by Supabase.
- `edge-functions/...`: deployed Edge Function source snapshots.

Do not mistake this snapshot for a full restore artifact. A separate encrypted export of database data, Auth users/configuration and Storage object bytes is still required. Do not place secrets in this repository.
