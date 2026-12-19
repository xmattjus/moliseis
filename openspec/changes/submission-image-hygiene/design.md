# Design

## Context

See proposal.md for motivation. The current state that shapes the approach:

- App uploads use a content-addressed `public_id`, `content_submissions/<sha256>`, with `overwrite=false`. `prepare-cloudinary-upload` returns an existing object as a duplicate, so one object can serve several submissions, from different guests or from Admin.
- References are only URL text, in `submissions_assets.url` and `media.url`. Promotion copies submission URLs into `media` in the same transaction, while the submission asset row stays.
- Public submit (`submit_content`) and Admin association (`add_admin_submission_asset_once`) both insert through `add_submission_assets`. Both resolve replay before calling it.
- The Public ViewModel prepares and uploads every image again on each attempt. Installed apps treat any error other than 400, 401, 405 and 429 as unconfirmed and keep the form.
- The Admin editor keeps a persisted upload receipt after a failed association and reuses it on the next Save. Today it has no way to discard it.
- Upload preparation signs only `w_*,h_*,c_limit` (omitted when both limits are null), plus the preset. External event import uploads by URL without a preset or transformation.
- Installed clients already accept an optional `transformation` field in the signed contract.
- `destroyCloudinaryImage` destroys by `public_id`, without CDN invalidation. Cron jobs are managed by the operator, not by migrations.

## Goals / Non-Goals

**Goals:**

- No committed row ever references an object destroyed by the cleanup, whatever the timing.
- Ordinary operation never needs a manual step after the cron is enabled.

**Non-Goals:**

- A registry of every upload, reference counting, a job queue or an upload proxy.
- Deciding whether a remaining reference is a legitimate use (change 3), or the deadline of a deletion request (change 4).
- Removing references of rejected submissions (change 5).

## Decisions

### Canonical identity in SQL

A single immutable SQL function extracts `content_submissions/<64 hex>` from a Cloudinary delivery URL, ignoring version, transformations and extension. It returns null for any other URL. Expression indexes on both tables keep the reference check cheap. The cloud name is not checked: a foreign URL with the same path could only protect an image, never destroy one.

Alternative: literal URL comparison. Rejected, because URLs of the same object can differ (F-03 of the review).

### Coordination table and lock

A table, `private.image_destructions`, holds one row per `public_id`: the Cloudinary `asset_id` examined, a state (`pending` or `destroyed`), timestamps and an attempt count. Only `service_role` can reach it.

- **Reservation.** An RPC takes `pg_advisory_xact_lock` on a hash of the `public_id`, counts references in both tables and, if there are none, upserts a `pending` row with the listed `asset_id`. Then it commits. The lock is never held during a Cloudinary call.
- **Association.** `add_submission_assets`, after its existing parent lock, takes the same advisory locks on the distinct `public_id`s of the batch, in sorted order. A `pending` row refuses the batch with outcome `asset_unavailable`. A `destroyed` row refuses it too, unless the asset carries a `verified_asset_id` that differs from the destroyed one. In that case the row is deleted and the insert proceeds.
- **Deadlocks.** The cleanup holds one image lock at a time and no row locks. Associations take the parent lock and then sorted image locks. So there is no lock cycle.
- **Lifetime.** `destroyed` rows are kept until a verified re-upload deletes them. They are tiny, and they guard persisted Admin receipts that may come back at any time.

Alternative: a lock held during the HTTP call. Rejected, because an Edge Function cannot keep a transaction open across a Cloudinary request, and a crash would lose the guarantee (F-02 of the review).

Alternative: a tombstone comparing the URL version with the destruction time. Rejected, because the version in a URL proves nothing (F-03 of the review).

### Replay stays first

`submit_content` and `add_admin_submission_asset_once` already resolve replay before `add_submission_assets`. `submit_content` changes so that the `asset_unavailable` outcome rolls back the whole transaction (no submission, assets or quota) and is returned instead of being raised as an exception. The Edge Functions never refuse an image before the RPC, so replay cannot be turned into an error.

### Verifying a re-upload

Before calling the RPC, `submit-content` and `admin-content-submissions` read the `destroyed` rows for the request's `public_id`s. Only for those, they look up the current Cloudinary object and pass its `asset_id` as `verified_asset_id`. A missing object passes nothing, and the RPC refuses. This lookup is rare and costs an Admin API call only after a destruction. A row that turns `pending` or `destroyed` after the read is still caught by the RPC under the lock.

`prepare-cloudinary-upload` skips the duplicate response when any row exists for the `public_id` and authorizes an upload instead. If the row is still `pending` and the object still exists, Cloudinary keeps the existing object (`overwrite=false`), and the later association is refused as unavailable. This lasts only until the next reconciliation.

### Server response

Both functions map `asset_unavailable` to HTTP 409 with code `ASSET_UNAVAILABLE`. Installed Public apps classify it as unconfirmed, keep the form and `client_submission_id`, and upload again on retry. The Admin client maps the code to the new recovery.

### Admin recovery

