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
- `destroyCloudinaryImage` destroys by `public_id`, without CDN invalidation. On the real account (task 1, 2026-12-19), the Upload API destroy at `/image/destroy` rejected `asset_id` (HTTP 400, `public_id` required), although the documentation describes a destroy by `asset_id` with `invalidate`; by `public_id` with `invalidate=true` the CDN answered 404 after 15 seconds. The Admin API delete by `asset_ids` destroyed the object, but the CDN still served it after five minutes, because Admin API invalidation is off by default. `import-external-events` authorizes its cron caller with a dedicated secret header checked by `safeEqual`. Cron jobs are managed by the operator, not by migrations.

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
- Sanitizing images already on Cloudinary. An Admin does it by hand, outside this change, with the read-only audit and the procedure below (decided by the owner).

## Decisions

### Canonical identity in SQL

A single immutable SQL function extracts `content_submissions/<64 hex>` from any `https://res.cloudinary.com/...` delivery URL, ignoring cloud name, version, transformations and extension. It returns null for every URL whose path does not match. Expression indexes on both tables keep the reference check cheap. The cloud name is deliberately not checked: a URL from another account with the same path can only protect an image, never cause its destruction.

Alternative: literal URL comparison. Rejected, because URLs of the same object can differ.

### Coordination table with fenced transitions

A table, `private.image_destructions`, holds at most one row per `public_id`, with these columns:

- `generation`: a bigint taken from a sequence and changed by every new reservation;
- `asset_id`: the Cloudinary object examined;
- `state`: `pending`, `destroyed`, `quarantined` (see Destruction identity) or `reopened`;
- `claim_id` and `claimed_at`: the current holder of the right to call Cloudinary for the row, null once released;
- for a `reopened` row, the verified object's `secure_url`, width and height;
- for a `quarantined` row, `absent_verified_at`: when a lookup made more than one hour after the quarantine found no object;
- timestamps and an attempt count.

Only `service_role` can reach it. Every function below takes `pg_advisory_xact_lock` on a hash of the `public_id` first. The lock is never held during a Cloudinary call.

| Transition | Allowed only when | Effect |
|---|---|---|
| reserve(public_id, asset_id) | no reference exists, and the row is absent, `destroyed` or `reopened` | row becomes `pending` with a new generation and a new claim |
| confirm(public_id, generation, claim_id) | the row is `pending` with that generation and claim | row becomes `destroyed`, same generation |
| quarantine (public_id, generation, claim_id) | the row is `pending` with that generation and claim | row becomes `quarantined` |
| release(public_id, generation, claim_id) | the row is `pending` with that generation and claim, and every destroy call of the claim was answered | claim cleared; the row stays `pending` |
| take over (public_id, generation) | the row is `pending` or `quarantined` with that generation, and its claim was released or is older than the claim lifetime | new `claim_id`, `claimed_at = now()`; a `pending` row whose claim expired unreleased becomes `quarantined` |
| reopen in an association (public_id, generation, verified_asset_id) | the row is `destroyed` with that generation, `verified_asset_id` differs from the row's `asset_id`, and the receipt matched the current object (see the preflight) | row becomes `reopened` with the receipt's `secure_url`, width and height, the insert proceeds |
| associate a `reopened` row | the asset's URL, width and height equal the row's | the insert proceeds |

Any other call is a no-op that reports `stale`. In particular:

- a reservation never replaces a `pending` row, even for another object;
- a confirmation from an older reservation never changes a newer one;
- a verification made before the current generation never reopens the image;
- a reopened image keeps its row, so a stale receipt of the destroyed object A, which differs from the verified object, is still refused.

A worker with an old observation of object A therefore cannot overwrite `pending(B)`, and a resumed association that verified B cannot pass a later `destroyed(C)`.

### Destruction identity

A destroy authorized for one incarnation of an image must never reach a later one. Generations fence the database state, but not a Cloudinary call already on its way: a worker that reserved object X and paused before calling Cloudinary could otherwise resume after another worker destroyed X, a re-upload created X′ and an association reopened it.

