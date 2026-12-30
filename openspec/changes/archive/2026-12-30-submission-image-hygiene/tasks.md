# Tasks

## 1. Cloudinary checks on the real account (gate)

The scripts these checks used, `verify_cloudinary_image_hygiene.ts` and `measure_cloudinary_copy_latency.ts`, are not part of the change: they are in the history of PR #79, up to commit 2c055f9.

- [x] 1.1 Run `verify_cloudinary_image_hygiene.ts` against the real account. Verify by recording in the PR:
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

  Recorded on 2026-12-19: Upload API destroy by `public_id` with `invalidate=true`, `ok`, CDN 404 after 15 seconds. The Upload API at `/image/destroy` rejected `asset_id`, and the Admin API delete by `asset_ids` left the CDN copy served for over five minutes. On 2026-12-20 the Upload API destroy by `asset_id` failed at `/destroy` (HTTP 404) and at `/image/destroy` (HTTP 400), so the cleanup destroys by `public_id`; by `public_id` the CDN again answered 404 at the first check.
- [x] 1.3 Record whether Cloudinary backup is enabled, whether it holds copies, and how long it keeps destroyed versions, confirmed in the console. Verify by recording the values in the PR and, for retained copies, an expiry in #69. Copies that cannot be deleted, or without an expiry compatible with invariants 15 and 18, block tasks 5.2 and 5.3 until the design is revised.

  Recorded on 2026-12-19: backup disabled in the console, no copies retained; the script listed 0 versions.
- [x] 1.4 Verify on the real account that an upload signature is valid for at most one hour (relied on by the earlier draft; the copy design does not depend on it): run the verification script with `--signature-only`, which signs uploads 55, 65 and 120 minutes old. Record in the PR that only the first was accepted and the others were refused as stale. 

  Recorded on 2026-12-20: 55 minutes accepted; 65 and 120 minutes refused with HTTP 400 `Stale request … more than 1 hour ago`; cleanup complete.
- [x] 1.5 Measure the copy step on the real account with `measure_cloudinary_copy_latency.ts` and a real phone photo. Verify by recording in the PR the p50 and p95 of one copy and of a 5-image batch, and that no copy failed.

  Recorded on 2026-12-20: one copy p50 1.23 s, p95 1.53 s; 5 copies in parallel p50 1.54 s, p95 1.70 s; network baseline 0.80 s; no failures; cleanup complete.
- [x] 1.6 Extend the verification script with the exact copy step of the design, and run it on the real account: upload a fixture with personal metadata without stripping (as an upload signed before the rollout would be stored), copy it by URL from `v<version>/<public_id>` into `submissions/<uuid>` with `overwrite=false`, `fl_force_strip,f_webp` and `allowed_formats`, then download the copy's original. Verify by recording in the PR that the copy has no personal metadata under the audit tool's classification, not only the sentinel check, that format, dimensions and orientation by pixels are correct, and that the cleanup destroyed both objects.

  Recorded on 2026-12-23: all 7 fixtures (JPEG small, large and rotated, PNG, WebP, HEIC, GIF) kept their metadata as uploaded and had none in the copy, under both the sentinel and the audit classification; every copy is WebP with the right dimensions (the large JPEG at 2600x1800) and orientation; cleanup destroyed all 14 objects.
- [x] 1.7 Extend the destroy check to the delivered URL forms: after an invalidating destroy of an upload and of a copy, request the versioned original, an unversioned URL and a transformed URL like those the app requests. Verify by recording in the PR how long each form takes to answer 404. A form still served after `--cdn-wait` blocks 5.3 until the design is revised.

  Recorded on 2026-12-23: for the upload and for the copy, the versioned, unversioned (with and without extension) and `w_400` forms all answered 404 at the first repeated request, 15-16 s after the destroy (the check polls every 15 s, from one location).
