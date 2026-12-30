# Proposal

## Why

Images uploaded from the app stay in Cloudinary forever when no row references them. Nothing guarantees that published images are free of personal metadata such as EXIF GPS. This is change 2 of meta issue #69 (invariants 18 and 19). It must be active before change 4 (account deletion) is released.

Today rows reference the uploaded object itself. Its name, `content_submissions/<sha256 of the bytes>`, is shared by every upload of the same bytes and recreated by any later upload of them. Cloudinary destroys only by name. So a safe cleanup of shared names needs a distributed protocol between the database and Cloudinary. An earlier draft of this change built that protocol, and every review found new races in it (see `architecture-comparison.md`). This change removes the cause instead.

## What Changes

- **Uploads become staging.** The upload contract of installed apps does not change, but an object under `content_submissions/` is now only a staging upload. No new row references it.
- **Server-owned copies.** When `submit-content` or `admin-content-submissions` (staged Save and addition to a saved submission) associates an image, the server copies it by URL into a unique, never-reused name (`submissions/<uuid>`) and strips personal metadata during the copy. The row stores the copy's URL and dimensions. A copy can receive its first reference only within one hour of its creation, enforced in the database. Replay is resolved before copying. Once the cleanup has destroyed anything, the boundary is permanent: rollback is forward-only and never reopens references to upload names.
- **Recoverable refusal.** If the staging object no longer exists, the association is refused with the recoverable `ASSET_UNAVAILABLE` (409), and the image is uploaded again. If the copy fails for another reason, the refusal is the retryable `ASSET_COPY_UNAVAILABLE` (503). Installed Public apps already treat both as unconfirmed: they keep the form and upload again on retry.
- **Promotion block.** Promotion refuses a submission that still holds an upload name, uploaded before stripping existed, with `asset_not_sanitized`, until the historical-images change replaces it or an Admin re-adds the photo. Images imported before the rollout are covered by an audit of the pending submissions at release.
- **Admin acknowledgement.** The Admin editor accepts the server copy as the acknowledged association, instead of requiring the receipt's URL back. Replay of a staged association is keyed by the image's upload identity, so a re-upload of the same file returns the same copy. An unavailable receipt is discarded and its image is uploaded again, once per Save.
- **Daily cleanup.** A daily job, authorized by a dedicated cron secret, reads both names in full at each run and destroys, with CDN invalidation:
  - staging objects without references, uploaded more than 48 hours ago;
  - copies without references, created more than 24 hours ago.

  The job needs no coordination with associations. New references never point at staging names, and a copy that is unreferenced after the one-hour window can never be referenced again. A dry-run mode reports the same results without destroying anything.
- **References by canonical identity.** References are counted by the canonical identity taken from the URL, not by literal URL equality, in every row of `submissions_assets` and `media`, including soft-deleted media and assets of rejected submissions.
- **Stripping.** Personal metadata is removed with `fl_force_strip.awebp,f_webp`, chosen by the empirical check (`fl_force_strip` alone keeps PNG text chunks, and without `awebp` an animated GIF keeps everything), in three places:
  - the server copy, which is the guarantee for every new reference, and adds an explicit quality so that it is always stored as WebP;
  - the content preset and the signed upload contract, with the same transformation, so staging objects are stripped too. An upload is never taken for sanitized: only its copy is referenced;
  - the import upload, whose image is referenced only if Cloudinary answers that it stored a JPEG or a WebP. Any other is destroyed and not associated.
