# Design

## Context

- **Where the personal data lives.** The account's personal data sit in `content_submissions` (`user_email`, `user_name`, free text, Brevo delivery fields), `submissions_assets`, `submission_rate_limits` and `auth.users`.
  - `content_submissions.user_id` and `submission_rate_limits.user_id` reference `auth.users` with no delete action, so they block deletion today.
  - `submissions_assets` already cascades from its submission.
  - Promotion copies only catalog fields and asset URLs into `places`, `events` and `media`. It records `promoted_place_id` and `promoted_event_id` on the submission and never writes `media.author`.
- **Existing locks.** The submit RPC locks the account's quota row `for update`. Promotion locks the source submission row.
- **Token checks.** `submit-content` and `prepare-cloudinary-upload` verify the caller with Auth `getUser()`, so a deleted user's token stops authorizing writes immediately.
- **Cloudinary naming.** The server fixes every app upload's `public_id` as `content_submissions/<sha256>` inside the signed fields, with `overwrite=false`.
  - The public submit accepts only URLs under that prefix.
  - Promoted catalog media and Admin uploads share the prefix.
  - External imports use random IDs outside it.
  - Tags and context are client supplied and unused.
  - The upload preset is signed and carries no relevant configuration. Account backups are disabled.
- **Upload timing.** The public app uploads only during submit. The Admin editor persists an upload receipt before association. Admin drafts never expire, and association does not check that the image exists.
- **Copies outside the database.** The website is a static build from the catalog, so a catalog correction needs a redeploy. Legal copy describing deletion already exists on the website release branch.

## Goals / Non-Goals

**Goals.**
- Immediate, truthful in-app deletion that the app can retry.
- One deletion routine shared by the app and assisted requests.
- No new coordination layer where Postgres and Auth already serialize the work.
- Declared, bounded residual retention.

**Non-Goals.**
- A durable deletion-request workflow, receipts or status endpoint.
- Fencing of Admin or promotion writes.
- An upload-preparation ledger or per-asset claims.
- Automated catalog redaction or an Admin catalog editor.
- Author attribution.
- Deletion of guest identities the requester cannot be linked to.

## Decisions

### Cascade from Auth deletion is the atomic unit

Add `ON DELETE CASCADE` to the two user foreign keys. Deleting the Auth user then removes the account, its suggestions in every status, their asset rows and its quota record in one transaction.

- A concurrent promotion holds the submission lock, so deletion waits and removes the promoted suggestion afterwards. The catalog rows stay.
- A concurrent submit either commits first and is deleted with the account, or fails on the foreign key without partial writes.
- Later requests with the old token fail at `getUser()`.

*Alternative considered:* a private request record with fencing at submit, upload preparation and Admin mutation boundaries. It adds lock ordering across every writer to reproduce what the database transaction already guarantees.

### Synchronous, idempotent deletion Edge Function

A new authenticated function accepts no account identifier and serves only callers whose verified user is anonymous. It runs four steps:
1. Read the account's promoted place and event IDs and the `public_id`s of its asset URLs that `media` does not reference.
2. Insert the promoted IDs into the review queue.
3. Call the Auth Admin hard delete.
4. Recheck each collected `public_id` against `media` and `submissions_assets`, then destroy the still-unreferenced images with CDN invalidation.

The function reports `deleted` once Auth deletion has succeeded. Image destroy failures are logged and left to the periodic cleanup; they do not turn a completed account deletion into an error.

**Lost response.** The app persists a local "deletion requested" marker and keeps the access token of the original request. A retry with that token gets `deleted` when Auth reports that the validly signed token's user no longer exists.
- If the token has also expired, the app reports the outcome as unconfirmed and points to web assistance.
- The app never reports success without a `deleted` response.

*Alternative considered:* a receipt-based status path. It needs protected device storage, a new package and an unauthenticated endpoint, all to cover a window that the retry above already covers.

**Ordering.** The review queue holds only catalog IDs and timestamps. It is written before the Auth deletion so a failure there leaves the account intact and retryable.
- A failure after the deletion leaves nothing personal behind.
- If the function dies between queueing and deletion, the retry deletes the account. The duplicate queue rows are harmless.

### Admins, importer and manual deletion

The function refuses non-anonymous callers, so staff accounts and the external-event importer never enter this path. The cascade also applies to a manual deletion in the Supabase dashboard. The operational runbook forbids deleting the importer or staff accounts that own suggestions.