- [x] 1.8 Find why the pilot of 5.1 answered `ASSET_COPY_UNAVAILABLE`, correct the request, and run the corrected helpers on the real account without deploying them. Verify that every copy is WebP for the Upload API, the Admin API and the stored bytes, without personal metadata for the audit classification, with the right picture, size and orientation, and that an unsupported format is refused.

  Recorded on 2026-12-27: Cloudinary had stored the copy as a JPEG, which the server refused. It does so when the WebP would be larger, as for detailed photos already compressed as JPEG. The fixtures of 1.1 and 1.6 were smooth gradients and one static GIF, always smaller as WebP, so those checks could not show it. Before the correction 3 JPEGs of this kind and an animated GIF were refused, and the import helper stored the animated GIF with author and location. After it, 14 synthetic sources (JPEG, PNG, WebP, HEIC and GIF, the 7 earlier fixtures included) and the upload of the pilot gave clean WebP copies, the import helper stored the GIF clean, and TIFF was refused. No imported or published GIF existed in production.
- [x] 1.9 In production, with the go-ahead of the owner, set the content preset to `fl_force_strip.awebp,f_webp` and run the check of the content preset in the runbook, on a synthetic JPEG and an animated GIF with author and location, signed by the corrected functions. Verify on the stored originals, not on a delivered URL or on the answer of the upload, that both have no personal metadata, that the JPEG is a WebP or a JPEG, and that the GIF and its copy are WebP and still animated. Otherwise restore `fl_force_strip,f_webp` and stop.

  Reported by the operator on 2026-12-28, in the PR: with the aligned preset the JPEG is stored as a clean WebP, and the animated GIF and its copy are clean WebP images with 3 frames and 0.6 s. It is their attestation: this repository holds no file of that check.

  What stays not verified: the importer's refusal of other stored formats (3.6) is tested only against simulated answers. The functions deployed between the rollout and the correction, from 2026-12-27 18:07 to 2026-12-28 09:54 UTC, can sign no more, and none of their signatures was tested with an animated GIF on the aligned preset: that stays not verified. It does not block this task, because no row can reference an upload.

## 2. Database

- [x] 2.1 Confirm in migrations, Edge Functions and the app that the five writers of the design are the only ones that write `submissions_assets.url` or `media.url`, and record in the PR the `statement_timeout` that applies to `service_role` requests in production. Any other writer is changed to one of the five paths in 2.2.
- [x] 2.2 Add a first migration with:
  - the canonical identity function for `content_submissions/<64 hex>` and `submissions/<uuid>`, with expression indexes on both tables;
  - `submissions_assets.source_receipt` (jsonb);
  - in `add_submission_assets`, the window check: a `submissions/` URL is accepted only with a `copy_created_at` less than one hour before `clock_timestamp()` and not more than five minutes after it, checked as the last step before the insert under the parent lock;
  - in `add_admin_submission_asset_once`, replay keyed by the parent and the canonical upload identity, from `source_receipt.url` or, for older rows, from `url`, with `metadata_conflict` on other dimensions, MIME or duration, and storage of the receipt on insert;
  - in `promote_content_submission`, the `asset_not_sanitized` outcome for a submission with any asset whose identity is an upload name, writing nothing;
  - read-only replay lookups for Public (user and client submission identity, also reporting an exhausted quota with the rule of `submit_content`) and Admin (parent and upload identity), granted only to `service_role`;
  - the function that detects an ambiguous URL, which names an upload or a copy without resolving to an identity; promotion refuses it like an upload;
  - the cleanup run table and the read-only reference RPC that returns, with one snapshot, which listed `public_id`s past their grace period have no reference, and fails while any row is ambiguous.

  Verify with database tests that:
  - URLs with an explicit port, or different cloud names, versions, extensions or transformations, resolve to the same identity, and other paths resolve to null;
  - every other form that the earlier Admin validator accepted for an upload or a copy is ambiguous, stops the reference RPC and blocks promotion, while unrelated URLs, and third-party ones that name no Cloudinary host, are not ambiguous;
  - a copy older than one hour, or more than five minutes in the future, is refused, and one within the window is accepted;
  - the Public lookup reports a replay also when the quota is used up, an exhausted quota otherwise, and changes nothing;
  - the reference RPC treats as referenced an image referenced only by soft-deleted media or by a rejected submission, and applies 48 hours to uploads and 24 hours to copies;
  - Admin replay returns the same row for a receipt with another version of the same upload, matches a legacy row by its URL, and returns `metadata_conflict` for other metadata;
  - concurrent same-identity requests at capacity create one row;
  - promotion of a submission with an upload-name asset returns `asset_not_sanitized` and writes nothing, while one with copies or import URLs is promoted as before.
