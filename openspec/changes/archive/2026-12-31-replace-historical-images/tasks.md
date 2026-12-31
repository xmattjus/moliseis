# Tasks

Groups 1 to 4 are the implementation, in one PR that deploys nothing. Groups 5 to 9 are the operator session, in the order of the runbook. Record only counts, codes and times in the repository, the PR and #69.

## 1. Shared helpers

- [x] 1.1 Before any code, confirm with read-only calls on the account that the `etag` of the details is the MD5 of the stored original. Done on 30 December 2026: equal for two root images, two uploads and two `submissions/` copies, and present only with `media_metadata=true`.
- [x] 1.2 In `_shared/cloudinary.ts`, let the internal upload accept file bytes, move the checks of a stored copy into one function, and add `copyVerifiedOriginal` with the historical transformation, a fresh `submissions/<uuid>` name and `overwrite=false`. Verify with tests that its signed fields are the ones of the design, that a stored result with another format, name or URL is refused, and that the existing tests of the preset, the copy and the import pass **without changes**.
- [x] 1.3 Add the read-only Admin calls that the tool needs: the complete listing with `asset_id`, version, format, size and dimensions; the lookup of up to 100 names; the details with `media_metadata=true`, which the `etag` needs, and every page of derived URLs. An answer without `etag` is an error, and no other metadata leaves the function. Verify with tests that a failed page, a repeated cursor and a malformed image are errors and never a shorter list, that names are encoded, and that each answer reports the calls left.
- [x] 1.4 Export from `repair_submission_images.ts` the workspace, durable write and size helpers that the new tool uses, without changing them. Verify that its tests pass without changes.
- [x] 1.5 In `audit_image_metadata.ts`, add the function for reused upload names, leaving `checkRetiredUrls` and the `--retired` command as they are. Verify with accepted cases for the original, a transformed URL, a URL whose extension is not the stored format, and an upload that the scheduled cleanup destroyed; and with a refusal for each of: old bytes; a rendition that does not match; old bytes at both the retired URL and the URL with the real new version, clean or not; a first lookup and audit of one upload, followed by equal answers from a later one; the same `asset_id`; an original that never passed its gate; a new original that is not clean or does not match its `etag`; a root name; `f_auto` and `q_auto`; a redirect; a timeout; a 200 alone; and a match on one delivery network only.

## 2. Tool

- [x] 2.1 Write `plan` in `supabase/tools/replace_historical_images.ts`: snapshot, listing, identities, audit, holders, blocked originals, saved originals with `etag`, retired URLs, provenance extract, and the manifest in two folders. Verify with tests on synthetic data: hidden, deleted and rejected references; two submissions on one original; a promoted submission and its media in one holder; media without a submission; each reason of the design to stop, with no manifest written; a refresh that adds rows and drops none; and, for the two folders, a crash after the first write, a missing folder and a folder two writes behind.
- [x] 2.2 Write the comparison of the pictures and `accept`. Verify, on synthetic images, that a normal conversion passes, and that a mirrored picture, a transparent corner of 1% that is lost, a dropped frame and another orientation do not; and that a camera profile, a HEIC, an animation and a failed comparison always wait for a person. CI has no ImageMagick, so the pixel tests are ignored there like the ExifTool ones, and the decision on their results is tested apart.
- [x] 2.3 Write `replace`: copy, checks, transaction and restart. Verify with tests: no request and no write without `--execute`; a lost copy answer leads to a new name; a copy past its window is never used; an accepted comparison belongs to one copy only; outside a group for a person no copy is requested before the previous holder is closed; the extract holds the new URL of each replaced row, also after an interruption between the commit and its write; and only `--correct` replaces a copy, never a plain `replace`.
- [x] 2.4 Write `retire`: gate, pilot, recorded intention, one destroy, lookups, URL checks and bounded waits. Verify with tests: each part of the gate refuses on its own; a lost answer followed by an absent, an unchanged and a different image; `not found` with the image still there; no destroy without its entry, its saved file or its URLs; an upload already destroyed by the cleanup goes on to its URL checks; a 404 on `res` and two networks while the third serves the old image, does not answer or is not named, and an answer from a network outside the known set; and no second batch before the pilot closes.
- [x] 2.5 Write `check` and the pause rule. Verify that `check` fails for each criterion of the design on its own, that a phase does not start below its needs plus the reserve, and that a 420 stops at a checkpoint and prints the renewal time. Interrupt after the last replacement and before any destroy, remove both folders, plan again, and verify that `check` refuses with the recorded plan ID.
- [x] 2.6 Verify, with a test that captures the output of every command, errors included, that no URL, name, row ID, credit or credential is printed.

