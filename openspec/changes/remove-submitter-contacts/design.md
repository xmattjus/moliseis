# Design

## Context

See proposal.md for motivation. Today contacts flow through these places:

- The Public form fields, `ContentSubmissionFormData`, the Android restoration snapshot (keys `author` and `email`) and the wire mapper send `user_name` and `user_email`.
- `submit-content` requires both, validates them and passes them to `submit_content`, which stores them in `content_submissions`.
- Admin create stores the operator's own name and email. Admin detail returns both, and the Flutter mapper requires them as strings.
- External event ingest reads the importer's email and display name from `auth.users`, and follow-up proposals copy them.
- The `notify-submission-status` trigger enqueues a `pg_net` request when a non-imported submission moves from `pending` to `accepted` or `rejected`. The Vault holds its URL and secret. The Edge Function sends the email through Brevo, with a BCC to `BREVO_MONITOR_EMAIL`, and records `status_email_*` columns, including the Brevo message ID.

Installed Public apps keep sending contacts (#69, invariant 1). No one uses the in-app Admin, so its contract can change without a compatibility step.

## Goals / Non-Goals

**Goals:**

- No new contact is stored or sent from the first server deployment.
- Stored contacts and their provider copies are erased before the Brevo key is revoked.

**Non-Goals:**

- An in-app notification system, which will be evaluated separately.
- Privacy policy and store text, which belong to change 7.
- Ordinary retention of other submission data, which belongs to change 5.

## Decisions

### Two migrations around the provider cleanup

The first migration stops all new contact processing:

- it drops the trigger and its function;
- it deletes queued `pg_net` requests to the notification URL;
- it removes the Vault entries;
- `submit_content`, Admin create and the external enqueue helper stop taking contact parameters;
- the contact columns become nullable.

The second migration drops `user_name`, `user_email` and the `status_email_*` columns.

The operator cleans Brevo and the monitoring mailbox between the two migrations, because the cleanup needs the stored addresses and message IDs.

Alternative: one migration after exporting the addresses. Rejected, because the export would be one more copy to protect and delete.

### Provider cleanup through the Brevo API

Brevo can delete transactional logs by message ID or by recipient address (`DELETE /smtp/log/{identifier}`). A one-off operator script reads the stored addresses and `status_email_message_id` values from the database and deletes the matching logs. It prints only counts, never addresses. The operator then checks that a log search for a sample of addresses returns nothing.

The BCC copies in the monitoring mailbox are deleted by hand, along with the mailbox trash. The script is not committed with real data and its output is not stored.

Alternative: wait for Brevo's log retention. Kept only as a fallback for logs the API cannot delete, with the expiry recorded.

### Accept and ignore contacts at the server boundary

`submit-content` drops contact validation and does not pass the values on. Unknown top-level keys are already ignored, so installed clients keep working with the same response. Replay compares only the client identity, so retries are not affected.

### Clean slate for Admin and the snapshot

The Admin Edge Function, the Admin model, the mapper and the screens lose the contact fields in the same release, with no transition. The Android snapshot stops writing `author` and `email`. The new parser does not read them, so a snapshot written by the previous version still restores its other fields.

### Remove the notification function entirely

The function, its tests, its secrets and its configuration are deleted rather than disabled. Nothing else calls it.

## Risks / Trade-offs

- [A notification is already queued when the first migration runs] → The migration deletes queued requests in the same transaction that drops the trigger. The function is deleted right after, so a request already in flight fails without sending.
- [Copies outside the Brevo API] → Database backups and point-in-time recovery, Edge Function logs and Brevo logs the API cannot delete keep contacts until they expire. The operator records each expiry date in the change. Backups are not restored to recover contacts.
- [An installed app shows contact fields until it is updated] → The fields have no effect on the server. The policy text is aligned in change 7.
- [Revoking the Brevo key too early] → The key is revoked only after the cleanup is verified.

## Migration Plan

1. Deploy the first migration and the updated Edge Functions (`submit-content`, `admin-content-submissions`), and delete `notify-submission-status` together with its secrets.
2. Test an old-client payload and a retry against the deployed server.
3. Run the Brevo cleanup, empty the monitoring mailbox and record the expiry of the remaining copies.
4. Revoke the Brevo key and delete the Brevo account data no longer needed.
5. Deploy the second migration.
6. Release the new app at any point after step 1.

Rollback before step 5 is possible by restoring the previous functions. After step 3 no email can be sent, which is intended.
