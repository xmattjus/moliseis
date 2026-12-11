# Design

## Context

- **Where the account's personal data live.** The data sit in `content_submissions` (`user_email`, `user_name`, free text, Brevo delivery fields), `submissions_assets`, `submission_rate_limits` and `auth.users`.
  - `content_submissions.user_id` and `submission_rate_limits.user_id` reference `auth.users` with no delete action.
  - `submissions_assets` cascades from its submission.
  - `user_email` is free contact text. Ownership comes only from `user_id`.
- **What promotion copies.** Catalog fields and asset URLs go into `places`, `events` and `media`. Promotion records `promoted_place_id` and `promoted_event_id` on the submission and never writes `media.author`.
- **Existing locks.** The submit RPC creates the account's quota row if missing and locks it `for update`. Promotion locks the source submission row.
- **Auth checks.** `submit-content` and `prepare-cloudinary-upload` verify callers with Auth `getUser()`. A deleted user's access token stays cryptographically valid until it expires.
- **Cloudinary naming.** The server signs every app upload as `content_submissions/<sha256>` with `overwrite=false`, and `content_sha256` is a global deduplication key.
  - Installed apps compute that `public_id` themselves and reject a prepared upload whose `public_id` differs (`SupabaseCloudinaryUploadPreparationClient`). The format is therefore part of the client contract and cannot change server-side.
  - A signed upload authorization is valid for one hour from its timestamp and is not bound to the user.
  - Promoted media and Admin uploads share that prefix. Imports use random IDs outside it.
  - Public submit checks the URL structure; the Admin path checks only the host. The delivery URL carries the upload version.
  - The upload preset is signed and carries no relevant configuration. Account backups are disabled.
- **Asset writers.** Every submission-asset insertion goes through `add_submission_assets`: the public submit RPC, the Admin staged association, the Admin «Aggiungi foto» path through `addAsset`, and the external-event importer, whose IDs fall outside the prefix.
- **Upload timing.** The public app prepares and uploads every photo again at each submit attempt and keeps no receipts. The Admin editor persists an upload receipt before association, and Admin drafts never expire.
- **Identity lifecycle.** This change builds on the `guest-identity-lifecycle` capability delivered by #61: the app creates an anonymous account only at the first contribution, and session-changing operations share one Auth admission.
- **Static website.** The website is a static build. Slugs derive from `name`, and titles feed social metadata.

## Goals / Non-Goals

**Goals.**
- Truthful in-app deletion whose outcome the app can recover without depending on the access token.
- No lost review work under concurrent promotion.
- No destroyed image left behind a live reference.
- Residual work tracked against a deadline set from the request.
- Shared logic between app and assistance, limited to what the proof covers.

**Non-Goals.**
- A per-account Cloudinary namespace or a change of the client `public_id` contract.
- A forced app update.
- A general workflow engine.
- Fencing of Admin edits or promotion beyond the existing locks.
- Automated catalog redaction or an Admin catalog editor.
- Tightening the existing host-only Admin URL validation.
- Author attribution.
- Deletion of contributions or accounts on email evidence alone.
- Per-request tracking of image cleanup: the app does not certify that every image of a request is already destroyed.
- Retention thresholds for rejected, pending or published suggestions, their contact data and guests without suggestions, which belong to a separate `submission-data-retention` change.
- A credential that proves a guest identity after its session is lost, which belongs to a separate change.

## Decisions

### One transaction records work and removes source rows

A `security definer` operation, executable only by the service role, takes the account ID and the digest of a recovery token, and runs these steps in one transaction:
1. Refuse non-anonymous users.
2. Create the quota row if missing and lock it, exactly as submit does, then lock the account's submissions `for update` as promotion does. A brand-new guest's first submit therefore serializes on the same row: either it commits first and its suggestion is seen, or it checks the deletion record after the lock and is refused.
3. From those final rows, insert into the private review queue a reference to every promoted place or event, with the review evidence described below.
4. Delete the submissions, whose asset rows cascade, and the quota row. Their images lose these references and fall to the global image cleanup.
5. Insert the deletion record.

A promotion that committed first is seen in the final row. One waiting on the lock finds no submission afterwards. Foreign keys stay `RESTRICT`, so staff and importer accounts cannot lose their suggestions through a dashboard deletion.

