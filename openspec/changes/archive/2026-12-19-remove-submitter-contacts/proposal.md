# Proposal

## Why

The public form asks every contributor for a name and an email address. These are used only to send a moderation result email through Brevo, with a copy to a monitoring mailbox. Molise Is has decided to stop collecting these contacts and to stop sending those emails. This is change 1 of meta issue #69 (invariants 1, 2 and 3). It comes first because the later deletion and retention work should not have to handle contacts that no longer need to exist.

## What Changes

- The Public form no longer shows, validates, restores or sends name and email fields.
- `submit-content` keeps its endpoint and response format. It accepts `user_name` and `user_email` from installed clients, ignores them, and neither stores nor logs them. This server is deployed before the new app.
- **BREAKING** Admin no longer reads, shows or sends contributor contacts. The Admin Edge Function and the Admin Flutter client change together, without a compatibility step, because no one uses the in-app Admin today.
- **BREAKING** Molise Is sends no moderation result email. The `notify-submission-status` trigger, its queued requests, its Edge Function, its Vault entries and the Brevo configuration are removed.
- The `user_name` and `user_email` columns, and the columns that tracked status emails, are removed from `content_submissions`. External event import no longer reads the importer's email and display name from Auth.
- Before the Brevo key is revoked, all removable copies of the stored contacts are removed from Brevo's transactional logs and from the monitoring mailbox, and any unavoidable residual copies have their expiry documented.

## Capabilities

### New Capabilities

- `submission-contact-data`: Contributor contact data in content submissions. Covers that Public submissions collect no name or email, that installed clients can still send them without effect, that no moderation result email is sent, and that stored contacts and all removable copies are removed, with documented expiry for unavoidable residual copies.

### Modified Capabilities

- `content-submission-submit-orchestration`: the `submit-content` wire envelope no longer contains `user_email` and `user_name`.
- `content-submission-navigation-lifecycle`: scenarios of the Public session presentation no longer refer to author and contact fields.
- `content-submission-server-idempotency`: clarify that validation and RPC replay contracts exclude the retired contact fields and parameters.
- `admin-submission-editor`: secondary metadata no longer includes the contributor's email.
- `external-event-provenance-moderation`: the two status email requirements are removed, and imported proposals no longer carry contributor contact fields.

## Impact

- Flutter: Public form widgets, `ContentSubmissionViewModel`, form data and domain models, the wire mapper, the Android restoration snapshot, the Admin model, mapper and editor screens, and their tests and fixtures.
- Edge Functions: `submit-content` validation and store, `admin-content-submissions`, `notify-submission-status` (deleted) and the shared database types.
- Database: two migrations that first stop notification and contact processing, then drop the contact and status email columns and the ignored RPC parameters. They also update `submit_content`, Admin create and external event enqueue, and the database tests and tools that reference these columns.
- Operations: Brevo transactional log cleanup, the monitoring mailbox, Edge Function secrets and Vault entries, then revoking the Brevo key.
- Policy and store text is updated in change 7. Until then, the published privacy policy may still mention the contact fields and the emails.
