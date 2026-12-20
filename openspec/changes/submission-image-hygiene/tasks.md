# Tasks

## 1. Cloudinary checks on the real account (gate)

- [x] 1.1 Run `supabase/tools/verify_cloudinary_image_hygiene.ts` against the real account. Verify by recording in the PR:
  - the content preset's transformation and allowed formats;
  - the chosen stripping flag;
  - that every `candidate`, `candidate_no_limits` and `import_candidate` case shows no personal metadata, with orientation correct by pixels;
  - which formats the app's image picker can produce on Android and iOS;
  - HEIC and GIF, now fixtures of the verification script;
  - the verified list of formats.

  Done when every format the preset and the import will accept is verified, and the list to set as `allowed_formats` is recorded. Whether signatures issued before the rollout are stripped is a rollout check, in 5.1.

  Recorded on 2026-12-20: JPEG, PNG, WebP, HEIC and GIF are clean in every candidate variant, stored as WebP with orientation correct by pixels, so `allowed_formats` is `jpg,png,webp,heic,gif`. Both editors use `image_picker` without filtering formats, so a gallery file in another format (for example AVIF, DNG or TIFF) will be refused at upload. Picker check on 2026-12-20: a Pixel (Android 17) returned a JPEG photo as JPEG and a screenshot as PNG; the iOS 27.2 simulator returned a HEIC from the library as JPEG and a screenshot as PNG; all four uploads succeeded. A photo taken on a physical iPhone is not checked, but HEIC is in the verified list either way.
- [x] 1.2 From the same run, verify that the destroy check passes. Record in the PR:
  - the destroy method that worked and its response;
  - the seconds until the CDN answered 404;
  - that the re-upload created a new object that was downloadable;
  - that the cleanup succeeded.

  Recorded on 2026-12-19: Upload API destroy by `public_id` with `invalidate=true`, `ok`, CDN 404 after 15 seconds. The Upload API at `/image/destroy` rejected `asset_id`, and the Admin API delete by `asset_ids` left the CDN copy served for over five minutes. On 2026-12-20 the Upload API destroy by `asset_id` failed at `/destroy` (HTTP 404) and at `/image/destroy` (HTTP 400), so the design destroys by `public_id` under an exclusive claim; by `public_id` the CDN again answered 404 at the first check.
- [x] 1.3 Record whether Cloudinary backup is enabled, whether it holds copies, and how long it keeps destroyed versions, confirmed in the console. Verify by recording the values in the PR and, for retained copies, an expiry in #69. Copies that cannot be deleted, or without an expiry compatible with invariants 15 and 18, block tasks 5.3 and 5.4 until the design is revised.

  Recorded on 2026-12-19: backup disabled in the console, no copies retained; the script listed 0 versions.
- [x] 1.4 Verify on the real account that an upload signature is valid for at most one hour, which the quarantine's `absent_verified_at` and the legacy upload window rely on: run the verification script with `--signature-only`, which signs uploads 55, 65 and 120 minutes old. Record in the PR that only the first was accepted and the others were refused as stale. Any other result blocks tasks 5.3 and 5.4 until the design is revised.

  Recorded on 2026-12-20: 55 minutes accepted; 65 and 120 minutes refused with HTTP 400 `Stale request … more than 1 hour ago`; cleanup complete.

## 2. Database coordination

- [ ] 2.1 Audit every writer of `submissions_assets` and `media` in the current migrations, RPCs and Edge Functions. Verify by listing each writer in the PR, either as a copy of a reference that already exists in the same transaction, or as a path that must take the image lock (handled in 2.3).
- [ ] 2.2 Add a migration with:
  - the canonical `public_id` SQL function, with expression indexes on both tables;
  - `private.image_destructions`, with a generation drawn from a sequence;
  - the cleanup status table;
  - the read-only per-page reference RPC;
  - the claim columns and the fenced reserve, confirm, quarantine, release and take-over RPCs;
  - the progress marker in the status row, and `absent_verified_at` on quarantined rows;
  - `private.replace_image_reference(old_url, new_url, width, height, mime_type)` for the manual procedure.

  Grant them only to `service_role`. Verify with database tests that:
  - URLs with different cloud names, versions, extensions or transformations resolve to the same identity, and non-matching paths resolve to null;
  - reservation refuses a referenced image, including one referenced only by soft-deleted media or by a rejected submission;
  - a reservation does not replace a `pending` row;
  - a take-over is refused before the claim lifetime and accepted after, and it quarantines a `pending` row whose claim expired unreleased;
  - a take-over of a released claim is accepted at once and does not quarantine;
  - a confirmation or quarantine with a stale generation or a superseded claim changes nothing;
  - a `quarantined` row is never reserved, confirmed or reopened;
  - `replace_image_reference` updates every `media` and `submissions_assets` row of the old image and bumps `modified_at`; it refuses a `pending`, `quarantined` or `destroyed` row for the new image, and accepts no row or a `reopened` row with the same URL, width and height.