- [x] 2.3 Add a second migration, deployed after the Edge Functions of 3.2 and 3.3, that makes `add_submission_assets` refuse a new URL whose identity is an upload name, or that is ambiguous. Verify with a database test that an upload URL is refused, that replays of existing rows still succeed, and that import URLs outside both prefixes are accepted.
- [x] 2.4 Regenerate the shared database types. Verify with the Edge Function type check.
- [x] 2.5 Add a third migration, compatible with the functions already deployed, with the record of import images written by their claim, the RPC that finds those to recover, the hourly reservations of copies, and the mode of a cleanup run and whether it was blocked. Verify with database tests that:
  - the claim and its record are one transaction, and a second claim returns no name;
  - a refused image is found at once, a started one only after 24 hours, and one that a row references never, in any form of its URL;
  - concurrent reservations cannot pass either limit, expired ones free it, and a created submission releases its own;
  - neither guests nor signed-in users can read or call any of it;
  - the functions and tests from before it still pass.

## 3. Edge Functions

- [x] 3.1 In `_shared/cloudinary.ts`:
  - add the shared copy helper: a signed upload by URL from `https://res.cloudinary.com/<cloud>/image/upload/v<version>/<public_id>`, built from validated values, with `public_id` `submissions/<uuid>`, `overwrite=false`, `fl_force_strip.awebp,f_webp,q_80` (from 1.8) and `allowed_formats`, returning `secure_url`, width, height and `created_at`; and its failure classification with `lookupCloudinaryImage` (authoritative 404 → unavailable, anything else → copy unavailable);
  - add resource listing by prefix, 500 per page, following `next_cursor` up to a page cap;
  - make the destroy send `invalidate=true` through the Upload API, by `public_id`, distinguishing `ok`, `not found`, definite errors and unknown outcomes;
  - add `allowed_formats` and `fl_force_strip.awebp,f_webp` (from 1.1 and 1.8) to `uploadRemoteImage`, and the transformation to `prepareCloudinaryUploadFields`, whatever the size limits.

  Verify with `deno test` on `_shared/cloudinary_test.ts`, covering the source URL built from a receipt, the copy request and response shape, each failure class, null limits, pagination, and each destroy outcome.
- [x] 3.2 In `submit-content`: resolve replay and an exhausted quota with the read-only lookup before copying; copy every image in parallel with the shared helper; on any failure answer 409 `ASSET_UNAVAILABLE` or 503 `ASSET_COPY_UNAVAILABLE` without calling the RPC; pass the copies' values to `submit_content`. Verify with function tests for:
  - a replay that copies nothing, also when the upload is gone;
  - an exhausted quota that answers 429 and copies nothing;
  - a new submission whose rows hold the copies, with server dimensions;
  - a destroyed upload (409, no quota consumed);
  - a copy timeout with a failing lookup (503);
  - a concurrent duplicate whose RPC replays.
- [x] 3.3 In `admin-content-submissions`, for both `associateStagedAsset` and `addAsset`: validate that the URL is an upload URL of the configured cloud with a version; copy with the shared helper; return the stored copy. For `associateStagedAsset`, resolve replay before copying. Map `asset_not_sanitized` from promotion. Verify with function tests for:
  - a staged replay without a copy, including a receipt with another version of the same upload, and a legacy replay;
  - the R04 sequence: two requests with the same receipt, one copy succeeds and commits, the other fails because the upload was destroyed and answers 409, then a re-upload of the same file replays the first association; exactly one row results;
  - a new staged association and an `addAsset` with copies, and both with a destroyed upload (409) and a copy timeout (503);
  - a refused non-upload URL;
  - a promotion refused with `asset_not_sanitized`.
