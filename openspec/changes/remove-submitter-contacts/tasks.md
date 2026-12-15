# Tasks

## 1. Operational checks

- [ ] 1.1 Record in this change the Brevo transactional log retention setting, whether `DELETE /smtp/log/{identifier}` is available on the active plan, and how many messages the monitoring mailbox holds. Verify by noting the values in the PR description, without addresses.
- [ ] 1.2 Record the retention of Supabase backups and point-in-time recovery, and of Edge Function logs, on the active plan. Verify by noting each expiry period in the PR description.

## 2. Stop contact processing on the server

- [ ] 2.1 Add the first migration. It drops the `notify-submission-status` trigger and `private.notify_submission_status_webhook()`, deletes queued `pg_net` requests to the notification URL, deletes the two Vault entries, and makes `user_name` and `user_email` nullable. Verify with a database test that accepting and rejecting a pending submission creates no `net.http_request_queue` row.
- [ ] 2.2 In the same migration, change `submit_content`, Admin create and the external enqueue helper to stop taking or writing contacts, and remove the `auth.users` email and display name lookup. Verify by updating the idempotency, ingest, moderation and promotion database tests and tools that referenced these columns, and running them green.
- [ ] 2.3 Remove contact validation and forwarding from `submit-content`. Verify with function tests that a request with valid, invalid or missing `user_name` and `user_email` gets the same response, that no stored row or log line contains them, and that a retry with contacts replays the committed submission.
- [ ] 2.4 Remove contacts from `admin-content-submissions` reads and create. Delete `notify-submission-status` with its tests and configuration, and regenerate the shared database types. Verify with `deno test` for the functions and a type check.

## 3. Remove contacts from the app

- [ ] 3.1 Remove the name and email fields from the Public form, the ViewModel, `ContentSubmissionFormData`, the domain model and the wire mapper. Verify with widget and mapper tests that no field is shown and the request body has none of the two keys, updating the shared fixtures and harnesses.
- [ ] 3.2 Stop writing `author` and `email` in the Android restoration snapshot and stop reading them. Verify with a snapshot test that a snapshot written by the previous version restores its other fields and no contacts.
- [ ] 3.3 Remove contacts from the Admin model, mapper, list item and editor details. Verify with Admin mapper, editor and dashboard tests against payloads without contacts.

## 4. Release and cleanup

- [ ] 4.1 Deploy the first migration and the updated functions, then remove the Brevo and monitoring Edge Function secrets. Verify against the deployed server that a request in the previous app's format and its retry succeed, and that a moderation change sends no email.
- [ ] 4.2 Run the one-off Brevo cleanup by stored addresses and message IDs, printing only counts. Then empty the monitoring mailbox and its trash. Verify that a Brevo log search for a sample of stored addresses returns nothing.
- [ ] 4.3 Revoke the Brevo API key. Verify that the key no longer appears in Brevo and that no secret references it.
- [ ] 4.4 Add and deploy the second migration, which drops `user_name`, `user_email` and the `status_email_*` columns. Verify that the database tests pass and the columns are absent in production.
- [ ] 4.5 Record in #69 the expiry dates of remaining copies (backups, function logs, Brevo logs the API cannot delete). Verify that the comment lists each copy with a date.