- [ ] 2.3 Change `add_submission_assets` to:
  - take sorted image locks after the parent lock;
  - return `asset_unavailable` for a `pending` or `quarantined` row, or for a `destroyed` row without a `verified_asset_id` and `verified_generation` that satisfy the reopen transition;
  - mark the row `reopened` with the receipt's `secure_url`, width and height when the reopen succeeds;
  - accept a `reopened` row only for an asset whose URL, width and height equal the row's.

  Change `submit_content` to roll back and return `asset_unavailable` instead of raising. Add the lock to any writer found in 2.1. Verify with real-PostgreSQL tests:
  - reservation against Public and Admin association, in both orders;
  - a multi-image batch against two reservations, without deadlock;
  - a stale verification: generation G observed, then the state changed to H, then the RPC resumed. It is refused;
  - a `destroyed` row: a matching verification reopens it, and a missing verification is refused;
  - after a reopen to B, a stale receipt of the destroyed A is refused and B's receipt is accepted;
  - a stale reservation over `pending(B)` and a stale confirmation of A while B is pending. Both leave B intact;
  - replay of a committed submission and of a committed Admin receipt with an unavailable URL, still returning the original outcome;
  - no quota consumed on refusal.
- [ ] 2.4 Regenerate the shared database types. Verify with the Edge Function type check.

## 3. Edge Functions

- [ ] 3.1 In `_shared/cloudinary.ts`:
  - return `asset_id` and `created_at` from lookup, keeping authoritative 404 distinct from timeout, rate limit, authentication and shape errors;
  - add paged resource listing by prefix;
  - make the destroy call send `invalidate=true` through the Upload API, by `public_id`, with a 30-second request timeout, distinguishing `ok`, `not found`, definite errors and unknown outcomes (timeout, network error, unreadable response);
  - add `allowed_formats` (from 1.1) to `uploadRemoteImage`;
  - add `fl_force_strip,f_webp` (from 1.1) to `prepareCloudinaryUploadFields`, whatever the size limits, and to `uploadRemoteImage`.

  Verify with `deno test` on `_shared/cloudinary_test.ts`, covering null limits, pagination, each lookup error class and ambiguous destroy responses.
- [ ] 3.2 In `prepare-cloudinary-upload`, return 409 `ASSET_UNAVAILABLE` for a `quarantined` row; for any other destruction row, skip the duplicate response and authorize an upload. Sign only after a lookup that found the object absent, or when a row exists; on a lookup timeout, rate limit, authentication error or unreadable response, return a retryable 503 and sign nothing. Keep accepting the signed field set of installed clients. Verify with function tests for no row, a `pending` row, a `destroyed` row, a `quarantined` row, and a lookup failure for an existing image old enough for the cleanup, which signs nothing, and with the Flutter preparation client test against a contract that includes the stripping transformation.
- [ ] 3.3 In `submit-content` and `admin-content-submissions`:
  - read the generation of `destroyed` rows before the lookup. Pass `verified_asset_id` and `verified_generation` only for objects found whose `secure_url`, width, height and known MIME type equal the receipt's;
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
  - per-page scanning with a 48-hour grace period, resumed from the persisted progress marker;
  - a lookup before each destroy: a `pending` row destroys only the reserved `asset_id`; a `quarantined` row destroys any object found, until a lookup more than one hour after the quarantine sets `absent_verified_at`;
  - release of the claim after a definite error;
  - fenced reserve, destroy, confirm and quarantine: any destroy call without an answer quarantines the row before anything else;
  - a time budget;
  - the status row;
  - a summary log line with counts only.

  Verify with function tests using fake Cloudinary and store dependencies:
  - a missing, wrong or user-token caller, unauthorized with no state read;
  - a recent and an old orphan;
  - a shared image;
  - a reference check failure;
  - a timeout after a successful destroy, which quarantines the row;
  - a certain failure, which releases the claim, so the next reconciliation retries without quarantining;
  - a stale listing: the reserved object was replaced by a fresh re-upload, which is not destroyed and the row is confirmed;
  - overlapping runs;
  - with a fake Cloudinary whose destroy requests can stay pending after the client times out and take effect later: worker A reserves X and sends a destroy that times out, or pauses before sending it; its claim expires; worker B takes over and reconciles; X is uploaded again as X′; A's request then takes effect. The image is quarantined, no association of X′ was ever accepted, and no referenced object is destroyed;
  - a claimant that dies after sending a destroy, so that the take-over quarantines the row;
  - a reconciliation that destroys the remaining object of a quarantined row and leaves it quarantined;
  - a quarantined row whose original is gone and whose successor, uploaded with an older signature, is present: the successor is destroyed, and `absent_verified_at` is set only by a lookup more than one hour after the quarantine;
  - a scan candidate whose `public_id` is quarantined, skipped;
  - a destroy path call for an object younger than 48 hours, as change 4 makes it, which proceeds on a matching `asset_id`;
  - an interrupted scan that is not recorded as complete, and the next run that resumes from the marker and records the complete scan with the first run's start time;
  - a reconciliation that keeps failing without starving the scan;
  - a `reconcile_only` run that takes over every expired claim, destroys every remaining object and scans nothing;
  - a dry run that writes nothing.

