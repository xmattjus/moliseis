# Design

## Context

- **Where the account's data live.** `content_submissions` (`user_email`, `user_name`, free text, Brevo delivery fields), `submissions_assets`, `submission_rate_limits` and `auth.users`.
  - `content_submissions.user_id` and `submission_rate_limits.user_id` reference `auth.users` with no delete action.
  - `submissions_assets` cascades from its submission.
- **What promotion copies.** Catalog fields and asset URLs go into `places`, `events` and `media`. Promotion records `promoted_place_id` and `promoted_event_id` on the submission and never writes `media.author`.
- **Existing locks.** `submit_content` inserts the account's quota row if missing, then locks it `for update`. Promotion locks the source submission row.
- **Auth checks.** `submit-content` and `prepare-cloudinary-upload` verify callers with Auth `getUser()`. A deleted user's access token stays cryptographically valid until it expires.
- **Identity lifecycle.** `guest-identity-lifecycle` (#61) creates an anonymous account only at the first contribution, binds drafts to an identity, shares one Auth admission among session-changing operations and sends attempt requests through `boundAuthorization`.
- **Explicit discard.** `requestClear` starts the form's discard: its `true` means only that the command started. It checks the draft removal result but ignores the staged-file cleanup result, then rotates the draft ID. «Scarta ed esci» restores the last checkpoint instead, so it can leave the saved draft intact.

## Goals / Non-Goals

**Goals.**
- In-app deletion of the guest account and its submission data, as App Store guideline 5.1.1(v) requires.
- An outcome the app can recover without the access token, and never overstates.
- No lost review entry under concurrent promotion.

**Non-Goals.** Each belongs to its own change, which can be reviewed and implemented independently:
- Destroying orphaned Cloudinary images, with tombstones and the Admin retry: `clean-up-orphan-images`.
- Resolving review entries on published places and events, including photo removal compatible with sync: `review-published-contributions`.
- Email assistance tooling, evidence levels and notification suppression: `assist-privacy-requests`.
- Retention thresholds for ordinary submissions: `submission-data-retention`.
- A credential proving a guest identity after its session is lost.

## Invariants

The design is checked against these invariants. Interleavings that could break them are listed in `tasks.md` as tests written before the code.

1. After the data commit, no suggestion or quota row of the identity exists, and none is ever committed again.
2. Every accepted suggestion of the account has a review entry, whatever the order of promotion and deletion.
3. No authenticated deletion request is sent under an identity other than the one the user confirmed.
4. "Account deleted" is shown only after the backend confirmed the Auth deletion; a missing record is never shown as deleted.
5. A successor session is never ended.

## Decisions

### One transaction removes the data

A `security definer` operation, executable only by the service role, takes the account ID and a recovery token digest and runs in one transaction:
1. Refuse non-anonymous users.
2. Take a transaction-scoped advisory lock on the identity, then lock the account's submissions `for update` as promotion does.
3. Insert a review entry for every accepted row, with the evidence fields. A row with a promotion link gives the reference; a row without one gives no reference and keeps its title, locality and dates as search hints until resolution. No link is ever inferred from `accepted`.
4. Delete the submissions, whose asset rows cascade, and the quota row.
5. Insert the deletion record.

`submit_content` takes the same identity lock before inserting the quota row, then checks the deletion record. A refusal returns before any insertion, so a refused submit never leaves a quota row that would block the Auth deletion. Foreign keys stay `RESTRICT`, so staff and importer accounts cannot lose suggestions through a dashboard deletion.

Repeating the operation for an account that already has a record deletes nothing more and returns that record's state. The record keeps the first token's digest only. The app reuses its persisted token, so a repeat normally carries the same one; if the marker was lost, the receipt can no longer be read on that device, while the scheduled job still completes the deletion.

*Alternative considered:* `ON DELETE CASCADE`. It is atomic, but it loses review entries raced by promotion and extends to staff and importer accounts.

### The deletion record

The record is readable only by the service role. It holds the plain user ID while Auth deletion is pending, a SHA-256 digest of the user ID, the recovery token digest, `requested_at` and `completed_at`, set when the Auth deletion is confirmed and starting the expiry. While it exists, submission persistence and upload preparation refuse the identity.

| State | Data held |
| --- | --- |
| Pending Auth deletion | Plain user ID, user ID digest, token digest, `requested_at` |
| Completed, once the Auth deletion is confirmed | User ID digest, token digest, timestamps |
| Expired, 30 days after `completed_at` | No record |

Review entries have their own lifecycle, defined by `review-published-contributions`; they do not hold the record open.

**Confirming the Auth deletion.** Only a successful delete or a definitive "user not found" for that ID, from the delete or from a lookup by ID, confirms it. User IDs are never reused, so not-found after a recorded request means the deletion happened. Any other error leaves the record pending.

### Edge operation and recovery token

The app generates a 32-byte recovery token, persists it in its deletion marker and sends it only in the request body. The server stores only the digest and never logs tokens.

The Edge Function is deployed with `verify_jwt = false`, as `notify-submission-status` already is, so that a status request without a valid access token reaches it. The deletion branch verifies the caller with Auth `getUser()`, reusing the `submit-content` pattern, and refuses before any database call when verification fails. Both branches are tested through the local gateway.

The deletion request accepts no account identifier. It runs the transaction, then the Auth Admin hard delete, and records `completed_at`. If the process stops after the commit, a retry by the app or the operator tool completes the Auth deletion from the record.

| Operation | Authority |
| --- | --- |
| Start or repeat a deletion | Verified anonymous session, bound to the confirmed identity |
| Read the outcome | Recovery token |
| Resume an Auth deletion | Service role, through the operator tool |

**Outcomes.** The response states only whether the Auth deletion is confirmed. The app shows "Account eliminato" or "eliminazione in corso".

**Lost response.** The app asks for the status with its token.
- A record gives its state. A pending record is shown as in progress; the app keeps marker and session and asks again at the next start.
- No record means the request may never have arrived. If the confirmed identity's session is still usable, the app repeats the request with the same token. Otherwise it shows the outcome as unconfirmed with the web help link.

### Sending under the confirmed identity

The ViewModel captures the current identity when the user confirms and stores it in the marker with the token. The repository sends every authenticated request through `boundAuthorization` for that identity, which refuses without sending when another identity is current and accepts a refresh of the same one.

### Upload authorizations end with the deletion

`prepare-cloudinary-upload` refuses an identity with a deletion record. An invocation that passed the check just before the commit can still sign an authorization valid for one hour; the deleted identity cannot reference the resulting upload, because submission persistence refuses it. Removing such uploads belongs to `clean-up-orphan-images`.

### Device state after deletion

With a permanent session the entry explains the guest scope and links to the web help page instead of deleting.

**Draft before the request.** The identity is captured at confirmation, before the discard. When a contribution draft exists, the confirmation discards it first through `requestClear` and sends the request only after the discard command completes successfully; a failure sends nothing. «Scarta ed esci» is not used, because it restores the last checkpoint. Staged files that the discard fails to remove are left to the normal staged-file reconciliation: they are local only and the deletion contract does not cover them. No draft retirement runs after the deletion.

**Ending the session.** As soon as the backend confirms the deletion, the app records the confirmation in the marker. Then, under the shared Auth admission, it ends the local session only if it is still the confirmed identity's session, and closes the marker. An unfinished end resumes at startup.

## Risks / Trade-offs

- **Auth deletion interrupted.** → The record keeps the identity refused and holds the plain user ID; a retry or the operator tool completes the deletion, and the tool reports records pending for more than one day.
- **Images remain until `clean-up-orphan-images` is live.** → The go-live of the in-app entry waits for that change; see Migration Plan.
- **Recovery token exposure.** → A token reveals only the Auth deletion state, is stored as a digest and expires with the receipt.
- **Status email in flight.** A notification that claimed its send before the data commit may still deliver one email, to the address given in that same suggestion, after the deletion; no later notification is admitted because its row no longer exists. → Declared in the deletion text, as `assist-privacy-requests` does for anonymization.
- **Pending deletions and expired records.** → The weekly job of `clean-up-orphan-images` runs the 2.3 command, alerts the owner through its Sentry monitor and is live before the public function is deployed (Migration Plan step 2).
- **Residual provider data.** Brevo keeps transactional logs and previews indefinitely unless the account's retention is set, and they hold the name, email and notification content. → The retention of the sender used by the app is checked and set to Brevo's documented minimum, one month from sending plus up to 24 hours for removal (task 4.3), so every log, including one from a send in flight during the deletion, expires on its own. The Privacy Policy states that period, distinct from the 30 days promised for the account. Deleting logs per message ID was rejected: a send claimed before the deletion may receive its ID only after the row is gone, so a per-ID list can never be complete. `auth.audit_log_entries`, function logs and Sentry keep data until provider expiry. → Declared in the Privacy Policy.
- **Accepted suggestions without links.** Some predate promotion links, others were never published. → Each gets a review entry without a reference, with title, locality and dates as hints; `review-published-contributions` records the outcome when the match stays uncertain and leaves the catalog intact.
- **Lost marker.** → The receipt can no longer be read on that device; the scheduled job still completes the deletion.
- **Plain user ID in the record.** → Service-role-only, needed to finish the deletion, cleared on confirmation.

## Migration Plan

1. Deploy the migration of this change and the 2.3 command. They create the deletion record and the review entries table used by `review-published-contributions` and the command invoked by `clean-up-orphan-images`. Nothing calls the deletion operation yet.
2. Have `clean-up-orphan-images` destroying in production and `review-published-contributions` operational.
3. Deploy the public Edge Function and run a smoke test: delete a test guest account, read its status with the token, and check that a status request without an access token reaches the function.
4. Publish the web help page, describing only the channels active at that time, and submit the app version with «Elimina i miei dati» for store review with manual release (App Store manual release, Google Play managed publishing). The reviewers find deletion working.
5. Release the approved version. For Android, release only after the web page receives account deletion requests and the assistance procedure answers them (task 5.2). Apple may take up to 24 hours to make the version available.
6. When the version is available, publish the in-app deletion text on the website and in the store declarations, naming that version.

To roll back before step 3, do not deploy the function. After step 5, hiding the action needs a corrective release. Completed deletions are irreversible.