Repeating the operation for an account that already has a record deletes nothing more and returns that record. If the repeat carries a different recovery token, for example after the device lost its local state, the new digest replaces the stored one: only the account's own verified session can repeat, and the device keeps a single token in its marker. The earlier token then reads as not found, which the app never treats as completed.

*Alternative considered:* `ON DELETE CASCADE`. It is atomic, but it loses review work raced by promotion and extends to staff and importer accounts.

### The deletion record and its lifecycle

The record is readable only by the service role. It holds:
- the plain user ID, only while Auth deletion is pending: the Auth Admin API deletes and looks up users by ID, and a digest cannot be reversed. It is cleared in the same update that sets `auth_deleted_at`;
- a SHA-256 digest of the user ID, used to refuse the identity and to make the operation idempotent;
- the SHA-256 digest of the recovery token;
- `requested_at`, `auth_deleted_at` and `completed_at`.

Every review row references it. While the record exists, submission persistence and upload preparation refuse the identity.

States:
| State | Data held |
| --- | --- |
| Pending Auth deletion, from the data commit until the Auth Admin hard delete is confirmed | Plain user ID, user ID digest, token digest, `requested_at` |
| Review pending, while any review row is open | User ID digest, token digest, timestamps; review rows reference the record |
| Completed, once Auth deletion is confirmed and every review row is closed | Token digest, `requested_at`, `completed_at` as a receipt |
| Expired, 30 days after `completed_at` | No record |

A record is never deleted before it is completed, so the identity block and operator recovery survive any failure of the Auth deletion. The operator completes a pending Auth deletion from the record alone, without the app, the original access token or any enumeration of Auth users.

**Confirming the Auth deletion.** Whoever deletes, the Edge Function or the operator tool, treats as confirmed only a successful delete or a definitive "user not found" for that ID, either from the delete or from a lookup by ID. User IDs are never reused, so not-found after a recorded request means the deletion happened, including when the process stopped between the delete and the update of `auth_deleted_at`. Any other error, including timeouts and provider errors, leaves the record pending for a later attempt.

### Edge operation and recovery token

Before calling, the app generates a recovery token of 32 random bytes and persists it in its deletion marker. The token travels only in the request body, is never logged, and the server stores only its digest.

The Edge Function is deployed with `verify_jwt = false`, as `notify-submission-status` already is, so that a status request without a valid access token reaches it. The deletion request therefore cannot rely on the gateway: its handler verifies the caller explicitly with Auth `getUser()`, reusing the `submit-content` authentication, and refuses before any database call when verification fails. The two operations are separate handler branches selected by the body, and the deletion branch never reads the recovery token as an authority. Both are tested through the local gateway (`supabase functions serve`), not only as Deno handlers.

The deletion request accepts no account identifier. It runs the transaction, then calls the Auth Admin hard delete and records `auth_deleted_at`. Because submissions are refused once the record exists, the restrictive foreign keys cannot block the Auth deletion. If the process stops after the commit, a retry or the operator tool completes the Auth deletion without the app, from the plain user ID kept in the record. The tool reports records pending Auth deletion for more than one day.

The same function answers an unauthenticated status request carrying only the recovery token. It returns the Auth deletion state, whether review is open and the review deadline, and nothing that identifies the account. The token authorizes nothing else: it cannot start, resume or alter a deletion.

| Operation | Authority |
| --- | --- |
| Start or repeat a deletion | Verified anonymous session |
| Read the outcome of a recorded deletion | Recovery token |
| Resume Auth deletion or cleanup | Service role, through the operator tool |

**Outcomes.** The response states only what the backend knows: whether the Auth deletion is confirmed, whether review of published entries is still open, and the review deadline, 30 days after `requested_at`. The app shows "Account eliminato" and, while review is open, "revisione dei contenuti pubblicati entro il <data>". For images it explains the general rule instead of a date: images no longer referenced are removed within 30 days of upload or, if later, of the removal of their last reference, and images still referenced elsewhere are kept. A photo that loses its last reference during a review on day 29 may therefore be removed up to day 59, so no single image date is promised. A completed receipt attests that the Auth deletion is confirmed and the review is closed, not that every image is destroyed.