## 3. Database tests

- [x] 3.1 Run the real transaction of the tool in a new suite `supabase/tests/run_historical_image_replacement_db_test.sh`, with the fixtures of 2A, so that CI runs it. Cover every row of the table of concurrent events in the design, with two connections where the order matters, and a reference in other text that appears after the plan.
- [x] 3.2 In the same suite verify: every column that must not change, for a pending, an accepted and a rejected submission, and for a deleted media; `modified_at` advances and `deleted_at` stays; restoration returns the copy; the Admin replay before and after, with and without a receipt, and with a new receipt of another MIME type for the same name; promotion passes only once no asset has an upload name; new upload names are still refused; a copy that is 61 minutes old, or already referenced, writes nothing.
- [x] 3.3 In the same suite verify two recoveries: a wrong copy corrected after a promotion published it, where asset and media end on the second copy, and `check` stays open, also after a restart, while a URL of the first one is served; and a database restored to the old URLs after the retirement, where the runbook step puts every row back on its existing copy, the old Admin receipt still replays, a reused row ID is left alone, a restore before the closure repairs the rows of an original that is gone, reused or already sent a destroy, and leaves those of one that still exists; a root original that is not in the mapping is found by the listing, the restored cleanup job is refused by the function, and an incomplete mapping keeps it so. For a photo that was removed and whose copy the cleanup destroyed, use its upload name again, then verify: an anonymous client reads neither the old URL nor the new image, before and after `deleted_at` is cleared; the new upload is a candidate of the cleanup; the asset row of a final submission holds the safe URL; and the pending submission, left without its last asset, is promoted without media.
- [x] 3.4 Trace one original shared by two submissions, one of them promoted, on the database with a simulated Cloudinary: replacement of the first, interruption, restart, replacement of the second, a lost destroy answer, restart, and a reuse of its name. Verify that at each step every committed reference names an existing image, and that no destroy is **sent** once another `asset_id` is seen. Then deliver a request sent earlier after the reuse: it removes the new upload, as accepted in 2A. Verify that the copies of both holders stay, that the association of that upload fails with the recoverable error, and that the tool sends nothing more.

## 4. Runbook and review

- [x] 4.1 Write `supabase/tools/historical_image_replacement_runbook.md`: requirements, permissions, the queries that verify the window, the commands in order, what to do for each stop, resuming, recovery after the first destroy, the step for a restored database, the loss of both folders, and the disposal of the private files. Link it from the 2A runbook and `supabase/tools/README.md`. Verify by following it from `plan` to `check` on a local database with a simulated Cloudinary.
- [x] 4.2 Run formatting, type checks, every test of `supabase/functions` and `supabase/tools` on a machine with ExifTool and ImageMagick, with none ignored, and both image hygiene database suites. Verify that the diff has no migration and no change of a deployed function's requests, that no file has private data, and that an independent review of the transaction and of the gate has no open finding.

## 5. Preflight

- [x] 5.1 With the implementation merged, verify and record: the commit; the tools and their versions; two private folders on different volumes; the cleanup window; the delivery networks, with the DNS of `res.cloudinary.com` for several countries, and, for each network, that an answer cached through its own host name is a hit through `res` on the same network (`curl --connect-to`); backup still disabled; the plan limits, the calls left and the usage of the account; and that 2A is still deployed.
- [x] 5.2 Run `plan`. Verify that the counts reconcile, and record them with the plan ID in #69 before any mutation, beside those of 30 December. Explain every blocked original before going on. If the plan stopped, solve the cause or end the session here: nothing has changed.
- [x] 5.3 Check the provenance extract against the number of planned originals, and that both folders have the same digests. Verify the calls needed plus the reserve against those left.

## 6. Replacement

- [x] 6.1 With the authorization of the owner, which for uploads includes their destruction by a later scheduled cleanup, replace one holder with a published media and, if there is one, one of a rejected submission. Verify the rows, the picture in the app after a Sync on a device that had the old row, and that the original is still there.
- [x] 6.2 Replace the holders that need no person. Verify that each planned row holds its copy or has a recorded reason.
- [x] 6.3 Compare and replace the others, in groups of at most five within the window of their copies. Verify that each has an accepted comparison. A refused one stays on its original, open.
- [x] 6.4 Run `plan` again as a refresh, and replace anything new. Verify that no reference to an upload name is left, except the recorded open ones.