A destroy by `asset_id` would make this automatic, but on the real account the Upload API refused it at both endpoints the documentation suggests (`/destroy`: HTTP 404; `/image/destroy`: HTTP 400, `public_id` required; task 1.2, 2026-12-20), and the Admin API by `asset_ids` does not invalidate the CDN. So the destroy names the `public_id`.

The design does not rely on when a remote request ends: a client timeout does not prove that Cloudinary stopped processing a request, and Cloudinary documents no bound. Instead, a request whose answer the database did not record can only reach an image that will never be referenced again:

- **Lookup before each destroy.** The claimant looks up the object by `public_id` before every destroy call. For a `pending` row, it destroys only if the object's `asset_id` equals the reserved one. If the object is absent, it confirms without a call. If it is another object (a fresh re-upload after a stale listing), it confirms to `destroyed` without destroying: the reserved object is gone, and the new one needs a verified reopen before any association. The 48-hour grace period is a rule of the daily scan's candidate selection, not of this path: the `asset_id` equality already proves that the object is the one the caller selected. The one exception to the equality is a `quarantined` row, below.
- **Claims.** Reserve and take-over give the caller a claim. Only the current claimant calls Cloudinary, confirms or quarantines. A claim lasts 15 minutes, so two live workers do not destroy the same image at once; safety does not depend on this duration.
- **Answered calls.** A destroy call whose answer the claimant received (`ok`, `not found` or a definite error) is finished: Cloudinary processed it before answering. Only a claim whose every call was answered can confirm to `destroyed`. After a definite error, the claimant releases its claim, so the next take-over retries without quarantining.
- **Unanswered calls.** On a timeout, a lost or unreadable response, or any other unknown outcome, the claimant quarantines the row before doing anything else. If the claimant dies first, its claim expires unreleased, and the take-over quarantines the row, because the earlier claimant's calls are unknown. This also covers a worker that paused before calling and sends its request late.
- **Quarantine is terminal.** Reopen accepts only `destroyed`, so no association can reference a quarantined `public_id` again, and preparation refuses it with 409 `ASSET_UNAVAILABLE`. A late request can therefore destroy only the examined object or an unreferenced re-upload made with an older signature, and the invariant holds.
- **Deletion still completes.** Reconciliation takes over expired claims of quarantined rows, looks up the `public_id` and destroys whatever object it finds, without the `asset_id` equality: a successor uploaded with a signature issued before the quarantine is as unreferenced as the original, because reserve proved that no reference existed, and every association and the replacement helper refuse a quarantined `public_id`. The row stays `quarantined`. Preparation stops signing the `public_id` at the quarantine, and a signature is valid for at most one hour, so a lookup made more than one hour after the quarantine that finds no object is final: it sets `absent_verified_at`, and reconciliation skips the row from then on.

The cost: the exact bytes of a quarantined image can no longer be submitted. Public and Admin get the recoverable refusal and can remove the image, or add a re-saved copy, whose different bytes give a new `public_id`. This needs a Cloudinary timeout or a crashed worker on an image selected for destruction, followed by a re-upload of identical bytes, so it should be rare. The status row counts quarantined rows. A quarantine never lifts: lifting it would need a guarantee from Cloudinary on when a destroy request ends.

Only preparation signs uploads under `content_submissions/`; task 2.1 confirms that no other writer does. Change 4 uses the same reserve, claim and destroy path.

Alternative: Admin API delete by `asset_ids`, with invalidation enabled by Cloudinary support. Rejected by the owner, to avoid depending on support and on the plan.

`destroyed` rows are kept until a verified re-upload deletes them. They are tiny, and they guard persisted Admin receipts that may come back at any time.

Alternative: a run-level lease for the cron. Not needed: fencing each transition per image is enough, and it also covers change 4 destroying images without the grace period.

