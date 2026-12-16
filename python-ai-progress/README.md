# Python → Applied AI Progress

A public, read-only progress page for the 28-week Python-to-Applied-AI programme.

## What this app is

This is **only a progress display**. Visitors do not need an account and there is no sign-up, login, admin panel, import form or editing interface.

The public page shows:
- Overall topic completion and phase-by-phase progress.
- The 28-week roadmap, weekly deliverables and exit gates.
- Six portfolio projects and their status.
- Planned target dates compared with actual completion dates: early, on target, late or past target.
- Share-on-X and progress-card actions.

## Architecture

- **Notion** is the single source of truth. `Study Date` is the planned target date; `Completed On` is the actual finish date.
- **Notion webhooks** notify a Supabase Edge Function after a relevant Notion change.
- **Supabase** holds a public, read-only mirror in isolated `py_progress_*` tables.
- **GitHub Pages** serves this static public UI from this folder.
- The public page uses only the Supabase publishable key and column-limited read access. It does not sign visitors in or create accounts.
- The Notion API token and webhook verification token are stored server-side in Supabase Vault, never in GitHub or the browser.

## Data flow

`ChatGPT learning conversation → assistant updates Notion → Notion webhook → Supabase Edge Function → public Supabase mirror → share page`

In another learning chat, the assistant must explicitly update Notion using the connected Notion app. The share page then receives the mirrored changes through the webhook. ChatGPT does not silently edit Notion in the background.

## Public deployment

The workflow is at `.github/workflows/deploy-python-ai-progress.yml`.

One-time repository-owner action:
1. Open [Follow_track repository Pages settings](https://github.com/Ashuraa16/Follow_track/settings/pages).
2. Under **Build and deployment**, choose **GitHub Actions** as the source.
3. Open [Deploy Python AI Progress](https://github.com/Ashuraa16/Follow_track/actions/workflows/deploy-python-ai-progress.yml) and run the workflow.
4. After a successful deployment, the public page will be at `https://ashuraa16.github.io/Follow_track/`.

The previous attempt stopped because GitHub Pages had not been enabled for the repository. There is no public-page login step.

The existing Follow Track Vercel project has SSO protection and is not a public share destination. A separate Vercel project was blocked by the connected Vercel account's project-creation permission, so GitHub Pages is the chosen public host.

## Notion sync — one-time integration setup

Automatic mirroring requires a Notion internal integration with read access to the three programme databases:
- Topic tracker.
- 28-week roadmap.
- Project portfolio.

The internal integration's API token must be stored in Supabase Vault as `py_notion_api_key`, and the webhook bootstrap/verification values must also be stored in Vault. Then register the Edge Function's webhook URL in the Notion integration and complete Notion's verification handshake.

This is a one-time backend integration setup, not a visitor account or login for the progress page. The setup credentials are not entered on the public website.

## Actual completion-date rule

- Keep `Study Date` unchanged as the target.
- When a topic is genuinely complete, mark its status Done and record `Completed On` as the actual date.
- Apply the same rule to projects.
- When an item is reopened, clear `Completed On`; record the new actual date when it is completed again.
- A last-edited timestamp may be shown as an estimate when there is no explicit `Completed On` date. The page labels that estimate and does not present it as a confirmed completion date.
