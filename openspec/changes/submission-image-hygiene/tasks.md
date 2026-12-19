# Tasks

## 1. Cloudinary checks on the real account (gate)

- [ ] 1.1 Run `supabase/tools/verify_cloudinary_image_hygiene.ts` against the real account. Verify by recording in the PR:
  - the content preset's transformation and allowed formats;
  - the chosen stripping flag;
  - that every `candidate`, `candidate_no_limits` and `import_candidate` case shows no personal metadata, with orientation correct by pixels;
  - whether `old_signatures_stripped` (`current` and `current_no_limits`) is true after the flag is added to the preset. If it is not, the barrier is the rollout time plus one hour.

  Any accepted format the fixtures do not cover (for example HEIC) is checked by hand and recorded.
- [ ] 1.2 From the same run, verify that the destroy check passes. Record in the PR:
  - the destroy method that worked, and its `ok`/`deleted` and stale `not found` responses;
  - the seconds until the CDN answered 404;
  - that the new object survived the stale retry and was downloadable;
  - that the overwrite check passed: an original with metadata, overwritten in place with the flag and `invalidate=true`, leaves a clean new URL, and the old cached URL stops exposing the metadata, with the seconds it took;
  - that the cleanup succeeded.

  If CDN invalidation does not work with either destroy method, or with the overwrite, stop and settle it (method or support request) before tasks 3.4 and 5.2.
- [ ] 1.3 Record whether Cloudinary backup is enabled, whether it holds copies, and how long it keeps destroyed or overwritten versions, confirmed in the console. Verify by recording the values in the PR and, for retained copies, an expiry in #69. Copies that cannot be deleted, or without an expiry compatible with invariants 15 and 18, block tasks 5.3–5.5 until the design is revised.

## 2. Database coordination

- [ ] 2.1 Audit every writer of `submissions_assets` and `media` in the current migrations, RPCs and Edge Functions. Verify by listing each writer in the PR, either as a copy of a reference that already exists in the same transaction, or as a path that must take the image lock (handled in 2.3).
- [ ] 2.2 Add a migration with:
  - the canonical `public_id` SQL function, with expression indexes on both tables;
  - `private.image_destructions`, with a generation drawn from a sequence;
  - the cleanup status table;
  - the read-only per-page reference RPC;
  - the fenced reserve, confirm and mark-rewritten RPCs.

  Grant them only to `service_role`. Verify with database tests that:
  - URLs with different cloud names, versions, extensions or transformations resolve to the same identity, and non-matching paths resolve to null;
  - reservation refuses a referenced image, including one referenced only by soft-deleted media or by a rejected submission;
  - neither a reservation nor a rewrite mark replaces a `pending` row;
  - a confirmation with a stale generation or `asset_id` changes nothing.
- [ ] 2.3 Change `add_submission_assets` to:
  - take sorted image locks after the parent lock;
  - return `asset_unavailable` for a `pending` row, or for a `destroyed` or `rewritten` row without a `verified_asset_id` and `verified_generation` that satisfy the reopen transition;
  - delete the row when the reopen succeeds.

  Change `submit_content` to roll back and return `asset_unavailable` instead of raising. Add the lock to any writer found in 2.1. Verify with real-PostgreSQL tests:
  - reservation against Public and Admin association, in both orders;
  - a multi-image batch against two reservations, without deadlock;
  - a stale verification: generation G observed, then the state changed to H, then the RPC resumed. It is refused;
  - a `rewritten` row: a matching verification reopens it, and a missing verification is refused;
  - a stale reservation over `pending(B)` and a stale confirmation of A while B is pending. Both leave B intact;
  - replay of a committed submission and of a committed Admin receipt with an unavailable URL, still returning the original outcome;
  - no quota consumed on refusal.
- [ ] 2.4 Regenerate the shared database types. Verify with the Edge Function type check.

## 3. Edge Functions

- [ ] 3.1 In `_shared/cloudinary.ts`:
  - return `asset_id` and `created_at` from lookup, keeping authoritative 404 distinct from timeout, rate limit, authentication and shape errors;
  - add paged resource listing by prefix;
  - add the destroy method proven in 1.2, by `asset_id` with `invalidate=true`, reporting per-asset confirmation;
  - add the stripping flag (from 1.1) to `prepareCloudinaryUploadFields`, whatever the size limits, and to `uploadRemoteImage`.

  Verify with `deno test` on `_shared/cloudinary_test.ts`, covering null limits, pagination, each lookup error class and ambiguous destroy responses.
- [ ] 3.2 In `prepare-cloudinary-upload`, skip the duplicate response when a destruction row exists for the `public_id`, and authorize an upload instead. Keep accepting the signed field set of installed clients. Verify with function tests for no row, a `pending` row and a `destroyed` row, and with the Flutter preparation client test against a contract that includes the stripping transformation.
- [ ] 3.3 In `submit-content` and `admin-content-submissions`:
  - read the generation of `destroyed` and `rewritten` rows before the lookup. Pass `verified_asset_id` and `verified_generation` only for objects found whose `secure_url`, width, height and known MIME type equal the receipt's;
  - never refuse before the RPC;
  - map `asset_unavailable` to 409 `ASSET_UNAVAILABLE`, or to 503 `ASSET_VERIFICATION_UNAVAILABLE` when a lookup for that request failed.

  Verify with function tests for:
  - a refusal;
  - a verified re-upload;
  - an old receipt whose URL or dimensions differ from the current object, refused with 409;
  - an authoritative 404;
  - a lookup timeout, rate limit or provider error on a new association, giving 503;
  - the same three failures on a replay, returning the original acknowledgement.