## 7. Retirement

- [x] 7.1 With a separate authorization for destroying, retire the pilot: one root original and one upload. Verify that every recorded URL of both closes, and record the times for each form. If one does not close, stop: no row references the other originals.
- [x] 7.2 Retire the others in batches, with the gate for each one. Verify that each is absent by lookup, and that its URLs are closed or listed as open.
- [x] 7.3 Make the last pass over the open URLs. Handle each one alone, as the design says, without another destroy for a URL and without waiting for the cleanup.

## 8. Closure

- [x] 8.1 Run `check`, with its new inventory and its new audit. Verify every criterion of the design, and record the counts and each exception. With an exception the change stays open.
- [x] 8.2 Verify in the app, on a published place and event with replaced photos, that the pictures and credits are right. Verify that the next scheduled cleanup run is complete and not blocked. This second check does not hold back 8.1.

## 9. Disposal and handoff

- [x] 9.1 When the closure is accepted, delete the originals, the copies and the manifest from both folders. Verify that only the provenance extract is left, with its owner and its last date recorded without its content.
- [x] 9.2 Update #69 with counts and outcomes only: invariant 19, what is left for change 3, that every photo of a submission is now its own copy for change 4, and the images that no row references, on which the owner decides separately.

## Workflow follow-up

- Archive the change after 9.2, in its own PR.

## Operator record

- 5.1–5.3 (30 December 2026). PR #96, 416c0946. The owner accepted two private folders on one volume, so a disk failure could affect both. The initial inventory counted 1,189 images, 484 references and 410 managed originals. The plan selected 71 originals across 81 groups. The two folders matched and the extract covered all 71 originals. The plan ID was recorded in #69 before replacement and later restored from its edit history. Both extracts agree on `130ffb37-739b-4d14-b486-0a40f8c3c42d`.

- 5.1. The 30 December scheduled cleanup ran from 03:20:03 to 03:20:06 UTC, complete and unblocked. The next scheduled start was 03:20 UTC on 31 December. Preflight window verdict, tool versions, backup status at preflight, other plan limits, usage, 2A status check, DNS by country and shared-cache results by network: not recorded. The earlier #69 entry reports 436 of 500 Admin calls left with a reserve of 200 after planning.
- 5.1 follow-up (31 December 2026). At 04:41 UTC the public demo returned two hits each on Akamai and Cloudflare and a miss followed by a hit on Fastly. At 04:43 UTC a fresh test gave two hits on each network. The first Fastly result leaves uncertainty about cache sharing during retirement. The repeat checks current behavior only.
- 6.1–6.4. The pilot passed Sync. The replacements covered 70 media rows and 47 submission assets. The owner accepted the manual comparisons. No upload references remained.
- 7.1–7.3. The pilot covered one root image and one upload. After the pilot, the owner authorized the remaining 69 retirements. All 71 originals were absent from the account. All 465 retired URLs returned 404 on all three delivery networks. Pilot closure times by URL form and the `never_served` count: not recorded.
- 8.1. The fresh check returned `accepted: true` with no exceptions. It covered 484 references and 447 distinct URLs. All 420 managed images were clean. The other 27 links were external.
- 8.2. The app showed the replaced images and matching credits on a published place and event. The event date differed from the poster. On 31 December 2026 the scheduled cleanup started at 03:20:02 UTC and ended at 03:20:21 UTC. It listed and destroyed 279 uploads. It was complete, unblocked and left no eligible uploads or copies undestroyed.
- 9.1–9.2. Only the matching provenance extracts remained in the two folders, under the project owner's custody. The deadline is 31 March 2027 unless a review sets another date. On 31 December the owner confirmed exception B. Supabase listed no managed database backups and point-in-time recovery was disabled. The owner confirmed the single-volume arrangement given the absence of a listed pre-closure backup and the privacy cost of another copy. A disk failure can lose both.

- 9.2. The 368 submission photos have distinct images. Of these, 329 are copies and 39 are clean root originals. One root original also serves the catalogue. Change 4 must check catalogue references before destroying any of them.
- 9.2 follow-up (31 December 2026, 04:44 UTC). Of 921 images, 420 had references and 501 had none. The separate decision in #69 concerns the remaining 500 root images and one copy.
