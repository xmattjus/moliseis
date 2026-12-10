# Design

## Context

- **Where the account's personal data live.** The data sit in `content_submissions` (`user_email`, `user_name`, free text, Brevo delivery fields), `submissions_assets`, `submission_rate_limits` and `auth.users`.
  - `content_submissions.user_id` and `submission_rate_limits.user_id` reference `auth.users` with no delete action.
  - `submissions_assets` cascades from its submission.
  - `user_email` is free contact text. Ownership comes only from `user_id`.
- **What promotion copies.** Catalog fields and asset URLs go into `places`, `events` and `media`. Promotion records `promoted_place_id` and `promoted_event_id` on the submission and never writes `media.author`.
- **Existing locks.** The submit RPC locks the account's quota row `for update`. Promotion locks the source submission row.
- **Auth checks.** `submit-content` and `prepare-cloudinary-upload` verify callers with Auth `getUser()`.
- **Cloudinary naming.** The server signs every app upload as `content_submissions/<sha256>` with `overwrite=false`.
  - Promoted media and Admin uploads share that prefix. Imports use random IDs outside it.
  - Public submit checks only the URL structure. The delivery URL carries the upload version.
  - The upload preset is signed and carries no relevant configuration. Account backups are disabled.
- **Upload timing.** The public app uploads during submit. The Admin editor persists an upload receipt before association, and Admin drafts never expire.
- **Anonymous access.** Catalog tables and `get_content_sync_cursor` are readable by `anon`, and no RPC is granted only to `authenticated`. Only `prepare-cloudinary-upload` and `submit-content` need a user. Today, bootstrap and Admin logout create an anonymous session that serves only those two calls; a startup failure is logged and leaves the submit to fail with 401.
- **Static website.** The website is a static build. Slugs derive from `name`, and titles feed social metadata.

## Goals / Non-Goals

**Goals.**
- Truthful in-app deletion that the app can retry.
- No lost review work under concurrent promotion.
- No destroyed image left behind a live reference.
- Residual work tracked against a deadline set from the request.
- Shared logic between app and assistance, limited to what the proof covers.

**Non-Goals.**
- A general workflow engine.
- Fencing of Admin edits or promotion beyond the existing locks.
- Automated catalog redaction or an Admin catalog editor.
- Author attribution.
- Deletion of contributions or accounts on email evidence alone.

## Decisions

### One transaction records work and removes source rows

A `security definer` operation, executable only by the service role, takes the account ID and runs these steps in one transaction:
1. Refuse non-anonymous users.
2. Create the quota row if missing and lock it, exactly as submit does, then lock the account's submissions `for update` as promotion does. A brand-new guest's first submit therefore serializes on the same row: either it commits first and its suggestion is seen, or it checks the deletion record after the lock and is refused.
3. From those final rows, insert into the private review queue every promoted place or event with a minimal snapshot: the suggestion's name, description, rich description and asset `public_id`s.
4. Insert the account's asset `public_id`s into the image queue.
5. Delete the submissions, whose asset rows cascade, and the quota row.

The same transaction inserts a service-role-only deletion record holding a SHA-256 hash of the user ID and `requested_at`, marked as pending Auth deletion. From that commit on, submission persistence refuses the identity, so no new suggestion can block the Auth deletion. Every queued row references the deletion record. A promotion that committed first is seen in the final row. One waiting on the lock finds no submission afterwards. Foreign keys stay `RESTRICT`, so staff and importer accounts cannot lose their suggestions through a dashboard deletion.

*Alternative considered:* `ON DELETE CASCADE`. It is atomic, but it loses review work raced by promotion and extends to staff and importer accounts.

### Edge operation and outcomes

An authenticated Edge Function, reusing the `submit-content` authentication, accepts no account identifier. It runs the transaction, which is idempotent, then calls the Auth Admin hard delete and marks the record as Auth-deleted. The record is removed only when all its queued work has closed, at most 30 days after the request. Because submissions are refused once the record exists, the restrictive foreign keys cannot block the Auth deletion.

If the process stops after the commit, the record stays. Retrying the function, or the operator tool described below, completes the Auth deletion without the app. The tool reports pending Auth deletions older than one day.

The response states two facts: `account_deleted`, and the presence and deadline of cleanup work. The app shows "Account eliminato" together with "pulizia in corso entro il <data>" when work is pending. It never shows a single "completed" for both.

