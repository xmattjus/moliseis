# Design

## Context

See proposal.md for motivation. The current state that shapes the approach:

- App uploads use a content-addressed `public_id`, `content_submissions/<sha256>`, with `overwrite=false`. `prepare-cloudinary-upload` returns an existing object as a duplicate, so one object can serve several submissions, from different guests or from Admin.
- References are only URL text, in `submissions_assets.url` and `media.url`. Promotion copies submission URLs into `media` in the same transaction, while the submission asset row stays.
- Public submit (`submit_content`) and Admin association (`add_admin_submission_asset_once`) both insert through `add_submission_assets`. Both resolve replay before calling it.
- The Public ViewModel prepares and uploads every image again on each attempt. Installed apps treat any error other than 400, 401, 405 and 429 as unconfirmed and keep the form.
- The Admin editor keeps a persisted upload receipt after a failed association and reuses it on the next Save. Exact replay identifies a receipt by URL, dimensions, MIME and duration. Today the editor has no way to discard a receipt.
- Upload preparation signs only `w_*,h_*,c_limit` (omitted when both limits are null), plus the preset. A Cloudinary upload signature stays usable for one hour. External event import uploads by URL without a preset or transformation.
- Installed clients already accept an optional `transformation` field in the signed contract.
- `destroyCloudinaryImage` destroys by `public_id`, without CDN invalidation. `import-external-events` authorizes its cron caller with a dedicated secret header checked by `safeEqual`. Cron jobs are managed by the operator, not by migrations.

## Goals / Non-Goals

**Goals:**

- No committed row ever references an object destroyed by the cleanup, whatever the timing or the order in which workers finish.
- A result obtained outside PostgreSQL (a listing, a lookup, a destruction) can only change the coordination state that authorized it.
- Ordinary operation needs no manual step after the cron is enabled, except the periodic check of the cleanup status.

**Non-Goals:**

- A registry of every upload, reference counting, a job queue or an upload proxy.
- Deciding whether a remaining reference is a legitimate use (change 3), or the deadline of a deletion request (change 4).
- Removing references of rejected submissions (change 5).
- Automatic alerting. The operator checks the status manually (decided by the owner).

## Decisions

### Canonical identity in SQL

A single immutable SQL function extracts `content_submissions/<64 hex>` from any `https://res.cloudinary.com/...` delivery URL, ignoring cloud name, version, transformations and extension. It returns null for every URL whose path does not match. Expression indexes on both tables keep the reference check cheap. The cloud name is deliberately not checked: a URL from another account with the same path can only protect an image, never cause its destruction.

Alternative: literal URL comparison. Rejected, because URLs of the same object can differ.

### Coordination table with fenced transitions

A table, `private.image_destructions`, holds at most one row per `public_id`, with these columns:

- `generation`: a bigint taken from a sequence and changed by every new reservation;
- `asset_id`: the Cloudinary object examined;
- `state`: `pending`, `destroyed`, or `rewritten` (the object was overwritten by the historical rewrite, so receipts issued before it are stale);
- timestamps and an attempt count.

Only `service_role` can reach it. Every function below takes `pg_advisory_xact_lock` on a hash of the `public_id` first. The lock is never held during a Cloudinary call.

| Transition | Allowed only when | Effect |
|---|---|---|
| reserve(public_id, asset_id) | no reference exists, and the row is absent, `destroyed` or `rewritten` | row becomes `pending` with a new generation |
| confirm(public_id, generation, asset_id) | the row is `pending` with that generation and `asset_id` | row becomes `destroyed`, same generation |
| mark_rewritten(public_id, asset_id) | the row is absent, `destroyed` or `rewritten` | row becomes `rewritten` with a new generation |
| reopen in an association (public_id, generation, verified_asset_id) | the row is `destroyed` with that generation and `verified_asset_id` differs from the row's `asset_id`, or the row is `rewritten` with that generation; in both cases the receipt matched the current object (see the preflight) | row is deleted, the insert proceeds |

Any other call is a no-op that reports `stale`. In particular:

- a reservation never replaces a `pending` row, even for another object;
- a confirmation from an older reservation never changes a newer one;
- a verification made before the current generation never reopens the image;
- marking a rewrite never touches a pending destruction.