- [x] 3.4 Add `cleanup-submission-images` with:
  - the `CLEANUP_SUBMISSION_IMAGES_CRON_SECRET` header check, done with `safeEqual` before any privileged client is created, and JWT verification off in `config.toml`;
  - full listing of both prefixes at each run, 500 per page, up to 50 pages and a quarter of the time budget for each prefix, with no state kept between runs;
  - the reference RPC per batch of 500;
  - destroy of the candidates of both prefixes in random order, at most 10 at a time, until the budget ends, counting `ok` and `not found` as destroyed and anything else as undestroyed;
  - dry run, one run table row (start, end, dry run, complete, counts per prefix) inserted at the start and completed at the end, and a summary log line with counts only.

  Verify with function tests using fake Cloudinary and store dependencies:
  - a missing, wrong or user-token caller, unauthorized with no state read;
  - a recent and an old orphan in each prefix, with the recent one listed first;
  - a shared upload and a promoted copy referenced from two tables;
  - a failed reference check, which destroys nothing of that batch and leaves the run incomplete;
  - a listing over several pages; a listing that fails or reaches the cap, recorded as incomplete;
  - failing destroys that use up the budget, recorded as undestroyed, while over several runs the other candidates of both prefixes are attempted;
  - a dry run that destroys nothing.
- [x] 3.5 Add `supabase/tools/repair_submission_images.ts`, the repair batch of the design, with its procedure in the runbook. This task is only the tool and its local verification: nothing was run against production, where the plan, the pilot, the batches and the final audit belong to 5.1. Verify with tests on synthetic images, using the real Edge Function handlers:
  - a run without `--execute` makes no remote change, and a short, stale or edited input is refused;
  - each request of a replacement below the limit, at the limit and of an original under its own hash, lost before or after it takes effect, is recovered without losing or duplicating the photo;
  - the order announced by the dry run is the one of the execution, also when a repair is resumed;
  - a copy that is not clean, another photo returned by a replay and a damaged saved file never lead to a deletion;
  - a clean copy of the wrong picture is contested, corrected by hand and reconciled, also after an interruption, without touching the other repairs;
  - a repair is not accepted without the comparison of a person, nor closed without its original or a recorded decision, and a photo left out is counted apart;
  - concurrent changes of the submission, an expired session and a second run on the same workspace stop it;
  - with the real database functions, the runbook export and lost answers lead to the same result;
  - outputs hold no URL, identity, metadata value or token.
- [x] 3.6 In `import-external-events`, associate an imported image only when Cloudinary answers that it stored a JPEG or a WebP. Destroy any other, report it and associate nothing. Verify with function tests through the real Cloudinary client and simulated answers:
  - a GIF, PNG or JPEG source stored as WebP or JPEG is associated as before;
  - a stored GIF, PNG, unknown or missing format never reaches `add_submission_assets`, is destroyed once by its own `public_id`, and is reported without provider text, also when the destroy is not confirmed;
  - an uncertain association still destroys nothing.
- [x] 3.7 In `audit_image_metadata.ts`, exempt the description and the copyright of the sRGB profile of Chromium browsers, recognized by the SHA-256 of its complete bytes. This task is only the tool and its local verification: the retry of the refused repair in production belongs to 5.1. Verify with a synthetic browser image and the real ExifTool:
  - with the verified profile alone the image is clean, and with EXIF or XMP as well it keeps their categories;
  - the same texts in other bytes, a truncated profile, a second one, also inside EXIF, and the same tags in other groups are never clean;
  - from a manifest with a copy refused as not clean, a dry run selects only that entry and changes nothing, and its execution audits the stored copy before it deletes the original, uploads and adds nothing, and leaves the repair to be compared.
- [x] 3.8 In `audit_image_metadata.ts`, exempt also the header signatures, and recognize the public profile `sRGB-v2-micro` of Compact ICC Profiles and its variant with 28 as the size of the description, by the SHA-256 of their complete bytes. Record in the README the source, the analysis of the description against the ICC specification and why the malformed variant is accepted. As in 3.7, only the tool and its local verification. Verify with the published file and the real ExifTool:
  - both digests are reproduced, and the variant differs from the published file in one byte;
  - each profile alone is clean, and with EXIF, IPTC or XMP as well it keeps their categories;
  - a change of any single byte of a verified profile, and any other size, offset, terminator, Unicode or Macintosh text of the description, is never clean;
  - two verified profiles together, in either order, are not clean;
  - the retry of 3.7 gives the same result from the checkpoint of the second incident.