Alternative: a lock held during the HTTP call. Rejected, because an Edge Function cannot keep a transaction open across a Cloudinary request.

### Association path

`add_submission_assets`, after its existing parent lock, takes the image locks of the batch's distinct `public_id`s in sorted order. For each image:

- **no row:** the insert proceeds;
- **`pending` row:** the batch is refused with outcome `asset_unavailable`;
- **`quarantined` row:** the batch is always refused with `asset_unavailable`;
- **`destroyed` row:** the batch is refused with `asset_unavailable`, unless the asset carries a `verified_asset_id` and a `verified_generation` that satisfy the reopen transition;
- **`reopened` row:** the insert proceeds only if the asset's URL, width and height equal the row's; otherwise the batch is refused with `asset_unavailable`. No lookup is needed: the object can change only through a new reservation.

The cleanup holds one image lock at a time and no row locks. Associations take the parent lock, then sorted image locks. So there is no lock cycle.

### Replay stays first

`submit_content` and `add_admin_submission_asset_once` already resolve replay before `add_submission_assets`. `submit_content` changes so that the `asset_unavailable` outcome rolls back the whole transaction (no submission, assets or quota) and is returned instead of being raised as an exception. Neither Edge Function ever refuses an image before calling the RPC, so replay is always resolved, whatever happened in the preflight.

### Preflight verification of a re-upload

Before calling the RPC, `submit-content` and `admin-content-submissions` read the rows for the request's `public_id`s. Only for `destroyed` rows, they record the generation and then look up the current Cloudinary object. The lookup ends in one of three ways:

- **an object exists and the receipt matches it:** the receipt's URL equals the object's `secure_url`, and its width and height (and MIME type, when known) equal the object's. They pass the object's `asset_id` with the recorded generation. A receipt that does not match, such as one from an earlier object or an earlier version, gets nothing, and the RPC refuses it as `asset_unavailable`. The existing recovery then applies: Public prepares again, Admin uploads that image again;
- **an authoritative 404:** they pass nothing, and the RPC refuses a new association as `asset_unavailable`;
- **timeout, rate limit, authentication error or unreadable response:** they pass nothing and call the RPC anyway, so that replay resolves. If the RPC then refuses a new association as `asset_unavailable`, the function answers HTTP 503 `ASSET_VERIFICATION_UNAVAILABLE` instead of 409. That is retryable, and it does not make the Admin discard its receipt.

`prepare-cloudinary-upload` returns 409 `ASSET_UNAVAILABLE` for a `quarantined` row. For any other row it skips the duplicate response and authorizes an upload. If the row is still `pending` and the object still exists, Cloudinary keeps the existing object (`overwrite=false`), and the later association is refused as unavailable. This lasts only until the next reconciliation.

Preparation fails closed. It signs only when the lookup found the object absent, or a row authorizes an upload. A lookup timeout, rate limit, authentication error or unreadable response returns a retryable 503 and signs nothing.

### Server responses

Both functions map `asset_unavailable` to HTTP 409 `ASSET_UNAVAILABLE`, except after a failed verification lookup (503, above). Installed Public apps classify both as unconfirmed, keep the form and `client_submission_id`, and upload again on retry.

### Admin recovery

On `ASSET_UNAVAILABLE` from staged association, the ViewModel clears that asset's persisted progress, keeping the file and the session. Then it runs the existing upload and association step again, once per asset per Save. A second refusal, from preparation (a quarantined image) or from association, ends the Save in the `partialFailure` phase, so the Admin can retry later. On 503 it keeps the receipt and stops recoverably, as for other unconfirmed failures. This needs one new session operation to clear an asset's progress.

### The cleanup function

A new Edge Function, `cleanup-submission-images`, is invoked daily by an operator-managed cron. Authorization:

- It requires a dedicated secret, `CLEANUP_SUBMISSION_IMAGES_CRON_SECRET`, in the `x-cleanup-secret` header, compared with `safeEqual` before any privileged client is created.
- The secret is distinct from the importer's.
- JWT verification is off in `config.toml`, as for the importer, so a Public or Admin session token grants nothing.

