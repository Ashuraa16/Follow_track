# Follow Track — Live admin and account notifications

## UX behavior

- The Super Admin navbar bell shows the unread count and opens a persistent notification centre.
- New events display a short, non-blocking toast. The inbox keeps the event after the toast disappears or the admin reloads.
- Clicking an item marks it read and opens the relevant admin section. Signup requests open Users filtered by the signup email; track submissions and review outcomes open Tracks.
- The panel supports marking all notifications read, keyboard dismissal with Escape, and closing when clicking outside.
- Admin notifications are delivered only to Super Admins. RLS restricts both reads and read-state updates.

## Events

| Event | Recipient | Delivery |
|---|---|---|
| New public signup | Super Admins | Database trigger + Realtime |
| New track submitted for review | Super Admins | Database trigger + Realtime |
| Track approved/rejected | Super Admins | Database trigger + Realtime |
| Account suspended/deactivated/restored | Affected learner and Super Admins | Database trigger + Realtime |
| Account permanently deleted | Affected learner (before Auth deletion) and Super Admins | Admin Edge Function + durable notice |

## Implementation

- `admin_notifications` stores admin inbox events and read state.
- `account_event_notices` is deliberately not foreign-keyed to `auth.users`, so the deletion notice survives Auth user removal.
- `user_notifications` remains the existing learner notification history.
- Private row access is enforced with RLS. Trigger functions are not executable by anon/authenticated clients.
- Admin-auth Edge Function v23 inserts the durable account-deletion notice before the profile is deactivated and before calling Auth deletion, and removes the notice if Auth deletion fails.
- Supabase Realtime streams the two notification tables. The admin UI refreshes the corresponding Users/Tracks views when new events arrive.

## Verification completed

- Applied migrations are recorded in Supabase migration history.
- Confirmed both notification tables are in the `supabase_realtime` publication.
- Confirmed signup, track-submission, account-restriction and track-review triggers are installed.
- Confirmed notification trigger functions are not executable by anon or authenticated roles.
- Confirmed RLS policies restrict admin notifications to Super Admins and account notices to their recipient.
- Supabase security lint still reports pre-existing warnings for unrelated public RPCs, other SECURITY DEFINER functions, and leaked-password protection. The notification-specific function exposure warnings were removed.

## Manual browser QA still required

- [ ] Keep Super Admin dashboard open, register a new public user, and confirm bell count + toast update without refresh.
- [ ] Click signup notification and confirm Users opens filtered to that email.
- [ ] Submit a track from a learner account and confirm the admin receives a live notification.
- [ ] Approve/reject a track in a second admin session and confirm the other admin's pending list refreshes.
- [ ] Suspend/deactivate a learner and confirm the learner sees the blocking account notice and is signed out.
- [ ] Permanently delete a learner while their dashboard is open and confirm the deletion notice appears before sign-out.
- [ ] Confirm regular users cannot read admin notifications or another user's account notices.
- [ ] Confirm unread state persists after admin refresh and is cleared by Mark all read.

## Delivery limitation

The deletion notice is persisted and streamed before Auth deletion. A connected learner browser can show it immediately. An offline user cannot receive a live alert; guaranteed email delivery would require a configured transactional email provider and a separate delivery workflow.