- [x] 3.9 In `audit_image_metadata.ts`, exempt the IPTC code `compositeWithTrainedAlgorithmicMedia` and the toolkit of the packet that ExifTool writes for it, recognized by its complete bytes, where only the four digits of the version can vary. As in 3.7, only the tool and its local verification. Verify with a synthetic reference and the real ExifTool:
  - the digest of the reference is reproduced, and a change of any other byte is never clean;
  - another toolkit, source, namespace, text, comment, CDATA, instruction, padding or NUL byte, and a second packet in either order, are not clean;
  - EXIF, IPTC, other XMP and an unknown colour profile beside the packet keep their categories;
  - the retry of 3.7 gives the same result from the checkpoint of the third incident.
- [x] 3.10 In `repair_submission_images.ts`, read the saved original again and check its digest right before every deletion, also when a repair resumes from its copy. Verify with tests, from both checkpoints of that state:
  - a missing or damaged file stops the batch with the original still on the submission and no other entry changed, and the repair goes on after the file is saved again;
  - a deletion whose answer was lost is still recovered without the file.
- [x] 3.11 In the repairs by hand, never close or accept a replacement whose original cannot be verified, whatever the owner decided about the publication. In the runbook, count the decisions to go without an original apart from the files that are missing, and give the two ways to save an original as alternatives. Verify with tests:
  - a replacement without its original is refused by `settle`, `accept` and `check`, also in a manifest where an earlier version closed it, and a photo left out with a decision is still accepted and counted apart;
  - the counts of the runbook are those of `repair check`, also with a damaged file that ExifTool still reads.
- [x] 3.12 Make imports recoverable (Import record in the design). Verify with function tests and with the real database functions:
  - an answer lost by the upload, by the destroy and by the association, and an interruption before and after the destroy, each recovered by a later run, once or repeated;
  - a refusal after the error list is full is recorded and recovered;
  - an association that may have succeeded is never destroyed while a row references it.
- [x] 3.13 Limit the copies of submissions that are not created (Limit on failed copies in the design). Verify with function and database tests:
  - a batch with a valid and a missing photo sent again and again stops at the limit of the user, without another copy or lookup;
  - concurrent requests and several users stop at the shared limit with a 503;
  - a replay reserves nothing, also at the limits, and a refused attempt that succeeds later is created with its usual quota;
  - a JPEG answer with a missing source is a 409, and with a present or uncertain source a 503, with both reasons in the log.
- [x] 3.14 In `cleanup-submission-images`, give each prefix its own pages and time, measure the listing without the start of the run, record who sent the run, and say whether a sample was a candidate, by its digest. Verify with function and database tests:
  - a first prefix at its limit with a second one populated, a timeout, a failed check and repeated scans, with the counts and the destroys of the verified batches;
  - the SQL of the runbook on an answer that is missing, expired, timed out, refused after a success, of another run, or without a row, and on a cron that did not start;
  - a late destroy that removes an upload made again, once and twice, with the recovery of Public and Admin and every associated copy untouched.
- [x] 3.15 Bind `repair accept` to the list of pairs that the person compared: a pair that changed after the list is refused, also when the number is the same. Verify with tests of the tool and of the runbook commands.
- [x] 3.16 In `cleanup-submission-images`, decide about the sample before the first destroy, and answer the start, the pages and the time of each prefix (Authorization of a destructive run and Capacity in the design). Verify with function tests and the SQL of the runbook:
  - with other candidates, a sample that is absent, uploaded again or referenced, a failed check of another batch and a partial listing: no destroy, and a run recorded as blocked, with its real `complete`;
  - a valid sample and a complete scan: every candidate is processed; a run of the cron without a sample is unchanged;
  - no name or digest in the logs or in the answer;
  - the cron cannot be scheduled from a blocked, dry, incomplete or partial run;
  - 1,000 uploads in two pages of 10 seconds and 1,000 copies in two of 1 second: no room to double; also a slow start, an empty prefix, the exact deadlines, missing or impossible times, and room for both.