**Lost response.** The app persists a "deletion requested" marker and keeps the original access token. Retrying with that token returns `account_deleted` when Auth reports that the validly signed token's user no longer exists, together with the pending-work deadline found through the deletion record for the token's `sub`. Once the record is gone, nothing is pending and the retry returns `account_deleted` alone. Pending work stays tracked server-side whatever happens to the token. An expired token yields "unconfirmed" with the web assistance link.

### One destructive image path with per-image serialization

Only one operator tool destroys `content_submissions/` images. Every submission-asset insertion already goes through `add_submission_assets`: the public submit RPC, the Admin staged association and the Admin «Aggiungi foto» path through `addAsset`. That function takes one transaction-scoped advisory lock per `public_id`, in `public_id` order, and checks tombstones. The tool takes the same lock. Exact Admin replay returns its existing row before reaching the function.

**Tool, for each candidate.** In one transaction:
1. Take the lock.
2. Check references in `media` and `submissions_assets` by `public_id`.
3. Drop the candidate if it is referenced. Otherwise insert a tombstone recording the selected instance's `asset_id` and URL version, with destruction unconfirmed.
4. Commit.

The tombstone records the immutable Cloudinary `asset_id` selected for cleanup. Only after that commit does the tool destroy the image by that `asset_id` with `invalidate`, extending the existing Upload API destroy helper. The Admin API is not used, because its invalidation needs enabling by Cloudinary support. The tool then marks the tombstone's destruction as confirmed. A retry after a lost response therefore cannot remove a later upload that reused the same `public_id`.

**Insertion.** Under the same lock, `add_submission_assets` refuses every version of a `public_id` whose tombstone is unconfirmed. After confirmation it refuses only versions not newer than the destroyed instance's version. A re-upload in the same second as the marking is therefore accepted once the destroy is confirmed, and a caller-supplied future version cannot pass during the pending window. A forged future version after confirmation stays the accepted risk of structural-only URL validation: it points to no image and grants no deletion.

Either order is therefore safe:
- A writer that commits first is seen by the check.
- A tombstone that commits first makes the writer refuse.
- A fresh upload of the same bytes after the confirmed destroy gets a newer version and is accepted.

Refused public submits map to an existing failure, which the client already retries. Retrying after the destroy re-uploads through the existing duplicate lookup.

**Candidates.**
- Image-queue entries, due by their request deadline.
- Unreferenced `content_submissions/` images older than 23 days, so a weekly run keeps any orphan under 30 days.

Replaced photos from editorial review use the same tool. The tool reports overdue entries and closes a queue row only after the destroy is confirmed. The assumption that the URL version is the upload timestamp is verified before release.

*Alternative considered:* a Cloudinary lookup in each writer, or a tombstone written before an unlocked recheck. Both leave a window in which an uncommitted reference is invisible to the destroyer.

### Admin association retry

Exact replay of an existing association still returns it first. A refused new association invalidates only the remote upload receipt, and the editor's normal Save uploads the same staged bytes again. No new orchestration step is added.

### Published entries: manual review with minimal context

The queue snapshot lets the operator tell the contributor's material apart from organizers or third-party credits. It is readable only by the service role and is deleted when the row is resolved, or after 30 days.

The operator corrects identifying title, descriptions, `media.description`, `media.author` and photos through the existing service-role path. The operator advances `modified_at` and replaces photos under a new `public_id` through the image tool. Then the operator redeploys the website and checks:
- detail and list pages;
- slug;
- social metadata;
- that a renamed entry's old URL is no longer served.

Factual content, entity identity, legitimate third-party credits and non-identifying contributed photos remain. The Terms state that the licence on submitted content survives deletion.

### Web assistance locates data, it does not prove ownership

The static website route explains how to write to `privacy@moliseis.it` and the 30-day handling time. After a challenge proves control of an address, the assistance tool anonymizes the contact name and email of suggestions carrying that address and stops their notifications.
- Deleting those contributions or an account requires further proof of authorship that covers that scope, evaluated by the operator.
- The tool never deletes on email match alone.
- The reply explains the outcome without revealing other data.

### Lazy guest identity bound to the public attempt

Bootstrap and Admin logout stop creating anonymous sessions. The shared upload and submit transport never creates a session, so Admin uploads keep using the Admin session and never fall back to a guest.

