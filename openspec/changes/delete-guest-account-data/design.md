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
- **Identity lifecycle.** This change depends on `lazy-guest-identity`: the app creates an anonymous account only at the first contribution, and session-changing operations share one Auth admission.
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

## Decisions

### One transaction records work and removes source rows

A `security definer` operation, executable only by the service role, takes the account ID and the digest of a recovery token, and runs these steps in one transaction:
1. Refuse non-anonymous users.
2. Create the quota row if missing and lock it, exactly as submit does, then lock the account's submissions `for update` as promotion does. A brand-new guest's first submit therefore serializes on the same row: either it commits first and its suggestion is seen, or it checks the deletion record after the lock and is refused.
3. From those final rows, insert into the private review queue a reference to every promoted place or event.
4. Insert the `public_id` of every asset of those rows into the image queue, whoever uploaded it.
5. Delete the submissions, whose asset rows cascade, and the quota row.
6. Insert the deletion record.

A promotion that committed first is seen in the final row. One waiting on the lock finds no submission afterwards. Foreign keys stay `RESTRICT`, so staff and importer accounts cannot lose their suggestions through a dashboard deletion.

Repeating the operation for an account that already has a record changes nothing and returns that record.

*Alternative considered:* `ON DELETE CASCADE`. It is atomic, but it loses review work raced by promotion and extends to staff and importer accounts.

### The deletion record and its lifecycle

The record is readable only by the service role. It holds:
- a SHA-256 digest of the user ID, used to refuse the identity and to make the operation idempotent;
- the SHA-256 digest of the recovery token;
- `requested_at`, `auth_deleted_at` and `completed_at`.

Every queued row references it. While the record exists, submission persistence and upload preparation refuse the identity.

States:
1. **Pending Auth deletion** from the data commit until the Auth Admin hard delete is confirmed.
2. **Cleanup pending** while any image or review row is open.
3. **Completed** once Auth deletion is confirmed and every queued row is closed; `completed_at` is set.

A completed record keeps only the token digest, `requested_at` and `completed_at` as a receipt, and is deleted 30 days after `completed_at`. A record is never deleted before it is completed, so the identity block and operator recovery survive any failure of the Auth deletion.

### Edge operation and recovery token

Before calling, the app generates a recovery token of 32 random bytes and persists it in its deletion marker. The token travels only in the request body, is never logged, and the server stores only its digest.

The authenticated Edge Function, reusing the `submit-content` authentication, accepts no account identifier. It runs the transaction, then calls the Auth Admin hard delete and records `auth_deleted_at`. Because submissions are refused once the record exists, the restrictive foreign keys cannot block the Auth deletion. If the process stops after the commit, a retry or the operator tool completes the Auth deletion without the app. The tool reports records pending Auth deletion for more than one day.

The same function answers an unauthenticated status request carrying only the recovery token. It returns the record's state and the cleanup deadline, and nothing that identifies the account. The token authorizes nothing else: it cannot start, resume or alter a deletion.

| Operation | Authority |
| --- | --- |
| Start or repeat a deletion | Verified anonymous session |
| Read the outcome of a recorded deletion | Recovery token |
| Resume Auth deletion or cleanup | Service role, through the operator tool |

**Outcomes.** The response states two facts: whether the account is deleted, and the presence and deadline of cleanup work. The app shows "Account eliminato" together with "pulizia in corso entro il <data>" when work is pending. It never shows a single "completed" for both.

**Lost response.** The app asks for the status with its token. Recovery never interprets Auth error codes or depends on the access token's expiry.
- A record in any state gives the corresponding outcome.
- No record means the request may never have arrived. If the requesting session is still usable, the app repeats the authenticated request with the same token. Otherwise it shows the outcome as unconfirmed with the web assistance link.
- A missing record is never treated as a completed deletion.

### Upload authorizations end with the deletion

`prepare-cloudinary-upload` refuses an identity with a deletion record. It checks before signing without any lock, so an invocation that passed the check just before the commit can still sign. Its timestamp is then no later than the commit plus the function's wall-clock limit, and Cloudinary accepts it for one hour after that timestamp.

