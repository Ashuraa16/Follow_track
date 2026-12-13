# Phase 2 — Super Admin registration review

This phase extends the Phase 1 registration schema with an atomic invitation claim and adds the Super Admin queue.

## Backend

- Migration: \`migrations/20261213093000_registration_invitation_claim.sql\`
- RPC: \`admin_claim_registration_invitation(uuid)\`
- The claim operation locks the request row and changes its invitation state to \`sending\`.
- Duplicate concurrent sends are prevented. A \`sending\` claim older than ten minutes can be recovered after an Edge Function crash.
- Only an authenticated active Super Admin can claim an invitation.

The existing \`admin-auth\` Edge Function now has a \`send_registration_invitation\` action. It:
- requires the existing authenticated Super Admin context;
- calls the atomic claim RPC;
- rechecks username availability;
- sends the invitation through Supabase Auth Admin API from the trusted server;
- updates invitation status, timestamp, Auth user ID, and sanitized error state;
- writes an admin audit event after a successful invitation.

The existing Auth user creation trigger remains the only profile initialization path. The applicant's account is created only after approval, when the trusted Edge Function sends the invitation.

## Super Admin frontend

- Added a Registration requests section and pending-count badge.
- Added search, status filtering, pagination, applicant details, and request notes.
- Added approve-and-invite, reject, and retry-invitation actions.
- Added explicit confirmation before approve/reject actions.
- Uses textContent for applicant-provided content; request notes are not inserted as HTML.
- Invitation failures remain visible in the queue and can be retried.

## Verification and release notes

The migration and frontend/Edge Function changes are staged on \`feature/platform-foundation-phase-1\`. No Edge Function deployment, database migration, or Vercel production deployment has been made.

The database smoke test must be run after Phase 1 and Phase 2 migrations are applied to an isolated database. The repository/remote migration-history mismatch documented in \`PHASE_1_FOUNDATION.md\` remains a deployment blocker.