- [x] 3.17 Count the recovery of imports for its batch only, apart from the state in the database (Import record in the design). Verify with function tests and the SQL of the runbook:
  - eleven images to recover and ten destroyed: no failure, and one still open;
  - a confirmed destroy whose state is not written, and a refusal after the recovery of the same run: still open, and closed by a later run;
  - a report that is missing, expired, timed out, or without a recovery: not verified;
  - refused, due and waiting images are told apart, and one that a row uses is not work left.
- [x] 3.18 Review the two accepted risks on the code (What a late destroy can reach and Limit on failed copies in the design). Verify with tests that six accounts use up the shared limit and a refused attempt does not prolong it, and that without the Admin API a photo is still signed with `overwrite=false`, never replaced, and found as a duplicate again afterwards.
- [x] 3.19 Verify the importer by the run of its cron (Import record in the design). The report says its `mode`. Verify with a function test and the SQL of the runbook:
  - a cron that did not start, failed, or queued a request without a usable answer, followed by a run by hand that succeeds: not verified;
  - a run by hand after a valid one, and the start that is skipped, in winter, in summer and on the days when the clocks change: the right run is read;
  - two answers that can be of the same start, or another job that calls the importer: not verified;
  - each of the three counts missing, null, fractional, negative, textual or out of range: not verified, without an SQL error.

## 4. Flutter

- [x] 4.1 In the Admin repository, accept a staged association whose `id`, width and height are positive and whose URL is a Cloudinary delivery URL, without requiring the receipt's URL or dimensions. In `AdminSubmissionEditorViewModel`:
  - keep the confirmed copy with the receipt in the in-memory editor session, and recognize the association by its `id` and confirmed values;
  - add a session operation, guarded by the activation, that clears one unassociated staged asset's progress, and on `ASSET_UNAVAILABLE` from staged association clear it, then upload and associate again once per asset per Save. On a second refusal, end the Save in `partialFailure`, keeping the file;
  - on `ASSET_COPY_UNAVAILABLE`, keep the receipt and stop recoverably;
  - for `addAsset`, report `ASSET_UNAVAILABLE` and `ASSET_COPY_UNAVAILABLE` as recoverable failures without automatic re-upload;
  - report `asset_not_sanitized` from promotion, keeping the submission pending.

  Verify with repository and ViewModel tests:
  - a copy with another URL and dimensions is confirmed, and later observations and retries in the same open editor neither upload nor associate it again;
  - a successful re-upload leaves other confirmed images untouched;
  - a second refusal stops without a third upload;
  - a 503 keeps the receipt;
  - authority revoked or an obsolete activation during the re-upload starts no further call and records nothing;
  - `addAsset` and promotion report the new errors.

  Run `flutter analyze` and the affected tests.
- [x] 4.2 Verify, with a Public ViewModel and repository test, that 409 `ASSET_UNAVAILABLE` and 503 `ASSET_COPY_UNAVAILABLE` from submission:
  - keep the form and `client_submission_id`;
  - are logged as unconfirmed;
  - lead the retry to prepare and upload the image again.

  Also verify that a Cloudinary 400 for a format outside `allowed_formats` is reported at the upload boundary without persisting the image, in both editors. No production change is expected.
- [x] 4.3 Move the reusable helpers of the server-copy tests of `admin_live_save_test.dart` to `test/support/`. No production change. Run `flutter analyze` and the affected tests.

## 5. Release

