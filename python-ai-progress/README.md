# Python AI Progress

A separate public progress page and private admin panel for the Python-to-Applied-AI learning programme.

## Architecture

- **Notion** is the curriculum source of truth.
- **Notion webhooks** notify the Supabase Edge Function after page content/property changes.
- **Supabase** stores a read-only public mirror in isolated `py_progress_*` tables.
- **Vercel** serves this static app from the `python-ai-progress/` directory.
- The public page uses only the Supabase publishable key and read-only RLS grants.
- Notion API credentials and webhook verification tokens are stored in Supabase Vault by the Edge Function and are never committed to GitHub or placed in browser storage.

## Deploy

This folder is deployed as its own Vercel project, with root directory `python-ai-progress`. The Git source remains in the existing `Ashuraa16/Follow_track` repository so it can auto-deploy on future commits to the connected branch. It does not change Follow Track's root routes.

## One-time setup

1. Sign in at `/admin.html` using an existing Supabase account that is in `py_progress_admins`.
2. Create a Notion internal integration with read-content capability.
3. Share the topic tracker, roadmap and project database with that internal integration.
4. Paste its integration secret into the admin panel and select **Connect Notion + initial sync**. The Edge Function validates the token and writes it to Supabase Vault.
5. Copy the generated webhook URL into Notion's integration Webhooks tab and create a subscription for page content updates, property updates, creation and deletion.
6. When Notion sends the verification handshake, refresh the admin page, copy the verification token and complete verification in Notion.
7. Make a small Notion edit, then confirm the last webhook time changes and the public progress page refreshes.

## Manual and session updates

- Use **Sync from Notion now** if you need to force a manual resync.
- Use **Log a focused session** to record study time. A session's notes remain private; only sessions explicitly marked public are displayed.

## ChatGPT cross-chat workflow

See [CHATGPT-INSTRUCTIONS.md](./CHATGPT-INSTRUCTIONS.md). The Notion connection is available in other ChatGPT chats where the Notion app is enabled, but each assistant must invoke it; no chat silently updates Notion in the background.

## Data privacy

- Public visitors can read only public learning profile, topic status and safe topic fields, weekly milestone information, portfolio metadata and public session fields.
- Admin routes require a Supabase session plus explicit user allowlisting.
- The Notion API token and webhook verification token are stored only in Vault.
- Private study notes, sync logs and integration secrets are not granted to public roles.