**Lost response.** The app asks for the status with its token. Recovery never interprets Auth error codes or depends on the access token's expiry.
- A record in any state gives the corresponding outcome. A record still pending Auth deletion is reported as "deletion in progress", never as "account deleted"; the app keeps its marker, session and draft and asks again at the next start.
- No record means the request may never have arrived. If the requesting session is still usable, the app repeats the authenticated request with the same token. Otherwise it shows the outcome as unconfirmed with the web assistance link.
- A missing record is never treated as a completed deletion.

### Upload authorizations end with the deletion

`prepare-cloudinary-upload` refuses an identity with a deletion record. It checks before signing without any lock, so an invocation that passed the check just before the commit can still sign. Its timestamp is then no later than the commit plus the function's wall-clock limit, and Cloudinary accepts it for one hour after that timestamp.

The deleted identity can no longer reference such a late upload, because submission persistence refuses it. Global deduplication still lets another account upload the same bytes and reference the same `public_id`; that reference is legitimate and keeps the image. A late upload that acquires no other valid reference is an ordinary orphan: the sweep measures age from Cloudinary's `created_at` and removes it on its own deadline.

### One destructive image path with per-image serialization

Only one operator tool destroys `content_submissions/` images. `add_submission_assets` takes one transaction-scoped advisory lock per `public_id`, in `public_id` order, and checks tombstones. The tool takes the same lock. Exact Admin replay returns its existing row before reaching the function. The tool acts only on `content_submissions/<sha256>` IDs of the project's cloud; any other URL is ignored and reported.

**Tool, for each candidate.** In one transaction:
1. Take the lock.
2. Check references in `media` and `submissions_assets` by `public_id`.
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
- after confirmation, the lookup finds no image and the bytes are uploaded again.

Submit still protects references when the marking happens between preparation and submit. Refused public submits keep the draft, and a new submit attempt prepares the photos again. Installed builds show their generic error for both refusals. Another account is blocked only while a destruction is unconfirmed, which the in-run retry keeps short and the report exposes.

### One cleanup job, its deadlines and missed runs

One job runs weekly. Each run takes, in this order:
- **Unconfirmed tombstones**, as described above.
- **Pending Auth deletions** from the deletion records.
- **Unreferenced `content_submissions/` images** whose Cloudinary `created_at` is more than 7 days old.

An account deletion queues no images: its data transaction removes the references, and the third source picks the images up like any other orphan. A weekly run selects candidates; it does not guarantee their destruction. The 7-day threshold therefore leaves room for one skipped run and for retries:

| Case | First attempt, on schedule | First attempt, one run skipped | Declared deadline |
| --- | --- | --- | --- |
| Image uploaded just before an account deletion, or a late upload after it | 14 days after upload | 21 days after upload | 30 days after upload |
| Image older than 7 days that loses its last reference, including through an account deletion | 7 days after the removal | 14 days after the removal | 30 days after the removal |
| Auth deletion interrupted after the data commit | 7 days after the request | 14 days after the request | 30 days after the request |
| Admin receipt older than 7 days and not yet associated | Swept like any unreferenced upload; Save invalidates the retired receipt and uploads the staged bytes again | Same | 30 days after upload |

At least 9 days remain after the latest first attempt. That margin is for recovering a missed or incomplete run and retrying failed operations, not a second promise.

The Privacy Policy states orphan removal as "within 30 days of upload or, if later, of the removal of the last reference". Replaced photos from editorial review use the same job.

**Run record and missed runs.** Each run records one summary row in a private service-role-only table: start, end, mode, whether its Cloudinary listing completed, and counts of destroyed, kept and failed images. Unconfirmed tombstones carry the per-image detail of work still to finish, so the run record holds no per-image rows. A run whose listing did not complete, or that ended with failed destroys or unconfirmed tombstones, is incomplete. A report-only run never counts as a successful cleanup.

Scheduled runs can be delayed or dropped, so missed runs are detected outside the job's own schedule by a Sentry cron monitor. The job checks in at start and at end with its outcome; the monitor's check-in margin and maximum runtime are set so that a missed start, an explicit failure or an overrun alerts the owner within 24 hours of the scheduled time. Check-ins carry only the outcome and the run reference, never user data or asset URLs. Report-only runs check in to a separate Sentry environment, and the production cleanup monitor receives an ok check-in only after a complete destructive run. The owner then starts a manual recovery run within two working days, without waiting for the next week.

