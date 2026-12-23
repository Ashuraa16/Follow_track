# Follow Track v2 — AI-first architecture

Status: implementation branch / additive foundation
Branch: `ai-first-platform-v2`
Date: 2026-12-23

## Product contract

The learner provides a goal and context. The AI planner chooses the curriculum architecture: section count, item count, item types, sequence, prerequisites, practice, resources and assessment. The application owns persistence, permissions, validation, progress, synchronization, rewards and rendering. The model never writes SQL or bypasses application access control.

## Existing system constraints discovered

The current application is a static HTML/CSS/JavaScript application. Track creation currently gathers three essentials (goal, current level, desired outcome), constructs a large prompt in `pages/app/dashboard.html`, asks the learner to copy it into an external AI assistant, and imports a downloaded `.followtrack` file. The current import contract is `learning-quest-content`, schema version 1, with fixed buckets such as modules, coding, machine and rewards.

The live Supabase project already has production user data and separate legacy tables for tracks, modules, topics, resources, practice tasks, interview questions and multiple progress types. Existing RLS and access/approval flows must remain intact. The implementation must not delete or rename these tables.

## v2 logical model

- `learning_tracks` remains the track identity, ownership, approval, visibility and lifecycle record.
- `track_items` is the generic hierarchical curriculum item table. A module, lesson, quiz, coding exercise, field exercise, project, reflection or checkpoint is an item with a type and JSON content.
- `track_item_progress` stores a user's state for an item, with revision metadata for synchronization.
- Resources are attached to items as structured metadata and are not executable HTML.
- The stable item UUID and semantic key are preserved across revisions where an item remains conceptually the same.
- Existing legacy tables continue to serve existing v1 tracks while a compatibility adapter is introduced.

## Session and synchronization contract

1. Initialize from a valid local snapshot immediately so guest/offline use is not blocked by network availability.
2. Resolve the current auth session before routing.
3. Check account approval/access state before enabling authenticated writes.
4. For approved users, fetch server state and reconcile by stable IDs and revisions.
5. Queue offline changes locally with operation IDs, timestamps and base revisions.
6. Upload only after authorization is confirmed; make writes idempotent.
7. On conflict, compare revisions and preserve both user intent and server state; never blindly overwrite newer data.
8. Pending/rejected/expired sessions retain permitted local access but cannot write to protected server resources.
9. User-facing UI describes state as online, offline, syncing or needs attention. It does not expose backend vendor names or storage implementation.

## AI generation contract

The new Edge Function is `generate-learning-track`. It:
- requires an authenticated JWT;
- verifies the user with Supabase Auth;
- checks the user's profile is active;
- calls the configured server-side model provider;
- returns the v2 JSON curriculum;
- validates required structure, IDs, keys, types, ordering, durations and HTTPS resources;
- never exposes the provider key to the browser.

The canonical prompt is `docs/AI_FIRST_CURRICULUM_MASTER_PROMPT_V2.md`. Prompt version and model are returned in generation metadata. Provider keys must exist only in Supabase Edge Function secrets.

## Security

- Browser code must never contain service-role keys or AI provider keys.
- Keep JWT verification enabled.
- All new tables enable RLS.
- Track item writes are owner-only; reads are limited to owners and active track members.
- Progress writes are scoped to the authenticated user and active track membership.
- Do not trust model output: validate it server-side and again before persistence.
- Avoid logging learner prompts or generated curriculum content.
- Do not put user records, credentials or secrets in the public GitHub repository.

## Migration strategy

The first schema migration is additive. It creates generic item/progress tables and leaves all existing tables and rows untouched. It is committed to the implementation branch only; it has not been applied to production. Before applying it, run it against a disposable/staging database, inspect RLS behavior for owner/member/admin/guest states, and test rollback/forward compatibility.

## Remaining implementation work

1. Reconcile all repository SQL files against the live 42-migration history and document drift.
2. Test the new migration and RLS policies in a non-production Supabase database.
3. Add an importer/adapter for curriculum schema v2 and stable-ID persistence.
4. Wire the conversation flow to the Edge Function and remove the copy-prompt/external-file round trip for signed-in approved users.
5. Add guest generation policy or an explicit sign-in requirement; never allow unauthenticated provider-key use.
6. Render generic items in guided journey and category views from one source of truth.
7. Integrate generic progress with existing XP/rewards without double-counting legacy completions.
8. Implement revision-aware offline queue and conflict resolution.
9. Migrate existing v1 content incrementally and verify record counts/progress parity.
10. Run automated tests, security review and real-user workflow checks.
11. Deploy a Vercel preview, verify it, then deploy the approved production build.

## Current blocker for live AI generation

The connected Vercel project returned no visible environment variables. The Edge Function expects `OPENAI_API_KEY` (server-side secret) and optionally `AI_MODEL`. Without a configured provider key, generation correctly returns HTTP 503. Do not hardcode a key or expose one in GitHub. This is a configuration prerequisite, not a code workaround.
