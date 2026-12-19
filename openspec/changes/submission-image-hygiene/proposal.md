# Proposal

## Why

Images uploaded from the app stay in Cloudinary forever when no row references them. Nothing guarantees that published images are free of personal metadata such as EXIF GPS. This is change 2 of meta issue #69 (invariants 18 and 19). It must be active before change 4 (account deletion) is released.

## What Changes

- A daily job destroys app-uploaded Cloudinary images (`content_submissions/<sha256>`) that no row references and that were uploaded more than 48 hours ago. It invalidates the CDN copy. A dry-run mode reports the same results without destroying anything.
- References are counted by canonical identity, the Cloudinary `public_id` taken from the URL, not by literal URL equality. All rows in `submissions_assets` and in `media` count, including soft-deleted media and assets of rejected submissions.
- A small persistent coordination table records each image being destroyed. A destruction is reserved under a per-`public_id` database lock, targets the exact Cloudinary `asset_id` that was examined, and is reconciled when its outcome is uncertain.
- `add_submission_assets`, the one insertion point shared by Public submit and Admin association, refuses an image that is being destroyed or was destroyed. It accepts the image again only after the current Cloudinary object has been verified as a new upload. Replay of an already committed submission or association still returns its original outcome first.
- `prepare-cloudinary-upload` no longer returns a duplicate for an image that is being destroyed or was destroyed. It authorizes a new upload instead.
- `submit-content` and `admin-content-submissions` return a new recoverable error, `ASSET_UNAVAILABLE`, when an image is refused for this reason. Installed Public apps already treat an unknown error as unconfirmed: they keep the form and upload again on retry.
- The Admin editor invalidates only the unusable upload receipt for that image, uploads the image again once, and stops recoverably if the server refuses it again.
- Upload preparation adds a server-side incoming transformation that strips personal metadata from the stored original (candidate: `fl_force_strip`, decided by an empirical check). Historical app-uploaded images that can still be published, and the images of external event imports, are checked. Those that expose personal metadata are reprocessed, and every reference to them is updated.
- Initial operator checks: whether Cloudinary backup is enabled, and whether it holds historical copies; and the behavior of metadata stripping, `asset_id` destruction and CDN invalidation on the real account.

## Capabilities

### New Capabilities

- `submission-image-retention`: lifecycle of app-uploaded Cloudinary images without references. Covers reference identity, the grace period, safe destruction coordinated with new associations, reconciliation, dry run and operational reporting.
- `published-image-metadata`: published images and their publicly reachable originals expose no personal metadata, including historical images and images published after this change.

### Modified Capabilities

- `submission-image-upload`: preparation does not reuse an image that is being destroyed or was destroyed, uploads strip personal metadata, and association can fail with a recoverable `ASSET_UNAVAILABLE` that leads to a new upload.
- `admin-submission-save-idempotency`: a staged receipt refused as unavailable is invalidated and uploaded again, without repeating confirmed work. Exact replay of a committed association still wins.
- `content-submission-server-idempotency`: replay of a committed Public submission is resolved before any image availability check.

## Impact

- Database: one migration with the coordination table, the shared `public_id` extraction, the lock and checks in `add_submission_assets`, and RPCs to reserve, confirm and reconcile destructions. A review of every other writer of `submissions_assets` and `media`. Database tests on real PostgreSQL for concurrency.
- Edge Functions: a new cleanup function; `_shared/cloudinary.ts` (resource listing, destroy by `asset_id` with invalidation, stripping transformation); `prepare-cloudinary-upload`; `submit-content` and `admin-content-submissions` for the new error and the verification of re-uploads.
- Flutter: `AdminSubmissionEditorViewModel` for receipt invalidation and one re-upload. Public needs no code change, only a test of the retry path.
- Operations: Cloudinary preset and backup checks, a dry run, a historical metadata audit and reprocessing, and an operator-managed cron verified in production.
- Contracts with later changes: change 3 decides when withdrawn references disappear and whether residual uses are legitimate. Change 4 triggers destruction through this mechanism within the deletion request deadline. This change only provides the safe mechanism.
