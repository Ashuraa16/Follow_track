# Python AI Progress

A separate public progress page and private admin panel for the Python-to-Applied-AI learning programme.

## Architecture

- **Notion** is the curriculum source of truth. `Study Date` is the target date and `Completed On` is the actual finish date.
- **Notion connection webhooks** notify the Supabase Edge Function after page content/property changes.
- **Supabase** stores a read-only public mirror in isolated `py_progress_*` tables.
- **GitHub Pages** serves the static progress app from this folder.
- The public page uses the Supabase publishable key and column-limited read access.
- The dashboard compares target and actual dates as Completed Early, On Target, Completed Late, or Past Target. It flags dates estimated from Notion's last edit separately.
- Notion API credentials and webhook verification tokens are stored in Supabase Vault by the Edge Function, never in GitHub or browser storage.

## Public deployment

The workflow is at `.github/workflows/deploy-python-ai-progress.yml`.

**One-time GitHub Pages activation is required:**

1. Open the [Follow_track repository Pages settings](https://github.com/Ashuraa16/Follow_track/settings/pages).
2. Under **Build and deployment**, choose **GitHub Actions** as the source.
3. Open [Actions → Deploy Python AI Progress to GitHub Pages](https://github.com/Ashuraa16/Follow_track/actions/workflows/deploy-python-ai-progress.yml) and select **Run workflow**. The workflow also runs automatically after future changes to this folder.
4. When the run finishes successfully, the public page will be at:
   `https://ashuraa16.github.io/Follow_track/`

The connected GitHub integration cannot create the repository's Pages site through the settings API, so the first activation must be done by the repository owner in GitHub Settings. The first automated attempt stopped at that permission step; the upload/deploy steps were skipped.

The same folder is also included in the existing Follow Track Vercel Git deployment at `/python-ai-progress/`, but the existing Vercel project has SSO protection on its `*.vercel.app` domains. Do not use that protected route as a public X link. A separate Vercel project was blocked by a 403 project-creation permission error.

## One-time Notion setup

1. Open `/admin.html` on the public site after GitHub Pages has deployed.
2. Sign in using an existing Supabase account that is in `py_progress_admins`.
3. Create a Notion internal integration with **Read content** access.
4. Share the topic tracker, 28-week roadmap and project portfolio databases with the integration.
5. Paste its integration secret into the admin panel and select **Connect Notion + initial sync**. The Edge Function validates the token and stores it in Supabase Vault.
6. When ChatGPT marks a topic **Done**, it must set **Completed On** to the actual completion date and leave **Study Date** unchanged as the target. Apply the same rule to projects when they become **Complete**. If an item is reopened, clear Completed On.
7. Copy the generated webhook URL into the integration's **Webhooks** settings in Notion and subscribe to page content/property updates, page creation and deletion.
8. When Notion sends the one-time verification request, refresh the admin page, copy the verification token and complete verification in Notion.
9. Make a small Notion edit. Confirm that the last webhook time changes and the public progress page refreshes.

## Manual and session updates

- Use **Sync from Notion now** to force a manual resync.
- Use **Log a focused session** to record study time. Session notes remain private; only sessions explicitly marked public appear in the public journal.

## ChatGPT cross-chat workflow

See [CHATGPT-INSTRUCTIONS.md](./CHATGPT-INSTRUCTIONS.md). The Notion app connection can be used in other ChatGPT chats where it is available, but each assistant must invoke it and update the topic. ChatGPT does not silently update Notion in the background.

## Data privacy

- Public visitors can read only public learning profile, safe topic status fields, weekly milestones, portfolio metadata and sessions explicitly marked public.
- Admin routes require a Supabase session plus explicit user allowlisting.
- Notion API and webhook verification secrets are stored only in Vault.
- Private study notes, sync logs, credentials and integration settings are not granted to public roles.
