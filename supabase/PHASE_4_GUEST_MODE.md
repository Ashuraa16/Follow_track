# Phase 4 — Public dashboard and guest mode

## Guest access

The dashboard route no longer redirects unauthenticated visitors to the login page. The existing dashboard initializes a guest session when no Auth session exists. The Admin route remains protected and still requires an active Super Admin account.

Guests can:
- browse only tracks whose \`learning_tracks.visibility = 'public'\` and \`archived_at IS NULL\`;
- open a public track through narrowly scoped SECURITY DEFINER catalogue RPCs;
- complete topics, practice tasks, interview questions, and track rewards locally;
- run focus sessions locally;
- retain the current track and progress after refresh/reopen;
- export and restore a versioned guest backup.

Guests cannot:
- read private or archived tracks;
- query curriculum tables directly;
- create, publish, import, assign, or share canonical tracks;
- use the authenticated cloud workspace or account-only functions.

Track visibility remains controlled by the Super Admin. The public catalogue RPCs expose only published public tracks and do not grant direct anonymous SELECT access to curriculum tables.

## Browser storage

- IndexedDB is the primary structured store.
- localStorage is a fallback for browsers where IndexedDB is unavailable or fails.
- The app requests persistent browser storage where supported.
- Guest progress is stored per canonical track ID with a content snapshot, content version, progress state, and last learning position.
- The dashboard provides JSON export/restore so guests can back up their progress.
- Local browser data is not a cloud backup. Clearing site data, using private browsing, or losing the device can still remove local progress. Users should export backups regularly.

If a public track is changed after a guest has started it, the guest's saved content snapshot is kept with its progress so the progress indices remain aligned. The app informs the guest when it opens a saved older snapshot. If an Admin makes the track private or archives it, the track is no longer listed/openable in guest mode; its local backup record is retained and can still be exported.

## Phase 4 verification status

- [x] Dashboard route permits guest initialization.
- [x] Admin route remains protected.
- [x] Public catalogue RPCs filter on Admin-controlled visibility and archive state.
- [x] Guest progress uses IndexedDB with localStorage fallback.
- [x] Focus session lifecycle is stored locally for guests.
- [x] Guest backup export and restore controls are added.
- [x] Workspace, track creation, and import are restricted to authenticated users.
- [ ] Browser-level tests and database permission tests remain to be run against an isolated Supabase development environment.
