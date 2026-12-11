# Design

## Context

- **Cloudinary naming.** The server signs every app upload as `content_submissions/<sha256>` with `overwrite=false`, and `content_sha256` is a global deduplication key.
  - Installed apps compute that `public_id` themselves and reject a prepared upload whose `public_id` differs (`SupabaseCloudinaryUploadPreparationClient`). The format is therefore part of the client contract and cannot change server-side.
  - A signed upload authorization is valid for one hour from its timestamp and is not bound to the user.
  - Promoted media and Admin uploads share that prefix. Imports use random IDs outside it.
  - Public submit checks the URL structure; the Admin path checks only the host. The delivery URL carries the upload version.
  - The upload preset is signed and carries no relevant configuration. Account backups are disabled.
- **Asset writers.** Every submission-asset insertion goes through `add_submission_assets`: the public submit RPC, the Admin staged association, the Admin «Aggiungi foto» path through `addAsset`, and the external-event importer, whose IDs fall outside the prefix.
- **Upload timing.** The public app prepares and uploads every photo again at each submit attempt and keeps no receipts. The Admin editor persists an upload receipt before association, and Admin drafts never expire.
- **Account deletion.** `delete-guest-account-data` removes an account's suggestions and asset rows, leaving their images without references, and adds a command that completes pending Auth deletions.

## Goals / Non-Goals

**Goals.**
- Every app upload without references is destroyed within 30 days of upload or, if later, of the removal of its last reference.
- No stored row ever points to a destroyed upload.
- A missed or incomplete run is noticed and recovered within the margin.

**Non-Goals.**
- A per-account Cloudinary namespace or a change of the client `public_id` contract.
- Per-request tracking of image cleanup.
- Tightening the existing host-only Admin URL validation.

## Invariants

Interleavings that could break these are listed in `tasks.md` as tests written before the code.

1. No `media` or `submissions_assets` row points to a destroyed instance.
2. A destroy, including a retry after a lost response, targets only the instance selected under the lock.
3. A refused writer keeps the user's draft and can succeed later.
4. A report-only or incomplete run never counts as a successful cleanup.

## Decisions

### One destructive image path with per-image serialization

Only one operator tool destroys `content_submissions/` images. `add_submission_assets` takes one transaction-scoped advisory lock per `public_id`, in `public_id` order, and checks tombstones. The tool takes the same lock. Exact Admin replay returns its existing row before reaching the function. The tool acts only on `content_submissions/<sha256>` IDs of the project's cloud; any other URL is ignored and reported.

**Tool, for each candidate.** In one transaction:
1. Take the lock.
2. Check references in `media` and `submissions_assets` by `public_id` with a single query, so both tables are read from one snapshot. Promotion copies an asset into `media` before an account deletion can remove its staging row, so one snapshot always sees at least one of the two.
3. Drop the candidate if it is referenced. Otherwise insert a tombstone recording the selected instance's `asset_id` and URL version, with destruction unconfirmed.
4. Commit.

Only after that commit does the tool destroy the image by that `asset_id` with `invalidate`, extending the existing Upload API destroy helper. The Admin API is used only to list and look up resources; destruction and invalidation use the Upload API, because Admin API invalidation needs enabling by Cloudinary support. The tool then marks the tombstone's destruction as confirmed. A retry after a lost response cannot remove a later upload that reused the same `public_id`.

A failed destroy is retried with backoff within the same run. Before retrying, the tool looks up the `asset_id`: an instance that no longer exists confirms the tombstone.

**Unconfirmed tombstones are a work source of their own.** Every run starts from all unconfirmed tombstones, whatever produced them, before listing new candidates. For each it looks up the recorded `asset_id`: a missing instance confirms the tombstone, an existing one is destroyed by that `asset_id` and then confirmed. This covers a process that stops between a successful destroy and the confirmation, for an orphan that no longer appears in the Cloudinary listing. The tombstone is already the durable record of that image, so no image queue is added. The tool reports tombstones that stay unconfirmed at the end of a run.

**Insertion.** Under the same lock, `add_submission_assets` refuses every version of a `public_id` whose tombstone is unconfirmed. After confirmation it refuses only versions not newer than the destroyed instance's version. A re-upload in the same second as the marking is therefore accepted once the destroy is confirmed, and a caller-supplied future version cannot pass during the pending window. Cloudinary documents the version as the upload timestamp and also delivers URLs carrying a future version, so a forged future version after confirmation can resolve to whatever instance later holds that `public_id`, or to nothing. That stays the accepted risk of structural URL validation: it can reference only an existing or future upload of the same bytes, never resurrect the destroyed instance, and grants no deletion.

**Feasibility gate.** The version comparison assumes that a re-upload after a destroy gets a strictly greater version and a new `asset_id`. This is verified against the real Cloudinary account before the tombstone logic is implemented (task 1.0). If it does not hold, implementation stops and the retirement algorithm is revised; no fallback is designed in advance.

Either order is therefore safe:
- A writer that commits first is seen by the check.
- A tombstone that commits first makes the writer refuse.
- A fresh upload of the same bytes after the confirmed destroy gets a newer version and is accepted.

**Preparation.** `prepare-cloudinary-upload` also consults tombstones, because its duplicate lookup would otherwise return the image being retired:
- with an unconfirmed tombstone, it returns a distinct retryable error and no URL;
- after confirmation, the lookup finds no image and the bytes are uploaded again, or finds a newer upload of the same bytes, which is reused.