A worker with an old observation of object A therefore cannot overwrite `pending(B)`, and a resumed association that verified B cannot pass a later `destroyed(C)`.

`destroyed` rows are kept until a verified re-upload deletes them. They are tiny, and they guard persisted Admin receipts that may come back at any time.

Alternative: a run-level lease for the cron. Not needed: fencing each transition per image is enough, and it also covers change 4 destroying images without the grace period.

Alternative: a lock held during the HTTP call. Rejected, because an Edge Function cannot keep a transaction open across a Cloudinary request.

### Association path

`add_submission_assets`, after its existing parent lock, takes the image locks of the batch's distinct `public_id`s in sorted order. For each image:

- **no row:** the insert proceeds;
- **`pending` row:** the batch is refused with outcome `asset_unavailable`;
- **`destroyed` or `rewritten` row:** the batch is refused with `asset_unavailable`, unless the asset carries a `verified_asset_id` and a `verified_generation` that satisfy the reopen transition.

The cleanup holds one image lock at a time and no row locks. Associations take the parent lock, then sorted image locks. So there is no lock cycle.

### Replay stays first

`submit_content` and `add_admin_submission_asset_once` already resolve replay before `add_submission_assets`. `submit_content` changes so that the `asset_unavailable` outcome rolls back the whole transaction (no submission, assets or quota) and is returned instead of being raised as an exception. Neither Edge Function ever refuses an image before calling the RPC, so replay is always resolved, whatever happened in the preflight.

### Preflight verification of a re-upload

Before calling the RPC, `submit-content` and `admin-content-submissions` read the rows for the request's `public_id`s. Only for `destroyed` and `rewritten` rows, they record the generation and then look up the current Cloudinary object. The lookup ends in one of three ways:

- **an object exists and the receipt matches it:** the receipt's URL equals the object's `secure_url`, and its width and height (and MIME type, when known) equal the object's. They pass the object's `asset_id` with the recorded generation. A receipt that does not match, such as one from an earlier object or an earlier version, gets nothing, and the RPC refuses it as `asset_unavailable`. The existing recovery then applies: Public prepares again, Admin uploads that image again;
- **an authoritative 404:** they pass nothing, and the RPC refuses a new association as `asset_unavailable`;
- **timeout, rate limit, authentication error or unreadable response:** they pass nothing and call the RPC anyway, so that replay resolves. If the RPC then refuses a new association as `asset_unavailable`, the function answers HTTP 503 `ASSET_VERIFICATION_UNAVAILABLE` instead of 409. That is retryable, and it does not make the Admin discard its receipt.

`prepare-cloudinary-upload` skips the duplicate response when any row exists for the `public_id` and authorizes an upload instead. If the row is still `pending` and the object still exists, Cloudinary keeps the existing object (`overwrite=false`), and the later association is refused as unavailable. This lasts only until the next reconciliation.

### Server responses

Both functions map `asset_unavailable` to HTTP 409 `ASSET_UNAVAILABLE`, except after a failed verification lookup (503, above). Installed Public apps classify both as unconfirmed, keep the form and `client_submission_id`, and upload again on retry.

### Admin recovery

On `ASSET_UNAVAILABLE` from staged association, the ViewModel clears that asset's persisted progress, keeping the file and the session. Then it runs the existing upload and association step again, once per asset per Save. A second refusal ends the Save in the `partialFailure` phase, so the Admin can retry later. On 503 it keeps the receipt and stops recoverably, as for other unconfirmed failures. This needs one new session operation to clear an asset's progress.

### The cleanup function

A new Edge Function, `cleanup-submission-images`, is invoked daily by an operator-managed cron. Authorization:

- It requires a dedicated secret, `CLEANUP_SUBMISSION_IMAGES_CRON_SECRET`, in the `x-cleanup-secret` header, compared with `safeEqual` before any privileged client is created.
- The secret is distinct from the importer's.
- JWT verification is off in `config.toml`, as for the importer, so a Public or Admin session token grants nothing.

A `dry_run` flag reads but never writes. A `reconcile_only` flag runs step 1 alone, for rollback. Each run does three things:

