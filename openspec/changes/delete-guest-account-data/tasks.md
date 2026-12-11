# Tasks

Tests listed under a task are written before its code. Each one targets an invariant of the design.

## 1. Database

- [ ] 1.1 Add a migration with the identity advisory lock in `submit_content`, taken before the quota insertion and followed by the deletion-record check; the service-role deletion operation; the deletion record with multiple token digests; and the review entries table with RLS enabled and no `anon` or `authenticated` access. Add a `supabase/tests` DB test and runner, using two connections where marked:
  - first submit of an identity without a quota row racing the deletion, in both orders (two connections): either deleted or refused;
  - submit after the data commit: refused, no quota row left, and a subsequent Auth user deletion succeeds;
  - promotion committing before the deletion lock gets a review entry; promotion waiting on it publishes nothing (two connections);
  - refusal for permanent accounts; another account's data untouched;
  - direct Auth deletion of an account with suggestions fails with its rows intact;
  - repeat with a different token deletes nothing and keeps both digests valid;
  - the plain user ID cleared when `auth_deleted_at` is set; a completed record removed only after 30 days;
  - review entries hold only the reference, request time and evidence fields;
  - the deleted rows' Brevo message IDs copied into the record;
  - a historical accepted row without links that the check placed under review gets its review entry, and an accepted row confirmed unpublished gets none.
- [ ] 1.2 Add a pre-activation check, in `supabase/tools`, that lists accepted suggestions of anonymous accounts with neither link. For each, the operator records a link backed by verified evidence, a manual review entry with its evidence, or confirmation that it was never published; a link is never inferred from `accepted` alone. Run it on production before enabling new requests. Deno test with fake clients.

  Then run the existing submission idempotency, promotion and asset-invariant DB suites.

## 2. Edge Function and operations

- [ ] 2.1 Add the deletion Edge Function with `verify_jwt = false`. The deletion branch verifies the caller with `getUser()` before any database call, refuses identifier-bearing requests, runs the operation, hard-deletes the Auth user and records `auth_deleted_at`. Only a successful delete or a definitive not-found confirms it. The status branch takes only a token and returns only the Auth deletion state. Tokens and digests are never logged. Deno handler tests:
  - success; refusal for permanent accounts and missing sessions;
  - status after a lost response with an expired access token;
  - unknown token reported as not found, never as deleted;
  - a token unable to start or alter a deletion;
  - stop after the data commit, then a retry completing the Auth deletion;
  - stop after the Auth delete, confirmed by a later not-found;
  - persistent or transient Auth failure reported as in progress with the record kept.

  Exercise both branches through `supabase functions serve`.
- [ ] 2.2 In `prepare-cloudinary-upload`, refuse an identity with a deletion record. Handler test for the refusal.
- [ ] 2.3 Expose the deletion operation to the operator tool for an account ID chosen by the assisted procedure of `assist-privacy-requests`, without a recovery token; DB test that it behaves as an app request. Add a `supabase/tools` command that completes pending Auth deletions from the record with the not-found rule, deletes the recorded Brevo logs by message ID, removes records completed more than 30 days ago, reports records pending for more than one day and exits with a failure when an Auth deletion fails. Deno test with fake clients for a completed deletion, a persistent failure, an expired record removed and a recent one kept. Document it in the operator runbook. The weekly job of `clean-up-orphan-images` runs it on schedule and owns the alerts to the named owner; until that job runs it, go-live does not happen (5.2).
- [ ] 2.4 Map the new `deletion_pending` outcome of `submit_content` in `SubmissionStore` and in the `submit-content` handler to a distinct response, neither the generic 500 nor `rate_limited`. Test through the RPC and the handler while the Auth user still exists and the deletion is recorded. Gate new deletion requests behind a server setting; test that while disabled a new request is refused, a status request still answers and the 2.3 command still completes an accepted deletion.

## 3. App

- [ ] 3.1 Add a domain-facing deletion repository and use case and a `createResultCommandNoParam` in the Settings ViewModel. Capture the confirmed identity, persist it with a 32-byte secure random token and the bound `clientSubmissionId` in the marker, and send through `boundAuthorization` for that identity. Recover a lost response with the status request; repeat with the same token only when no record exists and the confirmed identity's session is usable; otherwise show the outcome as unconfirmed. ViewModel and widget tests:
  - cancel; permanent session;
  - guest A confirms and guest B becomes current during marker persistence: nothing sent under B; a refresh of A still sends;
  - deletion confirmed; record pending shown as in progress;
  - lost response recovered by status; request never arrived, repeated with the same token;
  - unknown outcome with an unusable session shown as unconfirmed;
  - backend error.
- [ ] 3.2 Write `auth_confirmed` into the marker before any cleanup. Retire local state inside the `_serialize` boundary: add a compare-and-remove to the draft repository in one ObjectBox transaction, keep the retired ID in the marker and make `saveDraft` refuse it, remove its staged files checking the `Result`, end the session under the shared Auth admission only if it is still the confirmed identity's. Close the marker after all steps; resume at startup. Tests:
  - retirement suspended while B is saved: B survives; a save of A suspended until after retirement: A does not reappear;
  - confirmation recorded, staged removal failing, restart after the receipt expired with session B: A's files removed, B untouched;
  - draft cleared, staged removal failing, restart with a successor session and its own draft: the retry removes the original files and keeps the successor;
  - successor session installed before the local end, left untouched;
  - restart without a new account; a fresh identity at the next contribution; favourites and settings preserved.
- [ ] 3.3 Widget test that catalog rendering tolerates an absent `media.author`.

## 4. Website and stores

- [ ] 4.1 On `xmattjus/molise-is-webpage`, add the signed-out help route linked from the Privacy Policy and Terms, describing only active channels, and align the §20 in the website's PR #2 to the same rule. Verify the route and links on the built site and that `ContentDetail` renders media without an author.
- [ ] 4.2 Prepare the in-app deletion text, including the in-flight status email limit, for the Privacy Policy and the store declarations (Google Play Data safety deletion URL, App Store Connect App Privacy), naming the app version, for owner approval.
- [ ] 4.3 Check the Brevo account's transactional log and preview retention, set it to the shortest period, and record the setting before publishing the Privacy Policy text.

## 5. Release

- [ ] 5.1 On Android and iOS, verify a dropped response recovered after the access token expired, a restart during local cleanup, a restart that creates no account, and a session change during confirmation. Record the evidence.
- [ ] 5.2 Follow the design's Migration Plan: once `clean-up-orphan-images` is destroying in production and `review-published-contributions` is operational, enable new deletion requests, release the approved version, and publish 4.2 when the version is available. Declare the deletion URL to Google Play only once `assist-privacy-requests` is operational; verify from that URL, with the app uninstalled and a test account, both the outcome sufficient evidence allows and the refusal when the address belongs to another account.
