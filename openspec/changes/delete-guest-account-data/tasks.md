# Tasks

## 1. Database and deletion function

- [ ] 1.0 Feasibility gate, before implementing the tombstone logic of 1.2 and 2.1. Against the real Cloudinary account, with a disposable `content_submissions/` image, confirm and record the evidence that:
  - the URL version equals the upload timestamp;
  - destroy and a re-upload of the same `public_id` give a new `asset_id` and a strictly greater version, also when repeated within the same second;
  - Upload API destroy by `asset_id` with `invalidate` is available on the account;
  - after an ambiguous destroy and a re-upload, a retry by the original `asset_id` leaves the new upload available, while the old URL and a transformed variant stop being served after CDN propagation;
  - how URLs with an older or future version are delivered while an instance exists and after it is destroyed.

  If any assumption fails, stop and revise the retirement design before continuing.
- [ ] 1.1 Add a migration with:
  - the service-role-only deletion operation, which refuses non-anonymous users, creates and locks the quota row as submit does and then the submission locks, queues review work for published entries from the final rows, deletes the suggestions and quota, and records the deletion with the plain user ID, the user ID digest, the recovery token digest and `requested_at`, after which the submit RPC refuses that identity; a repeat deletes nothing more, returns the existing record and replaces the token digest when the token differs;
  - the record states (pending Auth deletion, review pending, completed), the plain user ID cleared in the same update that sets `auth_deleted_at`, completion only when Auth deletion is confirmed and every review row is closed, minimization to the receipt fields on completion and removal 30 days after `completed_at`;
  - a private review queue with RLS enabled and no `anon` or `authenticated` access; review rows hold the published entry reference, `requested_at`, status and outcome with reason, plus the submission's contact name, email and asset `public_id`s as evidence, cleared in the update that resolves the row.

  Keep the user foreign keys `RESTRICT`. Add a `supabase/tests` DB test and runner that verify:
  - a brand-new guest's first submit racing the deletion is either deleted or refused;
  - promotion committing before the lock gets queued;
  - promotion waiting on the lock publishes nothing;
  - a submit committed before the operation is removed, and one arriving after it is refused without quota consumption;
  - refusal for permanent accounts;
  - direct Auth deletion of an account with suggestions failing with its rows intact;
  - another account's data untouched;
  - a record whose review rows close before the Auth deletion staying in place, keeping the identity refused and still holding the plain user ID;
  - the plain user ID cleared when `auth_deleted_at` is set;
  - a repeat with a different token deleting nothing and replacing the digest;
  - review evidence present on open review rows and cleared on resolution;
  - a completed record minimized and removed only after 30 days.

  Then run the existing submission idempotency, promotion and asset-invariant DB suites.
- [ ] 1.2 Add an image tombstone table and a per-`public_id` transaction advisory lock inside `add_submission_assets`, the insertion point shared by public submit, Admin staged association and Admin `addAsset`. It takes the locks in `public_id` order and refuses every version of a `public_id` whose tombstone is unconfirmed and, once destruction is confirmed, any version not newer than the destroyed instance's; exact Admin replay still returns the existing row. A service-role marking operation takes the same lock, checks references and inserts the tombstone in one transaction. Verify with two-connection DB tests covering both orders:
  - a writer holding an uncommitted reference makes marking wait and then keep the image;
  - a committed tombstone makes the writer refuse without quota consumption;
  - both orders exercised through public submit, staged association and `addAsset`.

  Also verify that a future-version URL is refused while destruction is unconfirmed, that a newer upload, including one in the same second as the marking, is accepted after confirmation, and that exact Admin replay is unaffected.

  Record the Cloudinary `asset_id` and URL version with each tombstone. Start only after task 1.0 has passed.