1. **Reconcile.** For each `pending` row, it looks up the object by `public_id`. If the object is absent, or its `asset_id` differs, it confirms with the row's generation. If the same object is still there, it destroys it again.
2. **Scan.** It lists `image/upload` resources with prefix `content_submissions/`, 500 per page. For each page, one read-only RPC returns which `public_id`s created more than 48 hours ago have no reference.
3. **Destroy.** For each candidate it calls reserve, then destroys the reserved `asset_id` with `invalidate=true`, then confirms with the generation reserve returned. The destroy method is the one task 1.2 proves: Upload API destroy by `asset_id` or Admin API delete by `asset_ids`. Only a confirmed absence (`ok`/`deleted`/`not found` for that `asset_id`) leads to a confirm call. Any other outcome stays `pending` for the next run.

A one-row status table records the last run, the last complete scan, the counts (examined, kept, destroyed, failed, pending) and consecutive failures. A run that stops on its time budget or on a rate limit does not set `last_complete_scan`. Each run logs one summary line with counts only.

Restarting from the first page does not guarantee progress, because a run can be filled by referenced images that never disappear. With one reference RPC per page, a full scan costs about two calls per 500 images. Reconciliation may use at most half of the run's time budget, so a failing reconciliation cannot starve the scan.

A dry run is cheaper than a real run, because it skips reservations, destructions and confirmations. So the decision rests on real runs. After the dry run, the time of a real run is estimated from the dry-run time plus the candidate count times the measured cost of one reserve, destroy and confirm. During release, every destructive run until the job is declared operational must record a complete scan. If the estimate exceeds the budget, or any such run does not complete, the persisted progress marker becomes a required part of this change before the job is declared operational. The marker is the last scanned `public_id` or Cloudinary cursor in the status row, resumed by the next run.

Monitoring does not depend on the job running. The operator runbook includes a manual check of `last_complete_scan` and of the pending count, at least weekly. A `last_complete_scan` older than three days is treated as an incident.

### Metadata stripping and the rollout barrier

The stripping flag (candidate `fl_force_strip`, chosen by task 1.1) is applied in two places:

- **The content preset's incoming transformation**, so that signatures issued before the rollout, which name the preset, are stripped too. Task 1.1 reports whether the preset flag also applies when a signed `transformation` is present (`old_signatures_stripped`).
- **The signed contract**, added to the size limit when one is present, as defense in depth.

`uploadRemoteImage`, used by import, signs the same flag. An import invocation that started before the deploy can still run the old code, so the importer's cron is paused and its running invocations are drained before the deploy. It is resumed only after the historical rewrite and its final pass.

If the preset cannot carry the flag, the barrier is the rollout time plus one hour, after which every old signature has expired.

### Historical sanitization

The privileged operator tool runs after the barrier and before destruction is enabled. It runs over the whole population, with no metadata classifier, because the sentinel check only detects synthetic fixtures:

- every resource under `content_submissions/`, referenced or not, because `prepare` can reuse an orphan as a duplicate before the cleanup destroys it;
- every image used by import.

A preliminary inventory classifies every `media` URL into these populations. Any URL outside them is checked and handled before invariant 19 is declared operational.

**Rewriting.** For each object, the tool rewrites it in place with the stripping transformation (`overwrite=true`, `invalidate=true`) and re-reads it with ExifTool. Task 1.1 proves that the old, cached URL stops exposing the metadata. A local, untracked manifest records the objects already rewritten, with their new URL and dimensions, so that an interrupted run resumes without rewriting them again. A second rewrite would create another version, consume transformations, add backup copies if backup is on, and re-encode lossy images.

**References.** Then, in one transaction that holds the image lock, the tool:

- marks the object `rewritten`;
- updates the URL (new version), width and height in every `submissions_assets` and `media` row that resolves to it.

Updating `media` bumps `modified_at`, so devices fetch the clean image through Sync. One policy for both tables keeps promotion consistent when orientation swaps the dimensions.

**Late receipts.** A receipt issued before the rewrite can still arrive after it:

- from a Public attempt that was suspended in the background for hours;
- from a persisted Admin receipt.