- [x] 5.1 Follow section 1 of the runbook in `supabase/tools/`. Hold the promotion of imports from before the rollout until the audit and its repairs are finished. Suspend the importer's cron and wait at least 400 seconds, so that no run of the old function is in progress. Deploy the migration from 2.2 and run the reference preflight. With the old functions, submit a synthetic photo and sign the upload of another. Add the stripping transformation of 1.8 and the `allowed_formats` list from 1.1 to the content preset. Deploy the updated `prepare-cloudinary-upload`, `submit-content`, `admin-content-submissions` and `import-external-events`, and release the Admin app with 4.1, together. Upload with the old signature after the deploy and within 55 minutes of signing; if that time is missed, that check is not verified and this task stays open until a reviewed change accepts the missing evidence or defines another test. Check the preset (1.9). Check the promotion refusal before repairing or rejecting the submission it uses. Resume the importer's cron. At least 400 seconds after the deploy, apply the migration from 2.3 and check that no transaction started before it is still running. Then export every distinct image URL of the pending submissions, run the audit tool on them, compare its total with the SQL count and check that the images it reports as out of scope are really on other sites. Replace each photo that blocks the audit with the repair batch of 3.5, starting with a pilot that the owner approves, or by hand where it cannot (save the original, add, check, then delete; at the five-photo limit delete before adding). Compare every copy with its original, until `repair check` is accepted, the audit is repeated and accepted, the preflight returns no row and no entry is open. Review privately the usage conditions of every photo replaced or left out before promoting its submission. After an interruption, reconcile the open entries first. After the correction of 1.8 and 3.6, follow the section of the runbook on resuming: compare the deployed functions with the checkout, deploy only those that differ, check the preset, retry the failed pilot entry with `--retry` in the same workspace, and only then resume the importer. A submission with an open entry is never promoted. Do not commit the manifest, the files, the exports or the URLs. Verify against production that:
  - a new Public submission stores a copy under `submissions/` with no personal metadata, checked with the audit tool, also from an upload signed before the rollout and made after it (a photo uploaded before the rollout is not equivalent);
  - its retry with the same payload is a replay;
  - an Admin association returns a copy and its replay returns the same one;
  - promoting a pending submission with an upload-name asset is refused with `asset_not_sanitized`.

  Reported by the operator on 2026-12-28, in the PR: zero ambiguous references, audit of 307 of 307 images clean, 277 repairs accepted and none open, the usage conditions reviewed, the hold released and the importer active with a limit of 5. The upload `late` was signed at 18:03:09 UTC and uploaded at 18:09:36 UTC of 2026-12-27, and the operator attests that all four deploys had answered success before it. The exact time of the last deploy was not recovered. This task asks for the order, not for that time, so the attestation is accepted; the window of about 18:07 UTC written in 1.9 agrees with it. The first run of the cron with the limit of 5 was not observed: it is checked in 5.4.
