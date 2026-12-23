# Follow Track V3 — Curriculum, Progress and Administration

## Release boundary
This work is developed on `ai-first-platform-v2-hierarchical-curriculum`, branched from the existing V2 implementation. It is not production. Apply the SQL migration and matching Edge Function together in a staging Supabase project before enabling V3 generation.

## Canonical curriculum
The required hierarchy is `Track → Modules → Sections → Topics`.
- Modules represent major capability phases.
- Sections are coherent, independently inspectable units inside a module.
- Topics are learner-facing activities with instructions, content, resources, dependencies and measurable completion criteria.
- Every module has sections; every section has topics.
- The recommended initial sequence is deliberate, while sections remain independently viewable.

The canonical prompt is `supabase/functions/generate-learning-track/curriculum-prompt.ts`. The Edge Function imports it and reports prompt version `3.0.0`. The machine-readable contract is `docs/follow-track-curriculum-v3.schema.json`.

## Generation
1. The learning guide asks for goal category, exact goal, starting level and desired outcome.
2. Category, level and outcome questions provide clickable choices; free-text answers remain supported.
3. The Edge Function checks authentication/account eligibility, calls the configured provider, parses JSON and validates hierarchy, UUIDs, unique semantic keys, ordering, topic types, completion criteria, HTTPS resources and dependencies.
4. The client calls `create_ai_track_v3`; the server persists modules, sections and topics in `track_items`.
5. Track metadata (goal, outcome, exam targets, global resources, assessment plan and generation notes) is retained in `learning_tracks.curriculum_metadata`.

AI generation has no generic five-module fallback. Offline/local-only sessions can continue existing progress but cannot create a fake AI course. Generation requires an online approved account.

## Persistence and editing
- `save_ai_track_v3` is the shared persistence path for create and edit.
- Stable semantic keys reuse existing item IDs during edits. Unchanged topics keep their progress.
- Removed topics are deleted with dependent progress; owner/admin confirmation warns about this.
- Owners can edit their v3 curriculum through the curriculum editor. Super Admins can load/save the same v3 JSON in track management.
- Super Admin metadata editing, archive/restore and permanent deletion remain available.
- Existing v1/v2 tracks and legacy tables remain supported; V3 is additive.

## Submission lifecycle
- New non-special-user V3 tracks enter the existing pending Super Admin review queue and are not silently added to the learner's approved library.
- Owners can see pending/rejected V3 submissions, read rejection feedback, edit the curriculum and resubmit. Resubmission returns to pending and triggers the existing admin notification.
- Pending/rejected rows are not exposed through ordinary assigned-track RLS. The owner-only `list_my_ai_submissions` and `get_my_ai_submission_v3` security-definer RPCs verify `auth.uid()` against `owner_id` before returning submission data.
- Owners can delete only their own pending/rejected submissions. Approved tracks use remove-from-library; Super Admin retains permanent deletion controls.
- Submission status is cached per signed-in user for offline viewing; server state remains authoritative when reconnected.

## Progress and offline
- Progress is stored per learner and topic in `track_item_progress`.
- Sections are independently expandable/inspectable; prerequisites affect recommended completion, not visibility.
- Section and module completion are derived from required child topics.
- Online saves use revision-aware upserts.
- Offline progress changes are queued locally per user and track. On reconnect, they sync only if the remote revision has not diverged. Conflicts remain queued for review rather than silently overwriting remote progress.

## Sharing and import
- V3 share payloads contain nested `sections[].topics[]` plus a flattened `topics[]` compatibility view.
- Shared progress groups topics by section and retains module-level totals/activity.
- Import remaps IDs and copies the full hierarchy and curriculum metadata in parent-before-child order. Imports are idempotent per learner/share code. The owner's progress is never copied.
- Existing privacy flags, link revocation, account activity checks, approval gates and legacy V1/V2 share formats remain in place.

## Required verification before release
- Run the GitHub Playwright suite: hierarchy, section prerequisites, MCQ, offline queue and share grouping.
- Apply the migration to staging; test create/edit/read/delete, RLS, share, import and approval states.
- Deploy the matching Edge Function and verify provider-secret presence without exposing values.
- Run real authenticated generation and confirm persisted JSON matches validated output.
- Test owner, Super Admin, approved, pending, rejected, signed-out and offline states on desktop and mobile.
- Confirm V1/V2 regression coverage before promotion.

## Release gates
The live project currently has the V2 Edge Function and V2 schema. This branch's V3 migration and prompt are not yet applied to the live project. The provider secret and a real authenticated V3 generation have not been verified. Do not describe V3 as live until those checks pass.