The `rewritten` row makes every new association of that object go through the preflight. A receipt that does not match the current object is refused and taken through the existing recovery, so no new row can carry the old URL or dimensions. The first matching association deletes the row. A rewritten orphan keeps its row until the cleanup reserves it.

A maintenance window that pauses Public writers was considered and rejected. No time bound covers an app suspended in the background, and the `rewritten` row already protects late receipts.

**Writers during the run.**

- Promotion copies `submissions_assets` values without the image lock. So the owner does not save, promote or otherwise write in the Admin from before the run until the final pass. The Admin has no other users. Exact replay of a persisted Admin receipt with the old URL would also no longer match, so the owner confirms that no Admin Save is pending before the run.
- Public replay keys on `client_submission_id` and is unaffected.
- The importer stays paused, as described in the rollout barrier.

**Final pass.** After the run, the tool compares every row that resolves to a rewritten object with the manifest, fixes any row that still differs, and re-reads a sample of the rewritten objects. It also confirms that every object created before the barrier was rewritten. Only then do the owner's Admin use and the importer resume, and invariant 19 is declared operational.

Alternative: a sanitized copy under a new `public_id`. Rejected, because it breaks content addressing.

### Contract with changes 3 and 4

This change only destroys images without references. Change 3 removes or withdraws references, and decides what counts as a legitimate residual use. Change 4 meets the deletion request deadline. It may call the same reserve, destroy and confirm path for specific images without waiting for the grace period. The fenced transitions keep that safe alongside the daily run.

## Risks / Trade-offs

- [The empirical check shows that the flag does not strip every format, breaks orientation, or does not apply through the preset] → The transformation and the barrier are chosen in task 1, before any code depends on them. If no flag works, the fallback is an explicit format re-encode, decided then.
- [Cloudinary backup keeps destroyed or overwritten copies] → Task 1.3 is a gate. If backups keep copies that cannot be deleted, or have no expiry compatible with invariants 15 and 18, destruction and sanitization stop. The design is revised before release.
- [CDN invalidation is unavailable for the chosen destroy method] → Task 1.2 fails the gate. The destroy method or a support request is settled before task 3.4.
- [Admin API rate limit (500/h on the Free plan)] → One listing call and one reference RPC per 500 images. Destructions are batched. Sanitization runs once and is paced. The dry run measures the real volume.
- [A `pending` row blocks a re-upload for up to a day] → It only affects an image that was orphaned and older than 48 hours. Reconciliation clears it, and the refusal is recoverable.
- [A writer of `submissions_assets` or `media` outside `add_submission_assets` creates a reference without the lock] → Task 2.1 audits every writer. Copies within the same transaction as an existing reference are safe, and any other writer takes the lock.

## Migration Plan

1. Run the verification script on the real account. It covers stripping through the preset and the signed contract, the import path, orientation by pixels, destroy by `asset_id` with CDN invalidation, and backup. Record the results. A failed gate stops the plan.
2. Pause the importer's cron and drain its running invocations. Add the stripping flag to the content preset. Deploy the migration and the updated Edge Functions. The coordination table starts empty, so association behavior is unchanged until the first reservation or rewrite mark. Note the barrier time.
3. After the barrier, with the owner's confirmation that no Admin Save is pending and that the Admin stays unused, run the inventory, the historical sanitization and its final pass. Record the counts in the PR. Then resume the importer and the owner's Admin use.
4. Deploy `cleanup-submission-images` with its secret, and run it in dry-run mode. Review the counts and the estimated cost of a real run.
5. Enable destruction and configure the daily cron. Observe one complete production run. Add the manual status check to the operator runbook.

Rollback is forward-only and operational:

1. Unschedule the cron.
2. Wait longer than the Edge Function wall-clock limit, so that running invocations finish.
3. Run the cleanup once in `reconcile_only` mode, with no scan. A `pending` row is always an unreferenced image that new associations already refuse, so finishing its destruction is safe. Rows whose object is already absent are confirmed; rows whose object still exists are destroyed and confirmed. No row stays `pending`.
4. If sanitization was interrupted, resume it from its manifest, then run its final pass.

Images with personal metadata are never restored.