A `dry_run` flag reads but never writes. A `reconcile_only` flag runs step 1 alone, for rollback. Each run does three things:

1. **Reconcile.** For each `pending` row, and each `quarantined` row without `absent_verified_at`, whose claim was released or expired, it takes over the claim (which quarantines a `pending` row whose claim expired unreleased) and looks up the object by `public_id`. A `pending` row follows the lookup rule under Destruction identity and then confirms. A `quarantined` row has any object found destroyed, and gets `absent_verified_at` from a lookup that qualifies.
2. **Scan.** It lists `image/upload` resources with prefix `content_submissions/`, 500 per page. For each page, one read-only RPC returns which `public_id`s created more than 48 hours ago have no reference.
3. **Destroy.** For each candidate it calls reserve; a candidate whose `public_id` is `pending` or `quarantined` gets `stale` and is skipped, because reconciliation owns it. Then it looks up and destroys through the Upload API with `invalidate=true` as described under Destruction identity, then confirms with the generation (and claim) reserve returned. Only a confirmed absence (`ok` or `not found`) leads to a confirm call. A definite error releases the claim and leaves the row `pending` for the next reconciliation; an unknown outcome quarantines it.

A one-row status table records the last run, the last complete scan, the progress marker, the counts (examined, kept, destroyed, failed, pending) and consecutive failures. A run that stops on its time budget or on a rate limit does not set `last_complete_scan`. Each run logs one summary line with counts only.

Restarting from the first page does not guarantee progress, because a run can be filled by referenced images that never disappear. So the scan always resumes from a persisted progress marker: the last scanned `public_id` (Cloudinary lists by `public_id`), stored in the status row after each page and resumed by the next run. When a run reaches the end of the listing, it records the scan as complete if it started from the beginning, or as the end of a scan that began in an earlier run; `last_complete_scan` is then the start time of the oldest run of that scan, and the marker is cleared. With one reference RPC per page, a full scan costs about two calls per 500 images. Reconciliation may use at most half of the run's time budget, so a failing reconciliation cannot starve the scan.

After the dry run, the time of a real run is estimated from the dry-run time plus the candidate count times the measured cost of one reserve, lookup, destroy and confirm, to size the daily schedule. The marker makes progress independent of that estimate.

Monitoring does not depend on the job running. The operator runbook includes a manual check of `last_complete_scan` and of the pending count, at least weekly. A `last_complete_scan` older than three days is treated as an incident.

### Metadata stripping

The stripping transformation is `fl_force_strip,f_webp`, chosen by task 1.1. `fl_force_strip` alone left PNG text chunks (author, copyright, camera, date); converting to WebP removes them and keeps transparency. Every case of the run, including the import path, came out clean with the orientation correct by pixels. Stored originals therefore become WebP, a format the app already maps to `image/webp`. The transformation is applied in three places:

- **The content preset's incoming transformation**, so that signatures issued before the rollout, which name the preset, are stripped too where Cloudinary applies it.
- **The signed contract**, added to the size limit when one is present, as defense in depth.
- **`uploadRemoteImage`**, used by import.

The guarantee covers only formats that were verified. The preset accepts every format today (`allowed_formats` null), so task 1.1 ends by setting `allowed_formats` on the preset, and in the import upload, to exactly the verified list: JPEG, PNG, WebP, HEIC and GIF (`jpg,png,webp,heic,gif`), all verified on 2026-12-20. A refused format is a 400 at upload, which installed apps already report without persisting the image; task 1.1 checks which formats the app's picker can produce, so that no common photo is refused.

Uploads made with a signature issued before the deploy, valid for at most one hour, or by an import invocation that started before it, which runs for at most 400 seconds, may still keep metadata. So the legacy upload window ends two hours after the recorded deploy. Uploads made in that window count as historical images, wherever they are stored and whether or not they end up referenced: the final audit of the manual procedure covers every object created before the end of the window.

