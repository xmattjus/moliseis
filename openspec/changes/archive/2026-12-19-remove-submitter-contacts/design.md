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

- The server stores or forwards no new submission contacts from the first server deployment, including when installed Public clients still send them.
- All removable provider copies are erased and the expiry of unavoidable residual copies is documented before the Brevo key is revoked. Historical database contacts are erased by the second migration, after key revocation.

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
- `submit_content` keeps `p_user_email` and `p_user_name` as optional parameters that it ignores, so both the current and the new `submit-content` can call it;
- Admin create and the external enqueue helper stop taking contact parameters;
- the repeat-ingest and un-ignore history lookups select by `user_id` alone, because new imported history has no contacts;
- the contact columns become nullable.

The second migration drops `user_name`, `user_email`, the `status_email_*` columns and the two ignored `submit_content` parameters. It runs only after the new `submit-content` is deployed.

The operator cleans Brevo and the monitoring mailbox between the two migrations, because the cleanup needs the stored addresses and message IDs.

Alternative: one migration after exporting the addresses. Rejected, because the export would be one more copy to protect and delete.

### Forward-only release with the current Public app

The release has no rollback. The current Public app talks only to `submit-content`, which keeps accepting its payload at every step: first through the ignored RPC parameters, then through the new function. The in-app Admin has no users, so it changes with no transition.

Alternative: a rollback path that restores the previous functions. Rejected, because the previous `submit-content` requires contacts and would reject the new app.

### Provider cleanup through the Brevo API

Brevo can delete transactional logs by message ID or by recipient address (`DELETE /smtp/log/{identifier}`). A one-off operator script reads the stored addresses and `status_email_message_id` values from the database and deletes the matching logs. It prints only counts, never addresses. It then searches the logs for every stored address and every message ID and prints how many still match. The operator records each remaining match, with its expiry, before the key is revoked.

The BCC copies in the monitoring mailbox are deleted by hand, along with the mailbox trash. The script is not committed with real data and its output is not stored.

Alternative: wait for Brevo's log retention. Kept only as a fallback for logs the API cannot delete, with the expiry recorded.

### Accept and ignore contacts at the server boundary

`submit-content` drops contact validation and does not pass the values on. Unknown top-level keys are already ignored, so installed clients keep working with the same response. After normal authentication and validation of the supported payload fields, replay remains scoped to the authenticated user and client submission identity, so the ignored contacts do not affect retries.

### Clean slate for Admin and the snapshot

The Admin Edge Function, the Admin model, the mapper and the screens lose the contact fields in the same release, with no transition. The Android snapshot stops writing `author` and `email`. The new parser does not read them, so a snapshot written by the previous version still restores its other fields. On load, the stored entry is rewritten without them, so they do not stay in the bucket until recovery.

### Remove the notification function entirely

The function, its tests, its secrets and its configuration are deleted rather than disabled. Nothing else calls it.

## Risks / Trade-offs

- [A notification is already queued or running at the cutover] → The operator deletes `notify-submission-status` and its Brevo secret before the first migration, then waits longer than the plan's Edge Function wall-clock limit, so an invocation that already claimed a notification has finished before the migration. A request queued after the deletion reaches no sender, and the migration deletes what is still queued in the same transaction that drops the trigger. The Brevo cleanup uses its own access to the key, which stays valid until step 5.
- [Copies outside the Brevo API] → Database backups and point-in-time recovery, Edge Function logs and Brevo logs the API cannot delete may retain contacts until they expire. The operator records each expiry date in issue #69. Backups are not restored to recover contacts.
- [An installed app shows contact fields until it is updated] → The fields have no effect on the server. The policy text is aligned in change 7.
- [Revoking the Brevo key too early] → The key is revoked only after the cleanup is verified.

## Migration Plan

1. Delete `notify-submission-status` together with its Brevo and monitoring secrets, then wait longer than the Edge Function wall-clock limit.
2. Deploy the first migration. The current `submit-content` keeps working against it.
3. Deploy the updated `submit-content` and `admin-content-submissions`, then test a payload in the current app's format and a retry against the deployed server.
4. Run the Brevo cleanup, empty the monitoring mailbox and record the expiry of every remaining copy.
5. Revoke the Brevo key and delete the Brevo account data no longer needed.
6. Deploy the second migration.
7. Release the new app at any point after step 3.

The plan is forward-only: there is no rollback. A failure at any step is fixed by deploying a correction, never by restoring the previous functions or schema. The Admin may stop working between steps 2 and 3, because no one uses it.