## 4. Flutter

- [ ] 4.1 Add a session operation that clears one staged asset's persisted upload progress. In `AdminSubmissionEditorViewModel`:
  - on `ASSET_UNAVAILABLE` from staged association, clear that progress, then upload and associate again once per asset per Save. On a second refusal, end the Save in `partialFailure`;
  - on `ASSET_VERIFICATION_UNAVAILABLE`, keep the receipt and stop recoverably;
  - when preparation of the re-upload is refused with `ASSET_UNAVAILABLE` (a quarantined image), end the Save in `partialFailure`, keeping the file.

  Verify with ViewModel tests:
  - a successful re-upload leaves other confirmed images untouched;
  - a second refusal stops without a third upload and keeps the file;
  - a 503 keeps the receipt;
  - a restart between the two attempts resumes from the cleared receipt.
- [ ] 4.2 Verify, with a Public ViewModel and repository test, that 409 `ASSET_UNAVAILABLE` from preparation or submission and 503 `ASSET_VERIFICATION_UNAVAILABLE`:
  - keep the form and `client_submission_id`;
  - are logged as unconfirmed;
  - lead the retry to prepare and upload the image again.

  Also verify that a Cloudinary 400 for a format outside `allowed_formats` is reported at the upload boundary without persisting the image, in both editors.

  No production change is expected. Run `flutter analyze` and the affected tests.

## 5. Release

- [ ] 5.1 Add the stripping transformation and the `allowed_formats` list from 1.1 to the content preset. Deploy the migration, then the updated `prepare-cloudinary-upload`, `submit-content`, `admin-content-submissions` and `import-external-events`, and record the deploy time. Verify against production that:
  - a new upload's original has no personal metadata;
  - a Public submission and its retry from the current app's payload succeed;
  - `old_signatures_stripped` from the verification script, run again after the preset change.
- [ ] 5.2 Document in `supabase/tools/README.md` the manual procedure for historical images from the design: when to run it, the clean copy for pending submissions, the SQL update for published `media` and its `submissions_assets` rows, the manual deletion of old objects outside `content_submissions/`, the exclusion of third-party images, the start condition (a complete scan started more than 49 hours after the deploy, no `pending` row, every quarantined row with `absent_verified_at`), grouping by canonical identity, the replacement with `private.replace_image_reference`, including groups referenced only by accepted or rejected submissions, the helper's refusals and the different clean copy that resolves them, the private list of retired URLs, the repeated audit until `verified: true` on the referenced URLs and on the listing of every object created before the end of the legacy upload window, and the `--retired` check with every retired URL `unavailable`. Verify by review that every step uses an existing path and that no per-URL data is committed.
- [ ] 5.3 Deploy `cleanup-submission-images` with its secret and run it in dry-run mode. Verify by recording in the PR:
  - the counts;
  - that no destruction row was written;
  - the estimated real-run time: dry-run time plus candidates times the measured cost of one reserve, lookup, destroy and confirm.
- [ ] 5.4 Enable destruction, schedule the daily operator cron, and add to the operator runbook in `supabase/tools/` the manual status check and the rollback procedure from the design (unschedule, wait for claims to expire, repeat `reconcile_only` until the SQL check, including `absent_verified_at`, passes, keep the table). Verify by recording in the PR:
  - one complete production run with its counts;
  - the `last_complete_scan` time;
  - zero destructions left pending after reconciliation.

## Workflow follow-up

- Record in #69 the scope of invariant 19 (Cloudinary images; third-party images excluded) and that the manual procedure for historical images, ending with an audit that reports `verified: true`, is a prerequisite of change 4. The audit of 2026-12-19 found personal metadata in 26 of 116 `media` URLs (11 on Cloudinary, 6 of them outside `content_submissions/`; 15 third-party, out of scope) and 8 of 315 `submissions_assets` URLs.
- Update #69 with the clarifications to invariants 18 and 19 that the first review proposed, if the owner accepts them, and with the expiry of any retained backup copies.
- Archive the change after review and release.