**Starting a public attempt.** A domain-facing guest-session operation runs at the entry of each public submit attempt, before the first upload or before a submit without photos:
- with no session, it signs in anonymously and reports a failure as an expected, retryable error that keeps the draft;
- with an existing session, including a permanent staff session, it reuses it as today. Public contribution stays available to staff who left the Workspace without logging out.

**One session-changing operation at a time.** The existing Auth admission (today the `AdminAuthViewModel` reservation behind `canLogin`, `requestLogin` and `requestLogout`) is extended to guest sign-in. Its reservation moves into an application-scoped boundary on the shared Supabase client, reserved by Admin login, Admin logout, guest sign-in and the local session end after deletion. A rejected login keeps its single reservation until its cleanup completes; cleanup never acquires a second one. The Admin ViewModel keeps its commands, feedback and editorial authority. While any of these operations is admitted, the others are refused; a refused guest sign-in reports an expected, retryable failure.

**Binding the attempt.** The attempt captures the identity and session it started with and records the identity next to the draft's client submission ID, across restarts. Each remote request of the attempt, upload preparation and submit, carries that session's access token explicitly. In the installed `supabase` 2.16.2 the HTTP client still reads the current session before sending and keeps an explicit `Authorization` header, so a failed refresh of a successor session can abort the request before sending. HTTP-boundary tests pin both the bearer actually sent and that abort. A token refresh is accepted only for the same identity. If the current identity differs, or the bound session can no longer be refreshed, the attempt stops with an expected error before sending anything, and the draft is kept. Idempotency by user and client submission ID is therefore preserved.

**Leaving a draft bound to an unavailable identity.** Only in that case, the form offers an explicit "discard and start a new suggestion" action through the existing explicit discard boundary (`requestClear`, currently unwired). The action explains that the earlier submission may already have arrived. Only that choice creates a new client submission ID. The ordinary "Scarta ed esci" restoring the checkpoint is unchanged.

*Alternatives considered:* keeping startup creation with a deletion marker, which keeps an account for every installation that never contributes; and creating the session inside the shared repository, which changes the Admin upload path.

### Device state after deletion

In-app deletion applies to the anonymous account. With a permanent session the entry explains this and links to web assistance instead of deleting.

After `account_deleted`, the Settings command persists a retirement marker naming the deleted identity and the `clientSubmissionId` of the draft bound to it. Retirement then runs these steps:
1. Clear the persisted draft only while its `clientSubmissionId` still matches the marker.
2. Remove that ID's staged files, checking the `Result` of the staged-asset boundary.
3. Under the Auth admission, end the local session only if it is still the requesting session.

The marker is closed only after all three steps are confirmed. The existing explicit discard path is not reused here, because it ignores the staged-removal `Result` and rotates the ID anyway; its own behaviour is unchanged. A successor session and its draft are never touched. Unfinished retirement resumes at startup before contribution is available. Nothing creates a new identity until the next contribution. Favourites and settings are untouched.

## Risks / Trade-offs

- **Auth deletion interrupted or failing after the data commit.** → The pending record keeps the identity unable to submit. A retry or the operator tool completes the deletion, and the tool reports records older than one day.
- **A public submit refused by a tombstone.** → The existing retry succeeds once the destroy completes. Per-image locks add a short wait only when the same image is being processed.
- **Residual provider data.** `auth.audit_log_entries`, function logs, Brevo and Sentry keep data until provider expiry. → This is declared in the Privacy Policy.
- **Lost identities.** Reinstalling, clearing app data or signing in as Admin leaves an earlier guest unreachable in-app. → Assistance can anonymize contacts by verified email. Deleting such an account needs proof of authorship.
- **Operator lag.** → Queues carry deadlines, the tool reports overdue work, and automation is reassessed if deadlines are missed.

## Migration Plan

1. Deploy the migration (operation, queues, tombstones, RPC checks), the `asset_id` deletion helper and the Edge Function. Legacy apps are unaffected.
2. Run the image tool in report-only mode on production, review its candidates, then enable destruction.
3. Deploy the website route, Terms and Privacy Policy together with the TASK-60 §11 text, and verify them signed out.
4. Update the store declarations.
5. Release the app with the Settings action, lazy guest creation, the Admin logout change and the Admin retry.

Between steps 3 and 5 the policy describes an in-app action that is not yet released; the web assistance path covers that interval.

To roll back, hide the action. Completed deletions and redactions are irreversible.
