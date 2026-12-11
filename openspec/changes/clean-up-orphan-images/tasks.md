# Tasks

Tests listed under a task are written before its code. Each one targets an invariant of the design.

## 1. Database and Cloudinary

- [ ] 1.1 Feasibility gate, before implementing the tombstone logic of 1.2 and 2.1. Against the real Cloudinary account, with a disposable `content_submissions/` image, confirm and record the evidence that:
  - the URL version equals the upload timestamp;
  - destroy and a re-upload of the same `public_id` give a new `asset_id` and a strictly greater version, also when repeated within the same second;
  - Upload API destroy by `asset_id` with `invalidate` is available on the account;
  - after an ambiguous destroy and a re-upload, a retry by the original `asset_id` leaves the new upload available, while the old URL and a transformed variant stop being served after CDN propagation;
  - how URLs with an older or future version are delivered while an instance exists and after it is destroyed.

  If any assumption fails, stop and revise the retirement design before continuing.
- [ ] 1.2 Add an image tombstone table and a per-`public_id` transaction advisory lock inside `add_submission_assets`, the insertion point shared by public submit, Admin staged association and Admin `addAsset`. It takes the locks in `public_id` order and refuses every version of a `public_id` whose tombstone is unconfirmed and, once destruction is confirmed, any version not newer than the destroyed instance's; exact Admin replay still returns the existing row. A service-role marking operation takes the same lock, checks references and inserts the tombstone in one transaction. Verify with two-connection DB tests covering both orders:
  - a writer holding an uncommitted reference makes marking wait and then keep the image;
  - a committed tombstone makes the writer refuse without quota consumption;
  - both orders exercised through public submit, staged association and `addAsset`.

  Also verify that a future-version URL is refused while destruction is unconfirmed, that a newer upload, including one in the same second as the marking, is accepted after confirmation, and that exact Admin replay is unaffected.

  Record the Cloudinary `asset_id` and URL version with each tombstone. Start only after task 1.1 has passed.
- [ ] 1.3 In `prepare-cloudinary-upload`, return a distinct retryable error, with no URL, when the duplicate lookup finds a `public_id` whose tombstone is unconfirmed; after confirmation, return a newer deduplicated upload if one exists. Handler tests for the refusal, for a confirmed tombstone leading to a new authorization and for a newer upload being returned.
- [ ] 1.4 Two-connection DB test: a promotion copying an image into `media` and an account deletion removing its staging row, interleaved with the marking operation's reference check; the image is kept.

## 2. Cleanup job

- [ ] 2.1 Extend the existing Upload API destroy helper to target an `asset_id` with `invalidate`, keeping the `public_id` call used by the external-event importer, and check the signed request in its tests. Add the single `supabase/tools` cleanup job. It acts only on `content_submissions/<sha256>` IDs of the project's cloud, reporting any other URL. Each run takes, in order: every unconfirmed tombstone, resolved by looking up its recorded `asset_id` and destroying or confirming it; pending Auth deletions, through the command of `delete-guest-account-data`; and unreferenced `content_submissions/` images whose Cloudinary `created_at` is more than 7 days old, listed through the Admin API with pagination and its rate limits. For each candidate it calls the marking operation, and only after the tombstone commits destroys the image by the `asset_id` recorded in it with invalidation, then confirms the tombstone. A failed destroy is retried with backoff in the same run after looking up the `asset_id`; an instance that no longer exists confirms the tombstone, and tombstones left unconfirmed are reported. The reference check reads `media` and `submissions_assets` in a single query.

  Add a private, service-role-only run record in a migration: one summary row per run with start, end, mode, whether the Cloudinary listing completed, and counts of destroyed, kept and failed images. Unconfirmed tombstones give the per-image detail of work still to finish. A run whose listing stopped early, or that ended with failed destroys, unconfirmed tombstones or a failed Auth deletion, is incomplete; a report-only run never counts as a successful cleanup. Add Sentry cron check-ins at start and end carrying only the outcome and run reference, and configure the monitor's margin and maximum runtime to alert within 24 hours of the scheduled time on a missed start, a failure or an overrun. The report lists the last successful scan, failed or unconfirmed destroys, and Auth deletions pending for more than one day. The job defaults to report-only mode. Report-only runs check in to a separate Sentry environment; the production cleanup monitor receives an ok check-in only after a complete destructive run. Verify with a Deno test using fake clients for:
  - a referenced candidate skipped, including an image of a deleted account shared with another account;
  - a failed Auth deletion with a successful image scan, recorded as incomplete with a failure check-in;
  - an image whose only references an account deletion removed, picked up without any per-request queue;
  - a destroy that succeeded with a lost response, a new upload of the same bytes and a retry that leaves the new asset available;
  - a pending Auth deletion completed without the app from the record alone, and one already deleted confirmed by not-found;
  - a destroy timeout retried in the run, and a missing instance confirming the tombstone;
  - a run stopped after destroying an orphan and before confirming it, resolved by the next run so the same bytes can be referenced again;
  - the 7-day threshold on `created_at`, including an image whose last reference was removed after day 7;
  - a skipped run and a Cloudinary error in the same cycle: the run is recorded as incomplete, the failure check-in is sent, and a recovery run completes the scan within the margin;
  - a report-only run recorded and checked in without counting as a successful cleanup;
  - check-in payloads carrying no user data or asset URLs;
  - a non-app URL ignored and reported;
  - report contents.

  Add the scheduled GitHub Actions workflow that runs the job weekly in the mode set by a repository variable, and verify that it starts the job automatically in the right mode. Document the weekly cadence, the Sentry monitor settings, its alert channel and the owner.

## 3. Clients

- [ ] 3.1 Map the Admin association "retired" outcome to invalidating only the upload receipt, so the normal Save uploads the same bytes again or reuses a newer deduplicated upload. Extend the Admin staged-save tests: after the server refuses the receipt, restart the editor, then check that the next Save uploads the staged file again and keeps the draft's other edits; with the tombstone still unconfirmed, check that Save keeps the draft and succeeds after confirmation; confirm that ambiguous outcomes still keep the receipt.
- [ ] 3.2 Focused repository tests: a public submit refused by a tombstone, or by the preparation's retryable error, keeps the draft, and a later attempt prepares the photos again or reuses a newer deduplicated upload.

## 4. Release

- [ ] 4.1 Attempt a public submission, an Admin staged association and «Aggiungi foto» for the same image, both while the marking transaction is held and while a writer's transaction is held before marking; no row may point to a destroyed upload. Stop the job after a destroy and before its confirmation and check that the next run resolves the tombstone. Hold a preparation for a deleted identity across the deletion commit and confirm that its late upload is swept.
- [ ] 4.2 Drop one scheduled run, force an incomplete scan and force a run past its maximum duration, and check that each alert reaches the owner. These proofs, the Admin retry in the operators' production build and task 3.1 are the conditions for enabling destruction.
- [ ] 4.3 Publish the orphan removal rule in the Privacy Policy, with owner approval, once destruction is enabled.
