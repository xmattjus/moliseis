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
2. Lock the quota row as submit does, then the account's submissions `for update` as promotion does.
3. From those final rows, insert into the private review queue every promoted place or event with a minimal snapshot: the suggestion's name, description, rich description and asset `public_id`s.
4. Insert the account's asset `public_id`s into the image queue.
5. Delete the submissions, whose asset rows cascade, and the quota row.

Every queued row carries `requested_at`. A promotion that committed first is seen in the final row. One waiting on the lock finds no submission afterwards. Foreign keys stay `RESTRICT`, so staff and importer accounts cannot lose their suggestions through a dashboard deletion.

*Alternative considered:* `ON DELETE CASCADE`. It is atomic, but it loses review work raced by promotion and extends to staff and importer accounts.

### Edge operation and outcomes

An authenticated Edge Function, reusing the `submit-content` authentication, accepts no account identifier. It runs the transaction and then calls the Auth Admin hard delete. If a submit committed between the two steps, the restrictive foreign key fails the Auth delete, and the function reruns the transaction a bounded number of times.

The response states two facts: `account_deleted`, and the presence and deadline of cleanup work. The app shows "Account eliminato" together with "pulizia in corso entro il <data>" when work is pending. It never shows a single "completed" for both.

**Lost response.** The app persists a "deletion requested" marker and keeps the original access token. Retrying with that token returns `account_deleted` when Auth reports that the validly signed token's user no longer exists. Pending work stays tracked server-side whatever happens to the token. An expired token yields "unconfirmed" with the web assistance link.

### One destructive image path with tombstones

Only one operator tool destroys `content_submissions/` images. For each candidate it runs four steps:
1. Insert a tombstone with the `public_id` and its marking instant, and commit.
2. Recheck references in `media` and `submissions_assets` by `public_id`.
3. If the image is referenced, delete the tombstone and drop the candidate.
4. Otherwise destroy the image with signed CDN invalidation and keep the tombstone.

The public submit RPC and the Admin association RPC refuse, inside their insert transaction, an asset whose URL version is not newer than an existing tombstone for its `public_id`.
- A reference committed before marking is seen by the recheck.
- A later reference to the old upload is refused.
- A fresh upload of the same bytes gets a newer version and is accepted.

Refused public submits map to an existing failure, which the client already retries. Retrying after the destroy re-uploads through the existing duplicate lookup.

**Candidates.**
- Image-queue entries, due by their request deadline.
- Unreferenced `content_submissions/` images older than 23 days, so a weekly run keeps any orphan under 30 days.

Replaced photos from editorial review use the same tool. The tool reports overdue entries and closes a queue row only after the destroy is confirmed. The assumption that the URL version is the upload timestamp is verified before release.

*Alternative considered:* a Cloudinary lookup in each writer. It leaves a check-then-destroy window open.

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

### Lazy guest identity

Bootstrap and Admin logout stop creating anonymous sessions. The public submission repository ensures an anonymous session immediately before its first remote call, upload preparation or submit, using the existing helper. Retries reuse the persisted session, so idempotency by user and client submission ID is unchanged. A sign-in failure becomes an expected, retryable submit failure that keeps the draft. Existing installations keep their stored session. Admin logout and rejected-login cleanup end with no session.

*Alternative considered:* keeping startup creation and suppressing it after deletion with a marker. It keeps an account for every installation that never contributes and adds a deletion-specific bootstrap branch.

### Device state after deletion

After `account_deleted`, the Settings command discards the public draft and staged files through the existing explicit discard boundary and ends the local session. Nothing creates a new identity until the next contribution. A persisted marker only records unfinished local cleanup, which resumes at startup before contribution is available. Favourites and settings are untouched.

## Risks / Trade-offs

- **Retirement transaction committed but Auth delete fails repeatedly.** → The identity remains without data and the app shows the deletion as unconfirmed. The retry is idempotent.
- **A public submit fails while a tombstone is being processed.** → The existing retry succeeds once the destroy completes.
- **Residual provider data.** `auth.audit_log_entries`, function logs, Brevo and Sentry keep data until provider expiry. → This is declared in the Privacy Policy.
- **Lost identities.** Reinstalling, clearing app data or signing in as Admin leaves an earlier guest unreachable in-app. → Assistance can anonymize contacts by verified email. Deleting such an account needs proof of authorship.
- **Operator lag.** → Queues carry deadlines, the tool reports overdue work, and automation is reassessed if deadlines are missed.

## Migration Plan

1. Deploy the migration (operation, queues, tombstones, RPC checks), the invalidating destroy helper and the Edge Function. Legacy apps are unaffected.
2. Run the image tool in report-only mode on production, review its candidates, then enable destruction.
3. Release the app with the Settings action, lazy guest creation, the Admin logout change and the Admin retry.
4. Deploy the website route, Terms and Privacy Policy together with the TASK-60 §11 text, then update the store declarations.

To roll back, hide the action. Completed deletions and redactions are irreversible.
