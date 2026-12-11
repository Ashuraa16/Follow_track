# Shared Progress

## Implementation

- Replaced the shared-progress page with the supplied standalone layout, using the existing Supabase browser client and the `get_track_share(text)` RPC. Legacy `?c=` links and `?code=` links both work.
- Replaced the navbar mark and browser-tab favicon with the official `assets/images/app-icon.png`.
- Overall completion is completed top-level topics divided by all top-level topics. A module is complete when all of its top-level topics are complete. Tasks use a non-null completion timestamp; challenges are complete when their state is `practised`.
- Seven-day activity totals are derived from item completion timestamps, rather than the denormalized daily counters. The activity heatmap marks completion days separately from study minutes.
- The activity, global-stat, and current-focus privacy flags gate the corresponding fields and UI.
- The import action now adds authenticated users to the shared track through `import_track_from_share(p_code)`, sets it as their active track, and creates only an empty per-user progress row. Repeated imports are idempotent and do not copy the owner's progress.
- Guest imports retain the code through sign-in, signup, and email confirmation. Existing sessions import directly from the share page.
- Added `assets/js/core/shared-track-import.js` and the migration `supabase/migrations/follow_track_import_track_from_share_20261212.sql`. The migration is prepared but has not been applied to Supabase.
- Retired the old shared-progress JS/CSS and replaced visual specs that targeted the removed page. Playwright uses port 5501 because another app already occupies port 5500 in this environment.

## Verification

- The live RPC returns data for a valid code and `NULL` for malformed, unknown, inactive, or revoked links. Inactive/revoked and privacy-toggle checks ran inside transactions that were rolled back.
- `anon` can execute the RPC but receives `permission denied` when directly selecting from `public.track_topics`. No table grants or RLS policies were changed by the RPC migration.
- Browser QA against the live link confirmed the journey and insights views. At the latest check, the page showed 62% (24/39 topics), 3/8 modules, 0/18 tasks, 30/43 challenges, 2 active days, and 54 activities in the last seven days, matching the existing shared-progress RPC. The daily activity summary reported 50 during that check; deriving counts from item timestamps avoids that discrepancy.
- Observed mastery values: `confident`, `learning`, and `review`. Observed challenge states: `new` and `practised`. No focus-session status or workspace-section-kind values were available in the sample data.
- Playwright: 16/16 tests passed across the journey and insights projects. Coverage includes the official logo/favicon, query keys, progress calculations, privacy flags, safe unavailable/error states, retry, mobile overflow, and guest/authenticated import handoff.
- Only one active valid share link was available, so verification across three independent links was not possible.

## Remaining decisions

- Local static serving supports `/pages/share.html?c=<code>`. The deployed `/s/<code>` URL still needs a rewrite rule from the actual hosting provider; none is configured in this workspace.
- Apply and verify `follow_track_import_track_from_share_20261212.sql` against the intended Supabase project before deploying the import CTA. It deliberately adds no tables or RLS policies.