### Cloudinary cleanup

The `content_submissions/` prefix identifies app uploads. Ownership comes only from `submissions_assets` rows, and references are compared by `public_id`, ignoring version and extension. The destroy helper gains signed CDN invalidation.

A periodic cleanup tool, run by the operator at least weekly and later schedulable, lists images under the prefix. It destroys those older than 30 days that neither `media` nor `submissions_assets` reference. It replaces any per-account tracking of uploads that were never submitted, and it also removes historical orphans.

*Alternative considered:* a server-side tag per guest. Ownership of a content-addressed image is shared by design, so a tag would add bookkeeping without removing the reference check.

### Admin association verifies the remote image

Exact replay still returns an existing association first. Only a new association looks the image up with the existing Cloudinary lookup and refuses a missing one with a distinct error. The Admin editor treats that error as retiring the upload receipt, not the staged bytes, and uploads the image again. This makes the 30-day cleanup safe for Admin drafts of any age.

### Published entries: queued manual review

An operator reviews each queued place or event within 30 days and resolves it.
- **Redact:** identifying text in plain and rich descriptions, `media.description` and `media.author`.
- **Replace or remove:** photos that identify the person.
- **Keep:** factual fields, entity identity and non-identifying contributed photos. The Terms state that the licence on submitted content survives deletion of the technical identity.

Corrections use the service-role path the operator already has. They also advance `modified_at` explicitly, because no trigger maintains it, so app sync replaces cached copies. A corrected photo uses a new `public_id`, and the old one is destroyed with invalidation. The website is then redeployed. A queue row is closed only after the website deploy.

*Alternative considered:* an in-app Admin catalog editor. It is out of scope for TASK-61.

### Web assistance

The website publishes a static route linked from the legal pages and the store listings. The route explains that requests are sent to `privacy@moliseis.it` and need no credentials, and it states the 30-day handling time.

The operator sends a challenge to the stated address and acts only after a reply proves control of it. The operator then runs an assisted-deletion tool that applies the shared routine:
- delete suggestions whose `user_email` matches the verified address;
- delete an anonymous account whose suggestions all match that address.

Accounts with mixed or no matching suggestions are not deleted, and the outcome explains this without revealing other data.

### Device state

The Settings ViewModel triggers a deletion command.

**After `deleted`,** the app runs these steps in order:
1. Discard the public draft and its staged files through the existing explicit discard boundary.
2. End the local session without a remote call.
3. Run the existing anonymous-session bootstrap.

If local cleanup fails, the marker stays and cleanup resumes at the next start before the contribution form opens. The old session is never reused. Favourites and settings are untouched.

## Risks / Trade-offs

- **Destroy fails after the Auth deletion.** → The image stays for at most the 30-day cleanup threshold plus the cleanup cadence. The Privacy Policy declares this window.
- **Shared image destroyed under another submission.** Another user could reuse an identical image (same digest) between the recheck and the destroy. → The image shows as broken in moderation. Accepted because identical bytes within seconds are improbable.
- **Manual deletion cascades.** Deleting a staff or importer account in the dashboard removes its suggestions. → The runbook rule above, plus a check in the assisted tool.
- **Residual provider data.** `auth.audit_log_entries`, Edge Function logs, Brevo logs and Sentry events persist until provider expiry. → Declared in the Privacy Policy with their retention; nothing personal is copied into new logs.
- **Lost identities.** Identities lost through reinstall, cleared app data or an Admin sign-in are unreachable in-app. → The web path covers them through email-matched suggestions.
- **Manual review lag.** → The queue is visible to the operator, and the 30-day commitment is declared. Automation is reassessed if the commitment is missed.

## Migration Plan

1. Deploy the foreign-key migration, the review queue, the Admin association check, invalidating destroys and the deletion function. Legacy app versions are unaffected because nothing new is exposed to them.
2. Run the cleanup tool in report-only mode against production, review its candidates, then enable destruction.
3. Release the app with the Settings action and the Admin re-upload path.
4. Deploy the website assistance route, Terms and Privacy Policy together with the TASK-60 §11 text, then update the store declarations.

To roll back the function or the app, stop exposing the action. The cascade can be reverted by a migration. Completed deletions and redactions are irreversible.