**Operator responsibility.** The job, its alert and its report have a named owner, documented in the runbook. The report lists the last successful scan, failed or unconfirmed destroys, Auth deletions pending for more than one day, and review rows overdue or due within the next 8 days. Persistent Cloudinary or Auth failures are escalated by the owner, and automation is reassessed if a declared deadline is missed.

*Alternatives considered:*
- A per-account `public_id` namespace. It removes cross-account sharing, but installed apps reject any other `public_id`, so legacy builds would keep producing global IDs and the tombstones would still be needed.
- A Cloudinary lookup in each writer, or a tombstone written before an unlocked recheck. Both leave a window in which an uncommitted reference is invisible to the destroyer.
- A per-account image queue filled by the data transaction. It would let each request track and confirm its images one by one, but the global scan with a 7-day threshold meets the same deadline with one job and one work source.

### Admin association retry

Exact replay of an existing association still returns it first. A refused new association invalidates only the remote upload receipt, and the editor's normal Save uploads the same staged bytes again. No new orchestration step is added. With the 7-day threshold, an unassociated Admin receipt can be retired while its draft is still open, so destruction is enabled only after a Save with a retired receipt has been verified to upload the staged file again without losing the operator's work.

### Published entries: manual review with minimal evidence, without snapshots

The transaction deletes the submissions, so the current published entry alone cannot tell the operator who the contributor was: an entry naming an organizer, a photographer and a contact address does not say which of them, if any, submitted it. The review row therefore keeps, until it is resolved, only the evidence needed to recognise the contributor's data:
- the published place or event;
- the contributor's declared contact name and email from the submission;
- the `public_id`s of the submission's assets, so the operator knows which photos came from the contributor.

It also holds `requested_at`, its status and the outcome with a short reason. It holds no copy of titles, descriptions or other contributed text. On resolution the evidence columns are cleared in the same update that records the outcome, so a resolved row keeps only the reference, timestamps, outcome and reason. The row is readable only by the service role, and the operator compares the evidence with the current published entry.

*Alternatives considered:* reviewing before the transaction removes the submissions, which would hold the deletion open for operator work; and a full submission snapshot, which keeps far more than the review needs.

The operator removes personal data of the contributor that the entry still carries: the evidenced name or email in title or descriptions, contact details, identifying credits and contributed photos showing the contributor. Names and contacts that do not match the evidence are third-party data and are not removed under this request. The operator works through the existing service-role path, advances `modified_at` and replaces photos under a new `public_id` through the image tool. Then the operator redeploys the website and checks:
- detail and list pages;
- slug;
- social metadata;
- that a renamed entry's old URL is no longer served.

Objective information on places and events, entity identity, legitimate third-party credits and contributed photos without personal data remain. The Terms state that the licence on submitted content survives deletion. The classification of original photos and descriptions is recorded per row as the outcome's reason.

### Web assistance: submitting a request is not identifying the account

The static website route lets anyone submit a request without the app, by writing to `privacy@moliseis.it`, and states the 30-day handling time. Submitting a request does not identify the account to delete: the guest account is pseudonymous, so the action is proportional to the evidence the operator can verify.

| Evidence | Proportional action |
| --- | --- |
| Control of an email address, proved by a challenge | Anonymize the contact name and email of suggestions carrying that address and stop their notifications. The form accepts anyone's address, so nothing else follows from it |
| Verifiable evidence about one suggestion | Manual evaluation limited to that suggestion and to the data the evidence covers. Public details such as title, date and photos only help locate it; the runbook defines which further, non-public evidence justifies acting on it |
| Verifiable proof tied to the guest identity itself | Deletion of the account and its data. No such credential exists in this change; a code issued while the original session is still authenticated is left to a separate change |

- The tool never deletes on email match alone.
- An identity document is not requested routinely: it shows who a person is, not which pseudonymous account is theirs. Under GDPR Articles 11 and 12 the operator may ask for the additional information needed when identification is uncertain.
- When the request cannot be linked to an account, the operator says so and applies the action the evidence supports.
- The reply never reveals other people's data.

### Device state after deletion

In-app deletion applies to the anonymous account. With a permanent session the entry explains this and links to web assistance instead of deleting.

