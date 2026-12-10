# Tasks

## 1. Database and deletion function

- [ ] 1.1 Add a migration with:
  - the service-role-only deletion operation, which refuses non-anonymous users, creates and locks the quota row as submit does and then the submission locks, records a deletion row with the hashed user ID and `requested_at`, queues review and image work from the final rows referencing it, deletes the suggestions and quota, and marks the Auth deletion pending, after which the submit RPC refuses that identity;
  - private review and image queues with RLS enabled and no `anon` or `authenticated` access;
  - snapshot deletion when an entry is resolved or after 30 days.

  Keep the user foreign keys `RESTRICT`. Add a `supabase/tests` DB test and runner that verify:
  - a brand-new guest's first submit racing the deletion is either deleted or refused;
  - promotion committing before the lock gets queued;
  - promotion waiting on the lock publishes nothing;
  - a submit committed before the operation is removed, and one arriving after it is refused without quota consumption;
  - refusal for permanent accounts;
  - direct Auth deletion of an account with suggestions failing with its rows intact;
  - another account's data untouched.

  Then run the existing submission idempotency, promotion and asset-invariant DB suites.
- [ ] 1.2 Add an image tombstone table and a per-`public_id` transaction advisory lock inside `add_submission_assets`, the insertion point shared by public submit, Admin staged association and Admin `addAsset`. It takes the locks in `public_id` order and refuses every version of a `public_id` whose tombstone is unconfirmed and, once destruction is confirmed, any version not newer than the destroyed instance's; exact Admin replay still returns the existing row. A service-role marking operation takes the same lock, checks references and inserts the tombstone in one transaction. Verify with two-connection DB tests covering both orders:
  - a writer holding an uncommitted reference makes marking wait and then keep the image;
  - a committed tombstone makes the writer refuse without quota consumption;
  - both orders exercised through public submit, staged association and `addAsset`.

  Also verify that a future-version URL is refused while destruction is unconfirmed, that a newer upload, including one in the same second as the marking, is accepted after confirmation, and that exact Admin replay is unaffected.

  Record the Cloudinary `asset_id` and URL version with each tombstone. Before release, confirm against Cloudinary:
  - the URL version equals the upload timestamp;
  - a re-upload after deletion gets a new `asset_id`;
  - Upload API destroy by `asset_id` with `invalidate` is available on the account;
  - after an ambiguous destroy and a re-upload, the retry acts on the original ID while the old URL and a transformed variant stop being served after CDN propagation.
- [ ] 1.3 Add the authenticated deletion Edge Function, reusing the `submit-content` authentication pattern. It refuses identifier-bearing requests, runs the idempotent operation, then calls the Auth Admin hard delete and marks the record Auth-deleted; the record is removed when its queued work closes. It returns `account_deleted` with the pending-work deadline, also on a retry with a validly signed token whose user no longer exists. Verify with Deno handler tests for:
  - success with and without pending work;
  - refusal for permanent accounts and missing sessions;
  - a lost-response retry;
  - a stop after the data commit followed by a retry that completes the Auth deletion;
  - a persistent Auth failure reported as unconfirmed with the pending record kept.

## 2. Cloudinary and operations

- [ ] 2.1 Extend the existing Upload API destroy helper to target an `asset_id` with `invalidate`, keeping the `public_id` call used by the external-event importer, and check the signed request in its tests. Add the single `supabase/tools` image tool. It takes image-queue entries and unreferenced `content_submissions/` images older than 23 days. For each candidate it calls the marking operation, and only after the tombstone commits destroys the image by the `asset_id` recorded in it with invalidation, then confirms the tombstone. A queued image still referenced elsewhere is kept and its row closed. The same tool completes pending Auth deletions and reports those older than one day. It records outcomes, closes queue rows only after a confirmed destroy and reports overdue entries. It defaults to report-only mode. Verify with a Deno test using fake clients for:
  - a referenced candidate skipped, including a queued image shared with another account;
  - a destroy that succeeded with a lost response, a new upload of the same bytes and a retry that leaves the new asset available;
  - a pending Auth deletion completed without the app;
  - a destroy timeout leaving the row open;
  - the 23-day threshold;
  - overdue reporting.

  Document the weekly cadence and its owner.
- [ ] 2.2 Add the `supabase/tools` assistance tool. Given an address verified by challenge, it anonymizes the contact name and email of matching suggestions and stops their notifications. It never deletes on email alone. Verify with a Deno test where account A used B's address: A's contact fields are anonymized while A and its contributions remain.
- [ ] 2.3 Write the operator runbook. It covers:
  - the email challenge and the proof required before deleting contributions or accounts;
  - processing the review queue by its deadline using the snapshot;
  - redacting title, plain and rich descriptions, `media.description` and `media.author`;
  - replacing photos through the image tool;
  - advancing `modified_at`;
  - redeploying the website, then checking detail and list pages, slug, social metadata and that an identifying old URL is no longer served.

  Verify by running the procedure on a disposable entry in a local Supabase stack.

## 3. App