- [ ] 1.3 Add the deletion Edge Function with `verify_jwt = false` in `supabase/config.toml`, so that token-only status requests reach it. The deletion branch verifies the caller explicitly with `getUser()`, reusing the `submit-content` authentication pattern, and refuses before any database call without a verified anonymous session. It refuses identifier-bearing requests, takes the recovery token from the body, runs the idempotent operation, then calls the Auth Admin hard delete and records `auth_deleted_at`, clearing the plain user ID. Only a successful delete or a definitive not-found for that ID confirms the Auth deletion; other errors leave the record pending, reported as in progress. It returns whether the Auth deletion is confirmed, whether review is still open and the review deadline, 30 days after `requested_at`; it returns no image date. The same function answers an unauthenticated status request carrying only the recovery token, returning state and deadline and nothing identifying. Neither the token nor its digest is logged. Verify with Deno handler tests for:
  - success with and without open review entries;
  - refusal for permanent accounts and missing sessions;
  - a status request after a lost response with an expired access token;
  - a status request for an unknown token reported as not found, never as completed;
  - a status token unable to start or alter a deletion;
  - a stop after the data commit followed by a retry that completes the Auth deletion;
  - a stop after the Auth delete but before recording it, confirmed by a later not-found;
  - a persistent or transient Auth failure reported as in progress with the record kept.

  Also exercise both branches through the local gateway with `supabase functions serve`: a status request with no access token reaches the handler, and a deletion request without a valid session is refused with no data change.
- [ ] 1.4 In `prepare-cloudinary-upload`, refuse an identity with a deletion record and return a distinct retryable error, with no URL, when the duplicate lookup finds a `public_id` whose tombstone is unconfirmed. Verify with handler tests for both refusals and for a confirmed tombstone leading to a new authorization. Before release, verify against Cloudinary that an authorization signed just before a deletion commit and used near the end of its hour produces an upload that the deleted identity cannot reference and that the sweep destroys within 30 days of its `created_at` when nothing else references it.

## 2. Cloudinary and operations

- [ ] 2.1 Extend the existing Upload API destroy helper to target an `asset_id` with `invalidate`, keeping the `public_id` call used by the external-event importer, and check the signed request in its tests. Add the single `supabase/tools` cleanup job. It acts only on `content_submissions/<sha256>` IDs of the project's cloud, reporting any other URL. Each run takes, in order: every unconfirmed tombstone, resolved by looking up its recorded `asset_id` and destroying or confirming it; pending Auth deletions, completed from the record's plain user ID with the not-found rule of 1.3; and unreferenced `content_submissions/` images whose Cloudinary `created_at` is more than 7 days old, listed through the Admin API with pagination and its rate limits. For each candidate it calls the marking operation, and only after the tombstone commits destroys the image by the `asset_id` recorded in it with invalidation, then confirms the tombstone. A failed destroy is retried with backoff in the same run after looking up the `asset_id`; an instance that no longer exists confirms the tombstone, and tombstones left unconfirmed are reported. It completes deletion records whose Auth deletion is confirmed and whose review rows are closed.

  Add a private, service-role-only run record in a migration: one summary row per run with start, end, mode, whether the Cloudinary listing completed, and counts of destroyed, kept and failed images. Unconfirmed tombstones give the per-image detail of work still to finish. A run whose listing stopped early, or that ended with failed destroys or unconfirmed tombstones, is incomplete; a report-only run never counts as a successful cleanup. Add Sentry cron check-ins at start and end carrying only the outcome and run reference, and configure the monitor's margin and maximum runtime to alert within 24 hours of the scheduled time on a missed start, a failure or an overrun. The report lists the last successful scan, failed or unconfirmed destroys, Auth deletions pending for more than one day, and review rows overdue or due within the next 8 days. The job defaults to report-only mode. Report-only runs check in to a separate Sentry environment; the production cleanup monitor receives an ok check-in only after a complete destructive run. Verify with a Deno test using fake clients for:
  - a referenced candidate skipped, including an image of a deleted account shared with another account;
  - an image whose only references an account deletion removed, picked up without any per-request queue;
  - a destroy that succeeded with a lost response, a new upload of the same bytes and a retry that leaves the new asset available;
  - a pending Auth deletion completed without the app from the record alone, and one already deleted confirmed by not-found;
  - a destroy timeout retried in the run, and a missing instance confirming the tombstone;
  - a run stopped after destroying an orphan and before confirming it, resolved by the next run so the same bytes can be referenced again;
  - the 7-day threshold on `created_at`, including an image whose last reference was removed after day 7;
  - a skipped run and a Cloudinary error in the same cycle: the run is recorded as incomplete, the failure check-in is sent, and a recovery run completes the scan within the margin;
  - a report-only run recorded and checked in without counting as a successful cleanup;
  - check-in payloads carrying no user data or asset URLs;
  - a non-app URL ignored and reported;
  - report contents.

  Document the weekly cadence, the Sentry monitor settings, its alert channel and the owner.