- **Repair batch.** A local, resumable tool replaces the photos of pending submissions that do not pass that audit, through the deployed Admin and upload functions. It is a dry run unless its execution is requested for a named project, and a person compares every copy with its saved original.
- **Recoverable imports.** The name of an import image is recorded before its upload. A refused image whose destroy failed, or one whose outcome was lost, is found and destroyed by a later run of the importer, unless a row references it. The report of a run counts its batch only: the recovery is complete when the run of the cron itself is verified and the database holds no open image.
- **Limit on failed copies.** Copies of submissions that are not created are limited per user and for everybody together, so failed copies alone cannot use up the Admin API allowance that the cleanup needs. The lookups of `prepare-cloudinary-upload` use the same allowance and stay without a limit: the owner accepted that risk, and a shared limit is a separate change, tracked in #91, that this release does not wait for (Open Questions in the design).
- **Verifiable runs.** Each cleanup run is read through its own request, and runs of the cron are told apart from those sent by hand. A complete scan is never taken for a proved destruction, nor for its authorization: a destructive run sent with a sample destroys nothing unless the sample is a candidate of its own complete scan. Whether each prefix could double is estimated from its own pages and times.
- **Audit tool.** A read-only audit tool classifies the personal metadata of referenced images. Fixing historical references, which still point at staging names or at older objects, is change 2B, recorded in #69 as a prerequisite of change 4; this change is 2A. Images hotlinked from third-party hosts are out of scope, as recorded in #69: the tool counts them apart and never as clean.
- **Operator gate.** Operator checks on the real account gate the rest of the change: stripping, destruction with CDN invalidation, backup, copy latency, the exact copy step and the delivered URL forms after a destroy all passed between 2026-12-19 and 2026-12-23, with images that could not show the two cases corrected on 2026-12-27 (task 1.8). The content preset aligned with that correction was then checked in production (task 1.9). The measurement scripts are not part of the change; they stay in the history of its PR.

## Capabilities

### New Capabilities

- `submission-image-retention`: lifecycle of app-uploaded Cloudinary images. Covers staging and copy names, the one-hour copy window, reference identity, the two grace periods, dry run and operational reporting.
- `published-image-metadata`: every new reference points at a copy stored without personal metadata, and referenced images can be audited.

### Modified Capabilities

- `submission-image-upload`: association copies staged images server-side, uploads strip personal metadata, and association can fail with the recoverable `ASSET_UNAVAILABLE` or the retryable `ASSET_COPY_UNAVAILABLE`.
- `admin-submission-save-idempotency`: staged association replay is identified by the staged receipt and returns the server copy. An unavailable receipt is uploaded again once.
- `content-submission-server-idempotency`: replay of a committed Public submission, and an exhausted quota, are resolved before any copy.
- `external-event-provenance-moderation`: the rule that an import with an uncertain association is not destroyed applies to the run that uploaded it. A later run recovers it, and an upload refused for its stored format is destroyed, as `published-image-metadata` defines.

## Impact

- **Database:** three migrations.
  - The first adds the canonical identity function with expression indexes, the source receipt of Admin associations, the copy-window check, the promotion block, read-only replay lookups, the reference RPC and the cleanup run table.
  - The second, after the Edge Functions are deployed, makes `add_submission_assets` refuse new references to staging names.
  - The third adds the record of import images, the reservations of copies, the mode of a cleanup run and whether it was blocked. It is compatible with the functions already deployed.
  - A review of every other writer of `submissions_assets` and `media`, and database tests.
- **Edge Functions:**
  - `_shared/cloudinary.ts`: copy by URL, resource listing, destroy with invalidation, stripping transformation;
  - `submit-content` and `admin-content-submissions`: replay first, then copy;
  - the signed contract in `prepare-cloudinary-upload`;
  - the import upload and the check of its stored format;
  - a new cleanup function.
- **Flutter:** the Admin repository and `AdminSubmissionEditorViewModel` accept the server copy and keep it in the open editor session, re-upload an unavailable receipt once, and report the new errors of `addAsset` and promotion. Public needs no code change, only a test of the retry path. The in-app Admin has no users (#69), so it ships together with the server.
- **Operations:**
  - the Cloudinary checks, passed;
  - the hourly allowance of the Admin API, 500 calls as read by the operator on 2026-12-29 (task 5.4);
  - the transformation and formats of the preset;
  - a dry run;
  - an operator-managed cron with its own secret;
  - a manual status check in the runbook.
- **Contracts with later changes:**
  - change 3 decides when withdrawn references disappear and whether residual uses are legitimate;
  - change 4 removes an account's references and lets the cleanup, or a direct destroy of its unreferenced copies, remove the objects within the deletion deadline; it must prove that grace periods never extend that deadline and that late uploads with old signatures are covered;
  - change 2B replaces old references through the same copy step and lifts the promotion block.