Such a late upload is referenced by nothing: the identity can no longer submit. The orphan sweep measures age from Cloudinary's `created_at`, so it removes the late upload on its own deadline.

### One destructive image path with per-image serialization

Only one operator tool destroys `content_submissions/` images. `add_submission_assets` takes one transaction-scoped advisory lock per `public_id`, in `public_id` order, and checks tombstones. The tool takes the same lock. Exact Admin replay returns its existing row before reaching the function. The tool acts only on `content_submissions/<sha256>` IDs of the project's cloud; any other URL is ignored and reported.

**Tool, for each candidate.** In one transaction:
1. Take the lock.
2. Check references in `media` and `submissions_assets` by `public_id`.
3. Drop the candidate if it is referenced. Otherwise insert a tombstone recording the selected instance's `asset_id` and URL version, with destruction unconfirmed.
4. Commit.

Only after that commit does the tool destroy the image by that `asset_id` with `invalidate`, extending the existing Upload API destroy helper. The Admin API is used only to list and look up resources; destruction and invalidation use the Upload API, because Admin API invalidation needs enabling by Cloudinary support. The tool then marks the tombstone's destruction as confirmed. A retry after a lost response cannot remove a later upload that reused the same `public_id`.

A failed destroy is retried with backoff within the same run. Before retrying, the tool looks up the `asset_id`: an instance that no longer exists confirms the tombstone. The tool reports tombstones that stay unconfirmed at the end of a run.

**Insertion.** Under the same lock, `add_submission_assets` refuses every version of a `public_id` whose tombstone is unconfirmed. After confirmation it refuses only versions not newer than the destroyed instance's version. A re-upload in the same second as the marking is therefore accepted once the destroy is confirmed, and a caller-supplied future version cannot pass during the pending window. A forged future version after confirmation stays the accepted risk of structural URL validation: it points to no image and grants no deletion.

Either order is therefore safe:
- A writer that commits first is seen by the check.
- A tombstone that commits first makes the writer refuse.
- A fresh upload of the same bytes after the confirmed destroy gets a newer version and is accepted.

**Preparation.** `prepare-cloudinary-upload` also consults tombstones, because its duplicate lookup would otherwise return the image being retired:
- with an unconfirmed tombstone, it returns a distinct retryable error and no URL;
- after confirmation, the lookup finds no image and the bytes are uploaded again.

Submit still protects references when the marking happens between preparation and submit. Refused public submits keep the draft, and a new submit attempt prepares the photos again. Installed builds show their generic error for both refusals. Another account is blocked only while a destruction is unconfirmed, which the in-run retry keeps short and the report exposes.

### Candidates and deadlines

The tool runs weekly and takes:
- **Image-queue entries**, due 30 days after their request. A queued image still referenced elsewhere is kept and its row closed.
- **Unreferenced `content_submissions/` images** whose Cloudinary `created_at` is more than 22 days old.

Each case therefore has a deadline from its own event:

| Case | Deadline |
| --- | --- |
| Image recorded by an account deletion | 30 days after the request |
| Upload never referenced, including a late upload after a deletion | 29 days after upload |
| Image that loses its last reference after day 22 | 7 days after the reference is removed |
| Admin receipt older than 22 days and not yet associated | Swept like any unreferenced upload; the Admin retry uploads it again |

The Privacy Policy states orphan removal as "within 30 days of upload or, if later, of the removal of the last reference". Replaced photos from editorial review use the same tool. The tool reports overdue entries and closes a queue row only after the destroy is confirmed or the image is kept. The assumption that the URL version is the upload timestamp is verified before the tool is enabled.

*Alternatives considered:*
- A per-account `public_id` namespace. It removes cross-account sharing, but installed apps reject any other `public_id`, so legacy builds would keep producing global IDs and the tombstones would still be needed.
- A Cloudinary lookup in each writer, or a tombstone written before an unlocked recheck. Both leave a window in which an uncommitted reference is invisible to the destroyer.

### Admin association retry

Exact replay of an existing association still returns it first. A refused new association invalidates only the remote upload receipt, and the editor's normal Save uploads the same staged bytes again. No new orchestration step is added.

### Published entries: manual review without snapshots

