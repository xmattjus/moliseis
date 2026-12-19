# Tasks

## 1. Cloudinary checks on the real account

- [ ] 1.1 Add an operator script under `supabase/tools/` that uploads synthetic images with fake GPS, author, device and time metadata through the real preset and a candidate signed transformation. The images cover JPEG above and below the resize limit, JPEG with an EXIF orientation, PNG, and each other format the app accepts. The script downloads each delivery URL without transformation and runs ExifTool on it. It prints only per-case results, never secrets. Verify by recording, in the PR, the chosen stripping flag and that every case shows no personal metadata with correct orientation.
- [ ] 1.2 Extend the script to destroy a test object by `asset_id` with `invalidate=true`, re-upload the same `public_id`, retry the old `asset_id` destruction, and fetch the URL. Verify by recording in the PR that the new object survives, that `deleted` and `not_found` responses look as the design expects, and that the CDN stops serving the destroyed object.
- [ ] 1.3 Record whether Cloudinary backup is enabled on the active plan, whether it holds historical copies, and how long it keeps destroyed or overwritten versions. Verify by recording the values in the PR and, for retained copies, an expiry in #69.

## 2. Database coordination

- [ ] 2.1 Audit every writer of `submissions_assets` and `media` in the current migrations, RPCs and Edge Functions. Verify by listing each writer in the PR, either as a copy of a reference that already exists in the same transaction, or as a path that must take the image lock (handled in 2.3).
- [ ] 2.2 Add a migration with the canonical `public_id` SQL function, expression indexes on both tables, `private.image_destructions`, the cleanup status table, and the reservation, confirmation and reconciliation RPCs, granted only to `service_role`. Verify with database tests that URLs with different versions, extensions or transformations resolve to the same identity, that foreign URLs resolve to null, and that reservation refuses a referenced image, including one referenced only by soft-deleted media or by a rejected submission.
- [ ] 2.3 Change `add_submission_assets` to take sorted image locks after the parent lock, return `asset_unavailable` for a `pending` row or an unverified `destroyed` row, and accept a `destroyed` row only with a different `verified_asset_id`, deleting the row. Change `submit_content` to roll back and return `asset_unavailable` instead of raising, and add the lock to any writer found in 2.1. Verify with real-PostgreSQL concurrency tests: reservation against Public and Admin association in both orders, a multi-image batch against two reservations without deadlock, replay of a committed submission and of a committed Admin receipt with an unavailable URL still returning the original outcome, and no quota consumed on refusal.
- [ ] 2.4 Regenerate the shared database types. Verify with the Edge Function type check.

## 3. Edge Functions

- [ ] 3.1 In `_shared/cloudinary.ts`, return `asset_id` and `created_at` from lookup, add paged resource listing by prefix, add destruction by `asset_id` with `invalidate=true` that reports per-asset confirmation, and add the stripping flag (from 1.1) to `prepareCloudinaryUploadFields`, whatever the size limits, and to `uploadRemoteImage`. Verify with `deno test` on `_shared/cloudinary_test.ts`, covering null limits, pagination, rate-limit and timeout errors, and ambiguous destroy responses.
- [ ] 3.2 In `prepare-cloudinary-upload`, skip the duplicate response when a destruction row exists for the `public_id`, and authorize an upload instead. Keep accepting the signed field set of installed clients. Verify with function tests for no row, a `pending` row and a `destroyed` row, and with the Flutter preparation client test against a contract that includes the stripping transformation.
- [ ] 3.3 In `submit-content` and `admin-content-submissions`, add `verified_asset_id` after a lookup only for `destroyed` rows, never refuse before the RPC, and map `asset_unavailable` to HTTP 409 `ASSET_UNAVAILABLE`. Verify with function tests for a refusal, a verified re-upload, a missing object, and replay with an unavailable URL that returns the original acknowledgement.
- [ ] 3.4 Add `cleanup-submission-images` with dry run, reconciliation, scanning with a 48-hour grace period, reservation, destruction by `asset_id`, a time budget, the status row, a summary log line with counts only, and an error event after three consecutive failures. Add its `config.toml` entry. Verify with function tests using fake Cloudinary and store dependencies: a recent and an old orphan, a shared image, a reference check failure, a timeout after a successful destroy, a certain failure, overlapping runs, a stale retry after a re-upload, an interrupted scan that is not recorded as complete, and a dry run that writes nothing.

## 4. Flutter

- [ ] 4.1 Add a session operation that clears one staged asset's persisted upload progress. In `AdminSubmissionEditorViewModel`, on `ASSET_UNAVAILABLE` from staged association, clear that progress and upload and associate again once per asset per Save. On a second refusal, end the Save in `partialFailure`. Verify with ViewModel tests: a successful re-upload leaves other confirmed images untouched, a second refusal stops without a third upload and keeps the file, and a restart between the two attempts resumes from the cleared receipt.
- [ ] 4.2 Verify, with a Public ViewModel and repository test, that a 409 `ASSET_UNAVAILABLE` keeps the form and `client_submission_id`, is logged as unconfirmed, and that the retry prepares and uploads the image again. No production change is expected. Run `flutter analyze` and the affected tests.

## 5. Release

- [ ] 5.1 Deploy the migration, then the updated `prepare-cloudinary-upload`, `submit-content`, `admin-content-submissions` and `import-external-events`. Verify against production that a new upload's original has no personal metadata, and that a Public submission and its retry from the current app's payload succeed.
- [ ] 5.2 Add and run the historical sanitization tool from the design over every referenced `public_id` and every image used by import. Overwrite in place those with personal metadata, and update `media` version and dimensions. Verify by recording the counts in the PR (checked, clean, sanitized, failed) and by re-running the audit with zero personal metadata found.
- [ ] 5.3 Deploy `cleanup-submission-images` and run it in dry-run mode. Verify by recording the counts in the PR and checking that no destruction row was written.
- [ ] 5.4 Enable destruction and schedule the daily operator cron. Verify by recording in the PR one complete production run with its counts, the `last_complete_scan` time, and zero destructions left pending after reconciliation.

## Workflow follow-up

- Update #69 with the clarifications to invariants 18 and 19 that the review proposed, if the owner accepts them, and with the expiry of any retained backup copies.
- Archive the change after review and release.
