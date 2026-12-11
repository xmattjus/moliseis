# Proposal

## Why

App uploads are stored on Cloudinary as `content_submissions/<sha256>` and shared across accounts by deduplication. When an account is deleted, or staff removes a photo, its images can stay online indefinitely. Personal data in photos must be erased within declared deadlines, without breaking images other suggestions or published entries still use.

## What Changes

- One weekly job, started by a GitHub Actions schedule, destroys `content_submissions/` images that no `media` or `submissions_assets` row references and whose Cloudinary upload is more than 7 days old. With one skipped run, the first attempt still comes within 21 days of upload, or 14 days after the last reference's removal for older images, leaving 9 days for recovery.
- A per-image lock shared with every asset writer and a tombstone written before the destroy make sure no stored row points to a destroyed upload. The reference check reads both tables from one snapshot. Destroys target the selected instance by `asset_id`, with CDN invalidation.
- Upload preparation refuses an image whose destruction is unconfirmed with a retryable error. Refused public submits and Admin saves keep the draft and retry; a newer deduplicated upload can be reused.
- Each run records a summary outcome. A Sentry cron monitor alerts the owner within 24 hours of a missed, failed or overrunning run, and a manual recovery run follows.
- The job also completes pending Auth deletions through the command of `delete-guest-account-data`; a failure makes the run incomplete.
- Destruction starts in report-only mode and is enabled only after a Cloudinary feasibility gate, proven alerts and the Admin retry in the operators' build.

## Capabilities

### New Capabilities

- `orphan-image-cleanup`: reference-safe destruction of unreferenced app uploads within declared deadlines, with run monitoring.

### Modified Capabilities

- `admin-submission-save-idempotency`: a new staged association refuses an image retired by cleanup.
- `admin-local-asset-staging`: a receipt refused as retired is invalidated and Save retries, also while destruction is unconfirmed.
- `content-submission-server-idempotency`: atomic submission persistence refuses retired images.

## Impact

- Supabase: a migration adding tombstones, the per-image lock in `add_submission_assets`, the marking operation and the run record; tombstone checks in `prepare-cloudinary-upload`; an `asset_id` destroy helper; the `supabase/tools` cleanup job.
- GitHub Actions: a scheduled workflow with Cloudinary, Supabase and Sentry secrets.
- Sentry: a cron monitor and a separate environment for report-only runs.
- Flutter: the Admin staged-asset retry path.
- Website: the orphan removal rule in the Privacy Policy, published once destruction is enabled.