- [ ] 3.4 Add `cleanup-submission-images` with:
  - the `CLEANUP_SUBMISSION_IMAGES_CRON_SECRET` header check, done with `safeEqual` before any privileged client is created, and JWT verification off in `config.toml`;
  - dry run;
  - reconciliation with the row's generation, capped at half of the time budget, and a `reconcile_only` mode;
  - per-page scanning with a 48-hour grace period;
  - fenced reserve, destroy and confirm;
  - a time budget;
  - the status row;
  - a summary log line with counts only.

  Verify with function tests using fake Cloudinary and store dependencies:
  - a missing, wrong or user-token caller, unauthorized with no state read;
  - a recent and an old orphan;
  - a shared image;
  - a reference check failure;
  - a timeout after a successful destroy;
  - a certain failure;
  - overlapping runs;
  - a stale retry after a re-upload;
  - an interrupted scan that is not recorded as complete;
  - a reconciliation that keeps failing without starving the scan;
  - a `reconcile_only` run that destroys and confirms every pending row and scans nothing;
  - a dry run that writes nothing.

## 4. Flutter

- [ ] 4.1 Add a session operation that clears one staged asset's persisted upload progress. In `AdminSubmissionEditorViewModel`:
  - on `ASSET_UNAVAILABLE` from staged association, clear that progress, then upload and associate again once per asset per Save. On a second refusal, end the Save in `partialFailure`;
  - on `ASSET_VERIFICATION_UNAVAILABLE`, keep the receipt and stop recoverably.

  Verify with ViewModel tests:
  - a successful re-upload leaves other confirmed images untouched;
  - a second refusal stops without a third upload and keeps the file;
  - a 503 keeps the receipt;
  - a restart between the two attempts resumes from the cleared receipt.
- [ ] 4.2 Verify, with a Public ViewModel and repository test, that 409 `ASSET_UNAVAILABLE` and 503 `ASSET_VERIFICATION_UNAVAILABLE`:
  - keep the form and `client_submission_id`;
  - are logged as unconfirmed;
  - lead the retry to prepare and upload the image again.

  No production change is expected. Run `flutter analyze` and the affected tests.

## 5. Release

- [ ] 5.1 Pause the importer's cron and wait longer than the Edge Function wall-clock limit, so that running invocations finish. Add the stripping flag to the content preset. Deploy the migration, then the updated `prepare-cloudinary-upload`, `submit-content`, `admin-content-submissions` and `import-external-events`, and record the barrier time. Keep the importer paused until 5.3 ends. Verify against production that:
  - a new upload's original has no personal metadata;
  - a Public submission and its retry from the current app's payload succeed.
- [ ] 5.2 Add the historical rewrite tool from the design, with its local manifest and final pass, and test it with fake Cloudinary and a database fixture. The tests cover:
  - a rewrite that swaps dimensions, marking the object `rewritten` and updating every `submissions_assets` and `media` row in one transaction;
  - a new association with a receipt issued before the rewrite but processed after it: refused as unavailable, never stored with old values;
  - an association committed between the Cloudinary overwrite and the mark, fixed by the mark transaction or by the final pass;
  - a promotion after the rewrite copying the new values;
  - Public replay unaffected;
  - an interrupted run that resumes from the manifest without rewriting completed objects;
  - a final pass that fixes a row still differing from the manifest.
- [ ] 5.3 After the barrier, and after the owner confirms that no Admin Save is pending and that the Admin stays unused until the final pass ends:
  - run the inventory of `media` URL populations, and handle any URL outside `content_submissions/` and import;
  - run the rewrite over every object under `content_submissions/` and every image used by import;
  - run its final pass.

  Then resume the importer and the owner's Admin use. Verify by recording in the PR:
  - the inventory;
  - the counts (listed, rewritten, references updated, rows fixed by the final pass, failed);
  - the final pass confirming that every object created before the barrier was rewritten, and that a sample shows no personal metadata.
- [ ] 5.4 Deploy `cleanup-submission-images` with its secret and run it in dry-run mode. Verify by recording in the PR:
  - the counts;
  - that no destruction row was written;
  - the estimated real-run time: dry-run time plus candidates times the measured cost of one reserve, destroy and confirm.

  If the estimate exceeds the budget, add the persisted progress marker from the design, with a test, before 5.5.
- [ ] 5.5 Enable destruction, schedule the daily operator cron, and add to the operator runbook in `supabase/tools/` the manual status check and the rollback procedure from the design (pause, drain, `reconcile_only` run, resume the rewrite from its manifest). Verify by recording in the PR:
  - that every destructive run until the job is declared operational recorded a complete scan. If any did not, add the persisted progress marker, with a test, before declaring it operational;
  - one complete production run with its counts;
  - the `last_complete_scan` time;
  - zero destructions left pending after reconciliation.

## Workflow follow-up

- Update #69 with the clarifications to invariants 18 and 19 that the first review proposed, if the owner accepts them, and with the expiry of any retained backup copies.
- Archive the change after review and release.