On `ASSET_UNAVAILABLE` from staged association, the ViewModel clears that asset's persisted progress, keeping the file and the session. Then it runs the existing upload and association step again, once per asset per Save. A second refusal ends the Save in the `partialFailure` phase, so the Admin can retry later. This needs one new session operation to clear an asset's progress. The reuse of other confirmed receipts and associations is unchanged.

### The cleanup function

A new Edge Function, `cleanup-submission-images`, is invoked daily by an operator-managed cron. A `dry_run` flag reads but never writes. Each run does three things:

1. **Reconcile.** For each `pending` row, it looks up the object by `public_id`. If the object is missing, or its `asset_id` differs, the row becomes `destroyed`. If the same object is still there, the run destroys it again.
2. **Scan.** It lists `image/upload` resources with prefix `content_submissions/`, page by page, and keeps those created more than 48 hours ago.
3. **Destroy.** For each kept resource it calls the reservation RPC. For each reserved image it destroys by `asset_id` with `invalidate=true`. An image becomes `destroyed` only when Cloudinary confirms its absence (`deleted` or `not_found` for that `asset_id`). Any other outcome stays `pending` for the next run.

Destroying by `asset_id` makes overlapping runs and stale retries harmless: they can only hit the examined object. So no run-level lease is needed.

A one-row status table records the last run, the last complete scan, the counts (examined, kept, destroyed, failed, pending) and consecutive failures. A run that stops on its time budget or on a rate limit does not set `last_complete_scan`. The next run starts from the first page; images destroyed before have disappeared, so the scan advances. Each run logs a single summary line with counts only. After three consecutive failed runs, the function logs an error event, which the operator watches in the Supabase function logs.

Alternative: a persisted scan cursor. Deferred until the dry run shows that one run cannot scan everything.

### Metadata stripping

Upload preparation always signs a transformation containing the metadata-stripping flag (candidate `fl_force_strip`), added to the size limit when one is present. The flag is chosen by the empirical check of task 1. That check also confirms that a signed `transformation` combines with the preset's own incoming transformation and keeps EXIF orientation. `uploadRemoteImage`, used by import, signs the same flag.

### Historical sanitization

A privileged operator tool lists every `public_id` referenced in `submissions_assets` or `media`, plus every image used by import. It downloads each original, inspects it with ExifTool and, for each one with personal metadata, overwrites the object in place (`overwrite=true`, stripping transformation, `invalidate=true`). The `public_id` is kept, so future duplicate lookups return the clean object.

- `submissions_assets.url` is left unchanged. The URL still resolves to the current object, and changing it would break exact replay of persisted Admin receipts.
- `media` rows are updated to the new version, and to new dimensions if orientation changed. This bumps `modified_at`, so devices fetch the clean image through Sync.

Alternative: upload the clean copy under a new `public_id` and rewrite every reference. Rejected, because it breaks content addressing and receipt replay.

### Contract with changes 3 and 4

This change only destroys images without references. Change 3 removes or withdraws references, and decides what counts as a legitimate residual use. Change 4 meets the deletion request deadline. It may call the same reservation and destruction path for specific images without waiting for the grace period, and it must reach the next run before its deadline.

## Risks / Trade-offs

- [The empirical check shows that `fl_force_strip` does not strip every format, or breaks orientation] → The transformation is chosen in task 1, before any code depends on it. If no flag works, the fallback is an explicit format re-encode, decided then.
- [Cloudinary backup keeps destroyed or overwritten copies] → Task 1 records the configuration and any retained copies with their expiry, before any destructive run. Disabling backup does not remove earlier copies, so these are recorded, not assumed absent.
- [Admin API rate limit (500/h on the Free plan)] → Listing uses 500 results a page, and destruction batches `asset_id`s. The dry run measures the real volume before destruction is enabled.
- [A `pending` row blocks a re-upload for up to a day] → It only affects an image that was orphaned and older than 48 hours. Reconciliation clears it on the next run, and the refusal is recoverable.
- [A writer of `submissions_assets` or `media` outside `add_submission_assets` creates a reference without the lock] → Task 2 audits every writer. Copies within the same transaction as an existing reference are safe, and any other writer takes the lock.
- [The cron is not configured or stops] → The status table and the error event after consecutive failures make this visible. Release requires one observed production run.

## Migration Plan

1. Run the verification scripts on the real account with synthetic images: stripping, orientation, destroy by `asset_id`, CDN invalidation and backup configuration. Record the results.
2. Deploy the migration and the updated Edge Functions (preparation with the stripping transformation, refusal and verification in submit and Admin). The coordination table starts empty, so behavior is unchanged until the first reservation.
3. Run the historical metadata audit and sanitization. Record the counts in the PR.
4. Deploy `cleanup-submission-images` and run it in dry-run mode. Review the counts.
5. Enable destruction and configure the daily cron. Observe one complete production run.

Rollback: unschedule the cron. Pending rows can be reconciled by hand or left in place: they only refuse reuse of images that were already orphaned. The migration is forward-only.