- [ ] 2.2 Add the `supabase/tools` assistance tool. Given an address verified by challenge, it anonymizes the contact name and email of matching suggestions and stops their notifications. It never deletes on email alone. Verify with a Deno test where account A used B's address: A's contact fields are anonymized while A and its contributions remain.
- [ ] 2.3 Write the operator runbook. It covers:
  - the three evidence levels and their proportional actions: a verified email address anonymizes contacts only; evidence about one suggestion allows a manual evaluation of that suggestion only, where public title, date and photos only locate it and the runbook defines which further, non-public evidence justifies acting on it; deleting an account needs a proof tied to that guest identity. No routine identity document; the reply when a request cannot be linked to an account; no third-party data in replies;
  - the weekly job, its named owner, the Sentry alert on a missed, failed or overrunning run, a manual recovery run within two working days after an alert, and escalation of persistent provider failures;
  - processing the review queue by its deadline on the current published entry, using the row's contact name, email and asset IDs to tell the contributor's data from third parties', and recording the outcome and its reason;
  - removing the contributor's personal data from title, plain and rich descriptions, `media.description` and `media.author`;
  - replacing photos through the image tool;
  - advancing `modified_at`;
  - redeploying the website, then checking detail and list pages, slug, social metadata and that an identifying old URL is no longer served.

  Verify by running the procedure on a disposable entry in a local Supabase stack.

## 3. App

- [ ] 3.1 Add a domain-facing deletion repository and use case; with a permanent session the entry explains the guest scope and links to assistance instead of deleting. Add a `createResultCommandNoParam` in the Settings ViewModel. Add the «Elimina i miei dati» entry in the privacy section with confirmation text stating the effects, the 30-day review deadline, the general image rule and the web assistance link. Generate a 32-byte recovery token from a secure random source and persist it in the marker before sending; recover a lost response with the status request, repeat the authenticated request with the same token only when no record exists and the session is usable, and otherwise show the outcome as unconfirmed while keeping the session and draft. Show "account deleted" with the review deadline while review is open and the general image rule, never an image date or a claim that the images are already removed, and "deletion in progress" while Auth deletion is pending; while in progress, keep the marker, session and draft and ask again at the next start. Verify with ViewModel and widget tests for:
  - cancel;
  - deletion of an account without published entries;
  - deletion with published entries still under review, showing the review deadline;
  - a lost response recovered through the status request;
  - a request that never arrived, repeated with the same token;
  - an unknown outcome with an unusable session, shown as unconfirmed;
  - a record still pending Auth deletion, shown as in progress;
  - a backend error.
- [ ] 3.2 After a confirmed deletion, persist a retirement marker with the deleted identity and the `clientSubmissionId` to retire. Clear the persisted draft only if its ID still matches, remove that ID's staged files checking the staged-asset `Result`, and end the local session under the shared Auth admission from `guest-identity-lifecycle` only if it is still the requesting session. Close the marker only when all steps are confirmed, resume at startup, and leave the existing explicit discard path unchanged. Verify with tests for:
  - ObjectBox cleared, staged removal failing and a restart with a successor session that has its own draft: the retry removes the original files and keeps the successor session and draft;
  - a successor session installed before the local end, left untouched;
  - restart without a new account;
  - a fresh identity at the next contribution;
  - preserved favourites and settings.
