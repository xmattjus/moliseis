# Tasks

Tests listed under a task are written before its code. Each one targets an invariant of the design.

## 1. Database

- [ ] 1.1 Add a migration with the identity advisory lock in `submit_content`, taken before the quota insertion and followed by the deletion-record check returning the new `deletion_pending` outcome; the service-role deletion operation; the deletion record with one token digest and a single `completed_at`; and the review entries table with an optional reference, RLS enabled and no `anon` or `authenticated` access. Add a `supabase/tests` DB test and runner, using two connections where marked:
  - first submit of an identity without a quota row racing the deletion, in both orders (two connections): either deleted or refused;
  - submit after the data commit: `deletion_pending`, no quota row left, and a subsequent Auth user deletion succeeds;
  - promotion committing before the deletion lock gets a review entry with its reference; promotion waiting on it publishes nothing (two connections);
  - an accepted row without links gets a review entry without a reference, keeping title, locality and dates; no link is inferred;
  - refusal for permanent accounts; another account's data untouched;
  - direct Auth deletion of an account with suggestions fails with its rows intact;
  - repeat with a different token deletes nothing and leaves the first digest as the only one;
  - the plain user ID cleared when `completed_at` is set; a completed record removed only after 30 days;
  - review entries hold only the reference, request time, evidence fields and, without a reference, the search hints.

  Then run the existing submission idempotency, promotion and asset-invariant DB suites.

## 2. Edge Function and operations

- [ ] 2.1 Add the deletion Edge Function with `verify_jwt = false`. The deletion branch verifies the caller with `getUser()` before any database call, refuses identifier-bearing requests, runs the operation, hard-deletes the Auth user and records `completed_at`. Only a successful delete or a definitive not-found confirms it. The status branch takes only a token and returns only the Auth deletion state. Tokens and digests are never logged. Deno handler tests:
  - success; refusal for permanent accounts and missing sessions;
  - status after a lost response with an expired access token;
  - unknown token reported as not found, never as deleted;
  - a token unable to start or alter a deletion;
  - stop after the data commit, then a retry completing the Auth deletion;
  - stop after the Auth delete, confirmed by a later not-found;
  - persistent or transient Auth failure reported as in progress with the record kept.

  Exercise both branches through `supabase functions serve`.
- [ ] 2.2 In `prepare-cloudinary-upload`, refuse an identity with a deletion record. Handler test for the refusal.
- [ ] 2.3 Add a `supabase/tools` command that completes pending Auth deletions from the record with the not-found rule, removes records completed more than 30 days ago, reports records pending for more than one day and exits with a failure when an Auth deletion fails. Deno test with fake clients for a completed deletion, a persistent failure, an expired record removed and a recent one kept. Document it in the operator runbook. The weekly job of `clean-up-orphan-images` runs it on schedule and owns the alerts to the named owner.
- [ ] 2.4 Map `deletion_pending` in `SubmissionStore` and in the `submit-content` handler to a distinct response, neither the generic 500 nor `rate_limited`. Test through the RPC and the handler while the Auth user still exists and the deletion is recorded.

## 3. App

- [ ] 3.1 Add a domain-facing deletion repository and use case and a `createResultCommandNoParam` in the Settings ViewModel. Capture the confirmed identity when the user confirms. Then, when a draft exists, run the form's `requestClear` and wait for the discard command to complete successfully; on failure send nothing. Persist the captured identity with one 32-byte secure random token in the marker, and send through `boundAuthorization` for that identity, reusing the token on every repeat. Recover a lost response with the status request; repeat only when no record exists and the confirmed identity's session is usable; otherwise show the outcome as unconfirmed. ViewModel and widget tests:
  - cancel; permanent session;
  - draft present: request sent only after the discard succeeds; discard failure sends nothing;
  - guest A confirms and guest B becomes current during the discard or during marker persistence: nothing sent under B; a refresh of A still sends;
  - deletion confirmed; record pending shown as in progress;
  - lost response recovered by status; request never arrived, repeated with the same token;
  - unknown outcome with an unusable session shown as unconfirmed;
  - backend error.
- [ ] 3.2 Record the confirmation in the marker, then end the session under the shared Auth admission only if it is still the confirmed identity's, and close the marker; resume at startup. Tests:
  - successor session installed before the local end, left untouched;
  - restart before the local end completes it;
  - restart without a new account; a fresh identity at the next contribution; favourites and settings preserved.
- [ ] 3.3 Widget test that catalog rendering tolerates an absent `media.author`.

## 4. Website and stores

- [ ] 4.1 On `xmattjus/molise-is-webpage`, add the signed-out help route linked from the Privacy Policy and Terms. It explains in-app deletion, account deletion requests by email and the outcome when the guest identity cannot be verified, describing only active channels; align the §20 in the website's PR #2 to the same rule. Verify the route and links on the built site and that `ContentDetail` renders media without an author.
- [ ] 4.2 Prepare the in-app deletion text, including the in-flight status email limit and the Brevo log period, for the Privacy Policy and the store declarations (Google Play Data safety deletion URL, App Store Connect App Privacy), naming the app version, for owner approval.
- [ ] 4.3 Check the log and preview retention of the Brevo sender used by the app, set it to the documented minimum of one month from sending plus up to 24 hours for removal, and record the setting.

## 5. Release

- [ ] 5.1 After deploying the function (Migration Plan step 3), run the smoke test: delete a test guest account, read its status with the token, and reach the status branch without an access token. On Android and iOS, verify a dropped response recovered after the access token expired, a restart before the local end, a restart that creates no account, and a session change during confirmation. Record the evidence.
- [ ] 5.2 Follow the design's Migration Plan. Before the Android release, verify from the URL declared on Google Play, with the app uninstalled and a test account, that an account deletion request is received and answered by the procedure of `assist-privacy-requests`, including the explanation when the guest identity cannot be verified. Publish 4.2 when the version is available.