### Historical images: manual procedure outside this change

The read-only audit (`supabase/tools/audit_image_metadata.ts`) downloads every referenced image from its host and classifies its metadata. On 2026-12-19 it found personal metadata in 26 of 116 `media` URLs (4 with location, 7 with author, 15 with device, 24 with capture time; one download error) and in 8 of 315 `submissions_assets` URLs (3 with author, 5 with capture time). Of the 26 `media` URLs, 15 are hotlinked from third-party hosts (all 4 with location among them) and 11 are on Cloudinary: 5 under `content_submissions/` and 6 at the root of the account, with no location.

The owner decided that the invariant covers images stored on Cloudinary, which Molise Is uploaded and can strip. Third-party images are out of scope: their metadata belongs to the source site, which Molise Is cannot strip without rehosting, and an author field there is often the attribution the licence requires. An Admin fixes the Cloudinary images by hand, with this procedure documented in `supabase/tools/`:

1. Start only when old upload paths are exhausted: the cleanup has recorded a `last_complete_scan` that started more than 49 hours after the deploy, no row is `pending`, and every `quarantined` row has `absent_verified_at`. Every object uploaded under `content_submissions/` in the legacy window is then either destroyed or referenced, so no unreferenced historical image can be reused later through deduplication. Export every `media` row and every `submissions_assets` row, whatever the submission status, and group them by canonical identity (the SQL function), not by URL text. Images outside `content_submissions/` have no canonical identity; group them by URL without transformations. Rows of accepted and rejected submissions are included.
2. **Pending submissions.** Download a clean copy of the photo through a delivery URL with the stripping flag (for example `…/image/upload/fl_force_strip/v…/content_submissions/<sha256>.jpg`). In the Admin editor, delete the photo and add the clean copy. Re-adding the original file would not work: the app names uploads by the SHA-256 of their bytes, so the same file would reuse the old object. The clean copy has different bytes, and so a new `public_id`. The old object loses its last reference, and the cleanup destroys it.
3. **Published images (`media`).** Today there is no Admin path to edit them. For each one: upload a clean copy obtained as in step 2, then run `private.replace_image_reference` in the SQL editor. Under the image locks of both identities, it refuses if the new image's row is `pending`, `quarantined` or `destroyed` (an earlier object of the same bytes was destroyed, and SQL cannot verify the current one); it accepts no row, or a `reopened` row whose URL, width and height equal the new values. On a refusal, the Admin takes a different clean copy, for example through a delivery URL that also sets the quality (`fl_force_strip,q_95`), whose different bytes give a new `public_id`, and runs the helper again. Otherwise it updates every `media` and `submissions_assets` row of the old image: URL, width, height, `mime_type` (`image/webp`) and `modified_at`, so that Sync propagates the change and later promotions copy clean values. Groups referenced only by `submissions_assets` of accepted or rejected submissions get the same replacement. Every old URL replaced here or removed in step 2 goes on a private list of retired URLs, kept outside the repository. An old object under `content_submissions/` is left to the cleanup. An old object outside it is never seen by the cleanup: once no row references its URL any more, the Admin deletes it in the Cloudinary console with CDN invalidation.
4. After the replacements and the manual deletions are finished, and once the cleanup has destroyed the replaced objects under `content_submissions/` (no row `pending`), run the audit again until it reports `verified: true` on two inputs: the Cloudinary URLs referenced at that time, and every image object of the account created before the end of the legacy upload window, referenced or not, from a Cloudinary listing export taken after the deletions. The second input covers a historical image reused through deduplication after the first export, an unreferenced legacy upload, and the successor of a quarantined image. An unreferenced object that is not clean is deleted in the Cloudinary console with CDN invalidation, its URL is added to the retired URLs, and the listing is audited again. Verified means every URL checked, on its stored original, and none with personal metadata or free-text fields left unreviewed; a URL that cannot be checked blocks the result. Then check the retired URLs with the audit's `--retired` mode, which requests each URL exactly as stored, transformations included, and inspects no original: each must be `unavailable` (404). A 404 proves only that this exact URL is no longer served, so every stored form of a retired URL is on the list.