- [x] 5.4 Release the corrections of 2.5, 3.12 to 3.14, 3.16, 3.17 and 3.19 with the section of the runbook of that name, before 5.2. Verify by recording in the PR:
  - the hourly allowance of the Admin API, at least 500;
  - the limits of anonymous sign-ins and the CAPTCHA of the production project, and the decisions of the owner under Open Questions in the design;
  - that the migration was applied with the importer suspended, and that the deployed functions are the ones of the checkout;
  - `recovery verified` from the runbook's query, for the run that the cron itself started at midnight in Rome after the release, never for one sent by hand: a valid report without failures and no open image in the database;
  - how many import images from before the record no row uses, and that the owner decided on each.

  Reported by the operator on 2026-12-29, in the PR: a limit of 500 Admin API calls per hour, with 499 left at that moment; 30 anonymous sign-ins per hour for each IP address; the CAPTCHA off, and never on. The owner decided to keep the limits of 3.13 and the lookup of duplicates, to change nothing in Supabase Auth, and to accept that the allowance can be used up. The shared limit on the lookups is a separate change (#91), and no task here waits for it.

  Reported by the operator on 2026-12-29 and 2026-12-30, in the PR:
  - **Release.** The importer was suspended before the migration, the waits of the runbook were respected, and the three migrations are in production. The deployed source of the five functions was the one of the checkout. The importer was then resumed.
  - **Query of the runbook.** `recovery verified`, for the run that the cron started at midnight in Rome on 2026-12-30: 0 destroyed, 0 failed and 0 unrecorded in its batch, and no open image.
  - **Imports from before the record.** 138 images that no row uses. The owner chose 137 for removal by hand, and Cloudinary answered `ok` for each. One was kept, and the reason was not given. That the group came from the run that ended with `WORKER_RESOURCE_LIMIT` was not established.

  What stays not verified: this run did not exercise the refusal of other stored formats on the real account (3.6), and did not measure the limit of 5 on its own, which 5.1 had left to this task. Neither is a criterion of this task.
- [x] 5.2 Run `cleanup-submission-images` in dry-run mode, with its secret and the version of 5.4. Verify by recording in the PR the result of that request, the counts per prefix, the images that a run can list per prefix, `room_to_double` true (an empty answer is not verified), and that nothing was destroyed.

  Reported by the operator on 2026-12-30, in the PR, with the version of 5.4: a complete scan, not blocked, whose response agrees with its recorded run, after a preflight without ambiguous references.

  | | Listed | Kept | Candidates | Destroyed | Images that a run can list (estimate) |
  |---|---|---|---|---|---|
  | Uploads | 438 | 314 | 124 | 0 | 4,000 |
  | Copies | 324 | 282 | 42 | 0 | 18,000 |

  `room_to_double` was true. The operator confirmed separately that the Cloudinary inventory had not changed. An earlier dry run, made with the previous version of the function, is not the evidence of this task.
- [x] 5.3 Enable destruction, schedule the daily operator cron, and add to the operator runbook in `supabase/tools/` the manual status check with its three incident conditions, and the forward-only rollback from the design. Send the first destructive run only with an eligible unreferenced image as its sample, still the instance that the test uploaded and a candidate of a complete dry run of the same day. That run destroys every candidate, or nothing when it is blocked. A blocked run, or one without `room_to_double` in the dry run of the same day, does not allow the cron. Schedule the cron only after that image is confirmed as removed from Cloudinary and, in its versioned, unversioned and transformed forms, from the CDN. Verify by recording in the PR one complete production run, read through its own request, with its counts and that confirmation, and then a complete run of the cron itself after the activation.

  Reported by the operator on 2026-12-30, in the PR:
  - **Before.** The sample was the instance that the test uploaded, old enough and without references, and its three delivery forms answered 200. The dry run of the same day was complete, with `sample` = `candidate` and `room_to_double` true. An independent inventory of Cloudinary and a census of the database matched its 166 candidates, and none was a replacement of the repair batch. The origin of each candidate was not established for all of them: the owner reviewed the inventory and authorized the destruction.
  - **First destructive run**, on 2026-12-29. Complete, not blocked, `sample` = `candidate`: 124 uploads and 42 copies destroyed, none left undestroyed. The operator confirmed that the sample was gone from Cloudinary, and the audit of its three delivery forms gave `total` 3 and `verified` true. From this run the release is forward-only.
  - **Cron.** Scheduled after that confirmation, with the guarded statement of the runbook. Its first run, on 2026-12-30, gave `scheduled run verified`: complete, not blocked, 314 uploads and 282 copies listed and kept, 0 destroyed and 0 undestroyed, which is the inventory expected after the first destructive run.

  The status check, its three incident conditions and the forward-only rollback are in the runbook.

## Workflow follow-up

- **When a review finding blocks this plan.** Only if it shows one of these: a referenced image that is destroyed; personal metadata in a newly published image; a lost submission; an irreversible step without a safeguard. Any other valid finding becomes a task here or in the implementing PR, or is closed with a reason. The two properties of the design are proved by the database tests of section 2, not by more plan text, and the only irreversible step is 5.3.

- #69 was updated on 2026-12-20 with the split into 2A (this change) and 2B (historical images), the exclusion of third-party images from invariant 19 and the promotion block, and on 2026-12-29 with the state of this change and the corrected stripping transformation. When this PR is approved, comment on #69 with the outcome.
- The historical-images change (2B) carries the constraints listed in the design under "Contract with changes 3, 4 and the historical-images change", replaces historical references through the copy step, lifts the promotion block, and verifies with the audit tool, including `--retired`.
- Change 4 carries the obligations listed in the same design section.
- The change was released on 2026-12-30 and archived in the same PR, at the request of the owner. The review and the merge of the PR stay with the owner. Backend observability is a separate change (#92).