A review row holds only the published place or event, `requested_at`, its status and the outcome with a short reason. The operator examines the current published entry directly, and the row is readable only by the service role.

The operator removes personal data of the contributor that the entry still carries: names in title or descriptions, contact details, identifying credits and photos showing the contributor. The operator works through the existing service-role path, advances `modified_at` and replaces photos under a new `public_id` through the image tool. Then the operator redeploys the website and checks:
- detail and list pages;
- slug;
- social metadata;
- that a renamed entry's old URL is no longer served.

Objective information on places and events, entity identity, legitimate third-party credits and contributed photos without personal data remain. The Terms state that the licence on submitted content survives deletion. The classification of original photos and descriptions is recorded per row as the outcome's reason.

### Web assistance locates data, it does not prove ownership

The static website route explains how to write to `privacy@moliseis.it` and the 30-day handling time. After a challenge proves control of an address, the assistance tool anonymizes the contact name and email of suggestions carrying that address and stops their notifications.
- Deleting those contributions or an account requires further proof of authorship that covers that scope, evaluated by the operator.
- The tool never deletes on email match alone.
- The reply explains the outcome without revealing other data.

### Device state after deletion

In-app deletion applies to the anonymous account. With a permanent session the entry explains this and links to web assistance instead of deleting.

The deletion marker stores the recovery token, the requesting identity and the `clientSubmissionId` of the draft bound to it. The local session and draft are kept until the outcome is confirmed, so an unconfirmed request can still be repeated.

After a confirmed deletion, retirement runs these steps:
1. Clear the persisted draft only while its `clientSubmissionId` still matches the marker.
2. Remove that ID's staged files, checking the `Result` of the staged-asset boundary.
3. Under the shared Auth admission, end the local session only if it is still the requesting session. The SDK removes the local session before contacting the server and tolerates the deleted user's errors.

The marker is closed only after all three steps are confirmed. The existing explicit discard path is not reused here, because it ignores the staged-removal `Result` and rotates the ID anyway. A successor session and its draft are never touched. Unfinished retirement resumes at startup before contribution is available. No identity is created until the next contribution. Favourites and settings are untouched.

## Risks / Trade-offs

- **Auth deletion interrupted or failing after the data commit.** → The record keeps the identity unable to submit or prepare uploads. A retry or the operator tool completes the deletion, and the tool reports records older than one day.
- **A submit refused during a destruction.** → The draft is kept and a later attempt succeeds once the destroy is confirmed. Installed builds show a generic error. Per-image locks add a short wait only when the same image is being processed.
- **Recovery token exposure.** Anyone holding it learns only the deletion state. → It is random, sent only in a request body, stored as a digest and expires with the receipt.
- **Late uploads.** An authorization issued just before the commit can still upload for about one hour. → The sweep removes it within 29 days of its upload.
- **Residual provider data.** `auth.audit_log_entries`, function logs, Brevo and Sentry keep data until provider expiry. → This is declared in the Privacy Policy.
- **Lost identities.** Reinstalling, clearing app data or signing in as Admin leaves an earlier guest unreachable in-app. → Assistance can anonymize contacts by verified email. Deleting such an account needs proof of authorship.
- **Operator lag.** → Queues carry deadlines, the tool reports overdue work, and automation is reassessed if deadlines are missed.
- **Client-coupled `public_id`.** The client contract fixes the global ID format. → Recorded as technical debt; a server-assigned ID in a future protocol version would allow a per-account namespace.

## Migration Plan

1. Merge and release `lazy-guest-identity` in the same app version or earlier.
2. Deploy the migration (operation, record, queues, tombstones, RPC checks), the preparation checks, the `asset_id` deletion helper and the Edge Function. Installed apps are unaffected apart from the refusals described above.
3. Run the image tool in report-only mode on production, review its candidates, then enable destruction.
4. Deploy the website route, Terms and Privacy Policy together with the TASK-60 §11 text, and verify them signed out.
5. Update the store declarations.
6. Release the app with the Settings action and the Admin retry.

Between steps 4 and 6 the policy describes an in-app action that is not yet released; the web assistance path covers that interval.

To roll back, hide the action. Completed deletions and redactions are irreversible.