The deletion marker stores the recovery token, the requesting identity and the `clientSubmissionId` of the draft bound to it. The local session and draft are kept until the outcome is confirmed, so an unconfirmed request can still be repeated.

After a confirmed deletion, retirement runs these steps:
1. Clear the persisted draft only while its `clientSubmissionId` still matches the marker.
2. Remove that ID's staged files, checking the `Result` of the staged-asset boundary.
3. Under the shared Auth admission, end the local session only if it is still the requesting session. The SDK removes the local session before contacting the server and tolerates the deleted user's errors.

The marker is closed only after all three steps are confirmed. The existing explicit discard path is not reused here, because it ignores the staged-removal `Result` and rotates the ID anyway. A successor session and its draft are never touched. Unfinished retirement resumes at startup before contribution is available. No identity is created until the next contribution. Favourites and settings are untouched.

## Risks / Trade-offs

- **Auth deletion interrupted or failing after the data commit.** → The record keeps the identity unable to submit or prepare uploads and holds the plain user ID until the deletion is confirmed. A retry or the operator tool completes the deletion, and the tool reports records older than one day. The app shows the deletion as in progress, not as completed, until then.
- **A submit refused during a destruction.** → The draft is kept and a later attempt succeeds once the destroy is confirmed. Installed builds show a generic error. Per-image locks add a short wait only when the same image is being processed.
- **Recovery token exposure.** Anyone holding it learns only the deletion state. → It is random, sent only in a request body, stored as a digest and expires with the receipt.
- **Late uploads.** An authorization issued just before the commit can still upload for about one hour. → The deleted identity cannot reference it; unless another account legitimately references the same bytes, the sweep removes it within 30 days of its upload.
- **Residual provider data.** `auth.audit_log_entries`, function logs, Brevo and Sentry keep data until provider expiry. → This is declared in the Privacy Policy.
- **Lost identities.** Reinstalling, clearing app data or signing in as Admin leaves an earlier guest unreachable in-app. → Assistance can anonymize contacts by verified email and act on a suggestion the evidence covers. Without a proof tied to the guest identity, the account itself may stay undeleted; the operator tells the requester so.
- **Missed or late runs.** Scheduled runs can be delayed or dropped. → The 7-day threshold leaves 9 days after the latest first attempt, the Sentry cron monitor alerts within 24 hours of a missed, failed or overrunning run, and a manual recovery run follows within two working days.
- **No per-request image confirmation.** → The app states the review deadline and the general image rule instead of a completion it cannot know.
- **Plain user ID in the record.** It is personal data held after the deletion request. → It is service-role-only, needed to finish the requested deletion, and cleared as soon as Auth deletion is confirmed.
- **Client-coupled `public_id`.** The client contract fixes the global ID format. → Recorded as technical debt; a server-assigned ID in a future protocol version would allow a per-account namespace.

## Migration Plan

Nothing public changes until one go-live day; everything before it is invisible preparation.

**Preparation.**
1. `guest-identity-lifecycle` (#61) is merged; release it in the same app version or earlier.
2. Deploy the migration (operation, record, review queue, tombstones, run record, RPC checks), the preparation checks, the `asset_id` deletion helper and the Edge Function. Installed apps are unaffected apart from the refusals described above.
3. Run the cleanup job in production in report-only mode, checking in to a separate Sentry environment. Pass the Cloudinary feasibility checks of task 1.0 and prove that a missed start, an incomplete scan and an overrun each alert the owner.
4. Submit the app version with the Settings action and the Admin retry for store review with manual release (App Store manual release, Google Play managed publishing). Operators use the same build through TestFlight or the internal testing track, and the Admin retry is verified after a restart there (task 3.3).
5. Enable destruction once steps 3 and 4 hold and complete a first full pass in production to clear the backlog of orphans. This changes nothing public and may happen days before go-live.

**Go-live, on one day, in this order.**
6. Publish the TASK-61 website texts (assistance route, Terms, Privacy Policy) and verify them signed out.
7. Release the approved app version in both stores.
8. Update the store declarations.

The TASK-60 §11 text is independent and ships when its own release requires it. Until go-live, §20 describes only the channels already active, so it presents neither «Elimina i miei dati» nor the image deadlines as available.

To roll back before step 7, do not release the app and return the job to report-only mode. After step 7, a corrective app release is needed to hide the action. Completed deletions and redactions are irreversible.
