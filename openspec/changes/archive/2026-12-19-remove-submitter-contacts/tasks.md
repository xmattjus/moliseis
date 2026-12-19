# Tasks

## 1. Operational checks

- [x] 1.1 Record in this change the Brevo transactional log retention setting, whether `DELETE /smtp/log/{identifier}` is available on the active plan, and how many messages the monitoring mailbox holds. Verify by noting the values in the PR description, without addresses.
- [x] 1.2 Record the retention of Supabase backups and point-in-time recovery, and of Edge Function logs, on the active plan. Verify by noting each expiry period in the PR description.

## 2. Stop contact processing on the server

- [x] 2.1 Add the first migration. It drops the `notify-submission-status` trigger and `private.notify_submission_status_webhook()`, deletes queued `pg_net` requests to the notification URL, deletes the two Vault entries, and makes `user_name` and `user_email` nullable. Verify with a database test that accepting and rejecting a pending submission creates no `net.http_request_queue` row.
- [x] 2.2 In the same migration, change `submit_content` to accept `p_user_email` and `p_user_name` as optional, ignored parameters, change Admin create and the external enqueue helper to stop taking contacts, stop writing contacts in all three, and remove the `auth.users` email and display name lookup. Change the repeat-ingest and un-ignore history lookups to select the latest imported submission by `user_id` alone, without requiring a name and email. Verify by updating the idempotency, ingest, moderation and promotion database tests and tools that referenced these columns, and running them green, including a call with and one without the two parameters, and repeat ingestion and un-ignore over a history without contacts.
- [x] 2.3 Remove contact validation and forwarding from `submit-content`. Verify with function tests that a request with valid, invalid or missing `user_name` and `user_email` gets the same response, that no stored row or log line contains them, and that a retry with contacts replays the committed submission.
- [x] 2.4 Remove contacts from `admin-content-submissions` reads and create. Delete `notify-submission-status` with its tests and configuration, and regenerate the shared database types. Verify with `deno test` for the functions and a type check.

## 3. Remove contacts from the app

- [x] 3.1 Remove the name and email fields from the Public form, the ViewModel, `ContentSubmissionFormData`, the domain model and the wire mapper. Verify with widget and mapper tests that no field is shown and the request body has none of the two keys, updating the shared fixtures and harnesses.
- [x] 3.2 Stop writing `author` and `email` in the Android restoration snapshot and stop reading them. When a snapshot written by the previous version is loaded, rewrite the stored entry without them. Verify with a snapshot test that such a snapshot restores its other fields and no contacts, and that the bucket entry no longer holds them.
- [x] 3.3 Remove contacts from the Admin model, mapper, list item and editor details. Verify with Admin mapper, editor and dashboard tests against payloads without contacts.

## 4. Release and cleanup

- [x] 4.1 Delete `notify-submission-status` and remove the Brevo and monitoring secrets, then wait longer than the Edge Function wall-clock limit. Only then deploy the first migration, then the updated functions. Verify against the deployed server that a request in the current app's format and its retry succeed, and that a moderation change sends no email.
- [x] 4.2 Run the one-off Brevo cleanup by stored addresses and message IDs, printing only counts. Then empty the monitoring mailbox and its trash. Verify with the script's final search over every stored address and message ID, and record in #69 each remaining match with its expiry before going on.
- [x] 4.3 Revoke the Brevo API key. Verify that the key no longer appears in Brevo and that no secret references it.
- [x] 4.4 Add and deploy the second migration, which drops `user_name`, `user_email` and the `status_email_*` columns. Verify that the database tests pass, and that the columns and the two parameters are absent in production.
- [x] 4.5 Record in #69 the expiry dates of the other remaining copies (backups, function logs). Verify that the comment lists each copy with a date.

## Completion evidence

- [PR #73](https://github.com/xmattjus/moliseis/pull/73) records tasks 1.1–1.2 and the production rollout and smoke tests for 4.1 and 4.4. The backend migrations were deployed on 2026-12-19; this evidence does not establish a Flutter app release.
- [Issue #69, task 4.2](https://github.com/xmattjus/moliseis/issues/69#issuecomment-7867162196) records two unavoidable Brevo transactional log entries for one address, with estimated expiry by 2027-01-15, the emptied monitoring mailbox and trash, and subsequent key revocation. [Task 4.5](https://github.com/xmattjus/moliseis/issues/69#issuecomment-7867301925) records remaining-copy expiry estimates; Supabase log entries were listed as possible copies. Expiry is documented, not independently verified as deletion. Legacy installed clients may still transmit contact keys, which the deployed server accepts and ignores.
- Task 4.4 database validation with both migrations recorded 196 passed and four failed. All four failures reproduced independently with identical assertions at the pre-change baseline (two Admin resolution tests, a Cloudinary error-message expectation and a canonical-sync wall-clock default assertion). The owner explicitly accepted these baseline failures as an exception to task 4.4's green-suite criterion; the suite was not fully green. The relevant Edge Function suite recorded 163 passed, zero failed, with passing type checks. See the task 4.4 evidence in PR #73.
