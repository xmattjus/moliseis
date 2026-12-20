# Proposal

## Why

Images uploaded from the app stay in Cloudinary forever when no row references them. Nothing guarantees that published images are free of personal metadata such as EXIF GPS. This is change 2 of meta issue #69 (invariants 18 and 19). It must be active before change 4 (account deletion) is released.

## What Changes

- A daily job, authorized by a dedicated cron secret, destroys app-uploaded Cloudinary images (`content_submissions/<sha256>`) that no row references and that were uploaded more than 48 hours ago. It invalidates the CDN copy. A dry-run mode reports the same results without destroying anything.
- References are counted by canonical identity, the Cloudinary `public_id` taken from the URL, not by literal URL equality. All rows in `submissions_assets` and in `media` count, including soft-deleted media and assets of rejected submissions.
- A small persistent coordination table records each image being destroyed. A destruction is reserved under a per-`public_id` database lock and destroys with CDN invalidation. A destroy authorized for one incarnation never reaches a later upload with the same `public_id`: it runs by `public_id` (Cloudinary refused `asset_id` with invalidation) under an exclusive claim, and any destroy whose answer was not recorded quarantines the image, which is then never referenced again. Safety does not depend on when Cloudinary finishes a request. Every transition is fenced by a generation number, so a stale reservation, confirmation or verification cannot change newer state. Uncertain outcomes are reconciled.
- `add_submission_assets`, the one insertion point shared by Public submit and Admin association, refuses an image that is being destroyed or was destroyed. It accepts the image again only after the current Cloudinary object has been verified as a new upload, against the generation the verification observed. Replay of an already committed submission or association still returns its original outcome first.
- `prepare-cloudinary-upload` no longer returns a duplicate for an image that is being destroyed or was destroyed. It authorizes a new upload instead. It never signs after a failed lookup.
- `submit-content` and `admin-content-submissions` return a new recoverable error, `ASSET_UNAVAILABLE` (409), when an image is refused for this reason. If the verification lookup itself failed, they return the retryable `ASSET_VERIFICATION_UNAVAILABLE` (503). Installed Public apps already treat both as unconfirmed: they keep the form and upload again on retry.
- The Admin editor invalidates only the unusable upload receipt for that image, uploads the image again once, and stops recoverably if the server refuses it again.
- Personal metadata is stripped from the stored original by a server-side incoming transformation, set in the content preset and in the signed contract, and in the import upload (`fl_force_strip,f_webp`, chosen by the empirical check: `fl_force_strip` alone keeps PNG text chunks). Stored originals become WebP.
- A read-only audit tool classifies the personal metadata of every referenced image, and a documented procedure lets an Admin fix the historical Cloudinary ones by hand. Images hotlinked from third-party hosts are out of scope. Running that procedure is outside this change: it is a prerequisite of change 4. On 2026-12-19 the audit found personal metadata in 26 of 116 `media` URLs and 8 of 315 `submissions_assets` URLs.
- Initial operator checks gate the rest of the change. They cover whether Cloudinary backup is enabled and whether it holds copies, and the behavior of metadata stripping, destruction and CDN invalidation on the real account. Stripping and destruction passed on 2026-12-19.

## Capabilities

### New Capabilities

- `submission-image-retention`: lifecycle of app-uploaded Cloudinary images without references. Covers reference identity, the grace period, safe destruction coordinated with new associations, reconciliation, dry run and operational reporting.
- `published-image-metadata`: new uploads are stored without personal metadata, and historical images can be audited and fixed by hand.

### Modified Capabilities

- `submission-image-upload`: preparation does not reuse an image that is being destroyed or was destroyed, uploads strip personal metadata, and association can fail with a recoverable `ASSET_UNAVAILABLE` that leads to a new upload.
- `admin-submission-save-idempotency`: a staged receipt refused as unavailable is invalidated and uploaded again, without repeating confirmed work. Exact replay of a committed association still wins. A failed verification keeps the receipt.
- `content-submission-server-idempotency`: replay of a committed Public submission is resolved before any image availability check, even when the verification lookup fails.

## Impact

- Database: one migration with the coordination table, the shared `public_id` extraction, the lock and checks in `add_submission_assets`, and RPCs to reserve, confirm and reconcile destructions. A review of every other writer of `submissions_assets` and `media`. Database tests on real PostgreSQL for concurrency.
- Edge Functions: a new cleanup function; `_shared/cloudinary.ts` (resource listing, destroy by `public_id` with invalidation, stripping transformation); `prepare-cloudinary-upload`; `submit-content` and `admin-content-submissions` for the new error and the verification of re-uploads.
- Flutter: `AdminSubmissionEditorViewModel` for receipt invalidation and one re-upload. Public needs no code change, only a test of the retry path.
- Operations: Cloudinary checks as a gate, the preset flag, the documented manual procedure for historical images, a dry run, an operator-managed cron with its own secret verified in production, and a manual status check in the runbook.
- Contracts with later changes: change 3 decides when withdrawn references disappear and whether residual uses are legitimate. Change 4 triggers destruction through this mechanism within the deletion request deadline. This change only provides the safe mechanism.