- [ ] 3.1 Add a domain-facing deletion repository and use case; with a permanent session the entry explains the guest scope and links to assistance instead of deleting. Add a `createResultCommandNoParam` in the Settings ViewModel. Add the «Elimina i miei dati» entry in the privacy section with confirmation text stating the effects, the 30-day deadline and the web assistance link. Persist the marker and reuse the original access token on retry. Show "account deleted" and "cleanup pending until <date>" as separate outcomes. Verify with ViewModel and widget tests for:
  - cancel;
  - deletion without pending work;
  - deletion with pending work;
  - a lost response with retry;
  - an expired token reported as unconfirmed;
  - a backend error.
- [ ] 3.2 Remove anonymous sign-in from bootstrap, Admin logout and rejected-login cleanup, and update the tests that expect a second sign-in, keeping the stale-logout guards. Leave the shared transport unchanged.
  - **Guest-session operation:** add a domain-facing operation that reuses the existing sign-in, returns a `Result` with the identity and session, reuses any existing session including a permanent one, and reserves the existing Auth admission, moved from `AdminAuthViewModel` into an application-scoped boundary that the ViewModel's login, logout and cleanup also reserve, while the ViewModel keeps commands, feedback and authority.
  - **Public attempt:** call it at the attempt entry, persist the bound identity with the draft's client submission ID, send upload preparation and submit with the bound session's token, and stop on a different or unrecoverable identity.
  - **Draft escape:** wire `requestClear` to an explicit "discard and start a new suggestion" action shown only for an unavailable bound identity.

  Verify with tests for:
  - sign-in failure sending nothing;
  - a same-guest refresh followed by a successful retry;
  - an account change after a lost response sending nothing;
  - an Admin login held pending while a public attempt starts, with no request under the successor identity;
  - a rejected login whose cleanup runs under the login's own reservation and leaves no rejected session installed;
  - at the HTTP boundary, the bearer actually sent for upload preparation and submit, and the outcome when a successor session is current or its refresh fails;
  - a staff session submitting publicly;
  - an Admin upload after authority loss creating no guest;
  - the explicit discard creating a new client submission ID only on choice.

  Also verify that catalog sync runs as `anon` without a session.
- [ ] 3.3 After `account_deleted`, persist a retirement marker with the deleted identity and the `clientSubmissionId` to retire. Clear the persisted draft only if its ID still matches, remove that ID's staged files checking the staged-asset `Result`, and end the local session under the Auth admission only if it is still the requesting session. Close the marker only when all steps are confirmed, resume at startup, and leave the existing explicit discard path unchanged. Verify with tests for:
  - ObjectBox cleared, staged removal failing and a restart with a successor session that has its own draft: the retry removes the original files and keeps the successor session and draft;
  - a successor session installed before the local end, left untouched;
  - restart without a new account;
  - a fresh identity at the next contribution;
  - preserved favourites and settings.
- [ ] 3.4 Map the Admin association "retired" outcome to invalidating only the upload receipt, so the normal Save uploads the same bytes again. Verify by extending the existing Admin staged-save tests with a retired receipt, and confirm that ambiguous outcomes still keep the receipt.
- [ ] 3.5 Confirm the public submit's existing retry recovers from a tombstone refusal with a focused repository test, and add a widget test that catalog rendering tolerates an absent `media.author`.

## 4. Website, legal and store

- [ ] 4.1 On `xmattjus/molise-is-webpage`, add the static assistance route with the legal layout, linked from the Privacy Policy and Terms. Update:
  - Terms §8 so the licence survives deletion;
  - Privacy Policy §3 so the anonymous account is created at the first contribution, not at first use;
  - Privacy Policy §§19–22 with immediate account deletion, cleanup within 30 days, the hashed deletion record kept until that cleanup closes, the email-assistance scope and residual provider retention.

  Deploy with the TASK-60 §11 text before the app release. Verify the signed-out route and links on the built site, and that `ContentDetail` renders media without an author.
- [ ] 4.2 Before the app release, update Google Play Data safety (deletion URL) and App Store Connect App Privacy with owner approval. Verify that the listings, legal pages and released app describe the same paths, deadlines and limits.

## 5. End-to-end acceptance

- [ ] 5.1 On a local or disposable Supabase and Cloudinary setup, prepare two guests with a shared image, an exclusive image uploaded the day before, and a published entry whose title names the contributor plus a third-party photo credit. Delete one guest while a promotion is held at its lock. Verify that:
  - the old token cannot write;
  - the other guest and the shared image remain;
  - the exclusive image is destroyed by its deadline;
  - both entries are queued with snapshots;
  - after review, title, slug and social metadata are corrected in app sync and in a website build, while the third-party credit remains.
- [ ] 5.2 Attempt a public submission, an Admin staged association and «Aggiungi foto» on a saved submission for the same image, both while the marking transaction is held and while a writer's transaction is held before marking; no row may point to a destroyed upload. Stop the deletion function right after the data commit and complete the deletion with the operator tool without reopening the app. On Android and iOS, verify a dropped response, a restart during local cleanup, a fresh installation that browses without creating an account, and an Admin logout that leaves no session. Exercise the web path once with the address used by another account. Hold an Admin login response, navigate with the real controls to the public form, start a submission and release the login before the final submit; no request of the attempt may use the successor identity. Record the evidence before enabling the Settings entry in production.