The procedure is a prerequisite of change 4, recorded in #69, not a gate of this change. Invariant 19 is declared satisfied only when the last audit of both inputs reports `verified: true` and the `--retired` check reports every retired URL `unavailable`. #69 is updated to record this scope (Cloudinary images, third-party images excluded) and the gate, so that archiving this change is not read as satisfying invariant 19.

Residual risk: an app suspended in the background with a receipt issued before step 2 can associate the old object again before the cleanup destroys it. It is rare, it can only reach publication through an Admin promotion, and the final audit catches it.

### Contract with changes 3 and 4

This change only destroys images without references. Change 3 removes or withdraws references, and decides what counts as a legitimate residual use. Change 4 meets the deletion request deadline. It may call the same reserve, lookup, destroy and confirm path for specific images it selects, without waiting for the grace period: it reserves the `asset_id` it looked up, and keeps the reference, identity and claim checks. The fenced transitions keep that safe alongside the daily run.

## Risks / Trade-offs

- [The empirical check shows that the flag does not strip every format or breaks orientation] → The transformation is chosen in task 1, before any code depends on it. If no flag works, the fallback is an explicit format re-encode, decided then.
- [Cloudinary backup keeps destroyed copies] → Task 1.3 is a gate. If backups keep copies that cannot be deleted, or have no expiry compatible with invariants 15 and 18, destruction stops and the design is revised before release.
- [A stale or late destroy reaches a newer incarnation] → Any unanswered call quarantines the image, which is never referenced again. Tests use a fake Cloudinary whose destroy requests can stay pending after the client times out and take effect later, after a take-over, a reconciliation and a re-upload.
- [Quarantine refuses an image a user wants to submit] → Rare, recoverable, and avoidable with a re-saved copy. The status row counts quarantined rows.
- [Converting to WebP recompresses every new upload] → Accepted: the app already serves WebP, and the size limit already recompresses large images.
- [Admin API rate limit (500/h on the Free plan)] → One listing call and one reference RPC per 500 images. Destructions are batched. The dry run measures the real volume.
- [A `pending` row blocks a re-upload for up to a day] → It only affects an image that was orphaned and older than 48 hours. Reconciliation clears it, and the refusal is recoverable.
- [A writer of `submissions_assets` or `media` outside `add_submission_assets` creates a reference without the lock] → Task 2.1 audits every writer. Copies within the same transaction as an existing reference are safe, and any other writer takes the lock.

## Migration Plan

1. Run the verification script on the real account. It covers stripping in the signed contract and the import path, orientation by pixels, destroy by `public_id` with CDN invalidation, and backup. Record the results. A failed gate stops the plan.
2. Add the stripping flag to the content preset. Deploy the migration and the updated Edge Functions. The coordination table starts empty, so association behavior is unchanged until the first reservation.
3. Deploy `cleanup-submission-images` with its secret, and run it in dry-run mode. Review the counts and the estimated cost of a real run.
4. Enable destruction and configure the daily cron. Observe one complete production run. Add the manual status check to the operator runbook.

The manual procedure for historical images follows, outside this change.

Rollback is forward-only and operational:

1. Unschedule the cron.
2. Wait longer than the claim lifetime (15 minutes), so that every claim has expired.
3. Run the cleanup in `reconcile_only` mode, with no scan, and repeat it until a SQL check shows no `pending` row and no `quarantined` row without `absent_verified_at`, which takes more than one hour after the last quarantine. Take-overs quarantine the `pending` rows left by the stopped job, which is safe: they are unreferenced images.
4. Keep the coordination table and the association checks. They never go away, so quarantined and destroyed images stay refused.

Images with personal metadata are never restored.
