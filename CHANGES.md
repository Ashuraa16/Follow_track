# V3 branch work — 2026-12-23

- Added canonical curriculum prompt v3.0.0 and JSON Schema for the Track → Modules → Sections → Topics contract.
- Updated the Edge Function to import the canonical prompt and validate the v3 hierarchy, IDs, keys, order, types, resources, exam targets and dependency graph.
- Added additive SQL migration for v3 curriculum metadata, create/save RPCs, owner/Super Admin editing, nested share payloads and full-depth share import.
- Added owner and Super Admin curriculum JSON editors; stable semantic keys preserve progress for unchanged topics.
- Added pending/rejected submission management: owner status list, rejection feedback, edit/resubmit, delete pending/rejected submissions, and per-user offline status cache.
- Added independently expandable sections and exam/global resource links in the learner runtime.
- Updated the learner runtime to render sections and topics, enforce dependencies, retain v2 compatibility and queue offline progress with revision-aware conflict handling.
- Updated progress sharing to display section grouping and import the full hierarchy and metadata without copying the owner's progress; repeat imports are idempotent.
- Added clickable MCQ choices to the learning brief while preserving free-text answers.
- Removed the generic static-course fallback from AI generation. AI generation now requires an online approved account.
- Added Playwright tests for v3 hierarchy, prerequisites, offline progress, choice-first onboarding and share section grouping.
- Branch-only: migration and Edge Function are not yet applied to the live Supabase project. Staging and authenticated end-to-end verification are release gates.