- [ ] 3.3 Map the Admin association "retired" outcome to invalidating only the upload receipt, so the normal Save uploads the same bytes again. Verify by extending the existing Admin staged-save tests with a retired receipt: after the server refuses the receipt, restart the editor, then check that the next Save uploads the staged file again and the draft's other edits are kept, proving that the invalidation survives the restart. Confirm that ambiguous outcomes still keep the receipt. This verification, with the Admin retry in the build used by operators, gates enabling destruction in production.
- [ ] 3.4 Confirm with focused repository tests that a public submit refused by a tombstone, or by the preparation's retryable error, keeps the draft and that a later attempt prepares the photos again; add a widget test that catalog rendering tolerates an absent `media.author`.

## 4. Website, legal and store

- [ ] 4.1 On `xmattjus/molise-is-webpage`, add the static assistance route with the legal layout, linked from the Privacy Policy and Terms. Update:
  - Terms §8 so the licence survives deletion;
  - Privacy Policy §§19–22 with account deletion when the request is processed and in any case within 30 days, review of published entries within 30 days of the request, images still referenced elsewhere kept, orphan removal within 30 days of upload or, if later, of the removal of the last reference, the deletion record kept until completion and its receipt for 30 more days, the assistance scope with its three evidence levels and residual provider retention. The assistance route explains that anyone can submit a request without the app and what each kind of evidence allows.

  Publish on the go-live day, right before releasing the app, as part of the design's Migration Plan; the TASK-60 §11 text ships independently. Before then, align the §20 already in the website's PR #2 so it describes only channels active at its publication. Verify the signed-out route and links on the built site, and that `ContentDetail` renders media without an author.
- [ ] 4.2 On the go-live day, right after the app release, update Google Play Data safety (deletion URL) and App Store Connect App Privacy with owner approval. Verify that the listings, legal pages and released app describe the same paths, deadlines and limits.

## 5. End-to-end acceptance

- [ ] 5.1 On a local or disposable Supabase and Cloudinary setup, prepare two guests with a shared image, an exclusive image uploaded the day before, and a published entry whose title names the contributor and whose text also names a third-party organizer, a third-party photo credit and a contact address. Delete one guest while a promotion is held at its lock. Verify that:
  - the old token cannot write;
  - the other guest and the shared image remain;
  - the exclusive image is destroyed by its deadline;
  - both entries are in the review queue without content copies;
  - an operator without prior knowledge uses only the row's evidence to remove the contributor's name and photos, and after review title, slug and social metadata are corrected in app sync and in a website build, while the third-party organizer, credit and contact remain;
  - the resolved row no longer holds the evidence.
- [ ] 5.2 Attempt a public submission, an Admin staged association and «Aggiungi foto» on a saved submission for the same image, both while the marking transaction is held and while a writer's transaction is held before marking; no row may point to a destroyed upload. Hold a preparation for a deleted identity across the data commit and confirm its late upload is swept. Stop the deletion function right after the data commit and complete the deletion with the operator tool using only the record, without reopening the app. Stop the image tool after a destroy and before its confirmation and check the next run resolves the tombstone. On Android and iOS, verify a dropped response recovered after the access token expired, a restart during local cleanup and a restart that creates no account. Exercise the web path once with the address used by another account. Drop one scheduled run, force an incomplete scan and force a run past its maximum duration, and check that each alert reaches the owner and the recovery run completes the scan. These alert proofs and the Admin retry in the operators' production build are the conditions for enabling destruction. Record the evidence before releasing the app version with the Settings entry.