Submit still protects references when the marking happens between preparation and submit. Refused public submits keep the draft, and a new submit attempt prepares the photos again. Installed builds show their generic error for both refusals. Another account is blocked only while a destruction is unconfirmed, which the in-run retry keeps short and the report exposes.

### One cleanup job, its deadlines and missed runs

One job runs weekly. Each run takes, in this order:
- **Unconfirmed tombstones**, as described above.
- **Pending Auth deletions**, through the command added by `delete-guest-account-data`.
- **Unreferenced `content_submissions/` images** whose Cloudinary `created_at` is more than 7 days old.

An account deletion queues no images: its data transaction removes the references, and the third source picks the images up like any other orphan. A weekly run selects candidates; it does not guarantee their destruction. The 7-day threshold therefore leaves room for one skipped run and for retries:

| Case | First attempt, on schedule | First attempt, one run skipped | Declared deadline |
| --- | --- | --- | --- |
| Image uploaded just before an account deletion, or a late upload after it | 14 days after upload | 21 days after upload | 30 days after upload |
| Image older than 7 days that loses its last reference, including through an account deletion | 7 days after the removal | 14 days after the removal | 30 days after the removal |
| Auth deletion interrupted after the data commit | 7 days after the request | 14 days after the request | 30 days after the request |
| Admin receipt older than 7 days and not yet associated | Swept like any unreferenced upload; Save invalidates the retired receipt and uploads the staged bytes again | Same | 30 days after upload |

At least 9 days remain after the latest first attempt. That margin is for recovering a missed or incomplete run and retrying failed operations, not a second promise.

The Privacy Policy states orphan removal as "within 30 days of upload or, if later, of the removal of the last reference". Photos removed or replaced by `review-published-contributions` become unreferenced and use the same job.

**Run record and missed runs.** Each run records one summary row in a private service-role-only table: start, end, mode, whether its Cloudinary listing completed, and counts of destroyed, kept and failed images. Unconfirmed tombstones carry the per-image detail of work still to finish, so the run record holds no per-image rows. A run whose listing did not complete, or that ended with failed destroys, unconfirmed tombstones or a failed Auth deletion, is incomplete. A report-only run never counts as a successful cleanup.

Scheduled runs can be delayed or dropped, so missed runs are detected outside the job's own schedule by a Sentry cron monitor. The job checks in at start and at end with its outcome; the monitor's check-in margin and maximum runtime are set so that a missed start, an explicit failure or an overrun alerts the owner within 24 hours of the scheduled time. Check-ins carry only the outcome and the run reference, never user data or asset URLs. Report-only runs check in to a separate Sentry environment, and the production cleanup monitor receives an ok check-in only after a complete destructive run. The owner then starts a manual recovery run within two working days, without waiting for the next week.

**Scheduler.** A scheduled GitHub Actions workflow runs the job weekly with the project's secrets, in the mode set by a repository variable. GitHub can delay or drop scheduled runs, which the Sentry monitor exposes. Following the repository rule, no migration schedules anything.

**Operator responsibility.** The job, its alert and its report have a named owner, documented in the runbook. The report lists the last successful scan, failed or unconfirmed destroys, and Auth deletions pending for more than one day. Persistent Cloudinary or Auth failures are escalated by the owner, and automation is reassessed if a declared deadline is missed.

*Alternatives considered:*
- A per-account `public_id` namespace. It removes cross-account sharing, but installed apps reject any other `public_id`, so legacy builds would keep producing global IDs and the tombstones would still be needed.
- A Cloudinary lookup in each writer, or a tombstone written before an unlocked recheck. Both leave a window in which an uncommitted reference is invisible to the destroyer.
- A per-account image queue filled by the data transaction. It would let each request track and confirm its images one by one, but the global scan with a 7-day threshold meets the same deadline with one job and one work source.

### Admin association retry

Exact replay of an existing association still returns it first. A refused new association invalidates only the remote upload receipt, and the editor's normal Save uploads the same staged bytes again. No new orchestration step is added. While the tombstone is unconfirmed, preparation returns its retryable error and Save keeps the draft; once confirmed, Save succeeds. If preparation then returns a newer deduplicated asset of the same bytes, Save reuses it without uploading again. With the 7-day threshold, an unassociated Admin receipt can be retired while its draft is still open, so destruction is enabled only after a Save with a retired receipt has been verified to upload the staged file again without losing the operator's work.

## Risks / Trade-offs

- **A submit refused during a destruction.** → The draft is kept and a later attempt succeeds once the destroy is confirmed. Per-image locks add a short wait only when the same image is being processed.
- **Missed or late runs.** → The 7-day threshold leaves 9 days after the latest first attempt, the Sentry monitor alerts within 24 hours, and a recovery run follows within two working days.
- **Client-coupled `public_id`.** → Recorded as technical debt; a server-assigned ID in a future protocol version would allow a per-account namespace.

## Migration Plan

1. Pass the Cloudinary feasibility checks of task 1.0.
2. Deploy the migration, the preparation checks and the `asset_id` destroy helper.
3. Configure the GitHub Actions workflow and the Sentry monitor, and run the job in report-only mode in production. Prove that a missed start, an incomplete scan and an overrun each alert the owner.
4. Ship the Admin retry in the build used by operators and verify it after a restart (task 3.1).
5. Enable destruction and complete a first full pass to clear the backlog of orphans.
6. Publish the orphan removal rule in the Privacy Policy.

To roll back, return the job to report-only mode. Destroyed images are not recoverable.
