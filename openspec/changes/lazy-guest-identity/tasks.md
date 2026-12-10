# Tasks

## 1. App

- [ ] 1.1 Remove anonymous sign-in from bootstrap, Admin logout and rejected-login cleanup, and update the tests that expect a second sign-in, keeping the stale-logout guards. Leave the shared transport unchanged. Verify that catalog sync runs as `anon` without a session.
- [ ] 1.2 Move the Auth admission from `AdminAuthViewModel` into an application-scoped boundary on the shared Supabase client, reserved by Admin login with its rejected-login cleanup, Admin logout and guest sign-in. The ViewModel keeps its commands, feedback and authority. Verify with tests for:
  - an Admin login held pending while a public attempt starts, with no request under the successor identity;
  - a rejected login whose cleanup runs under the login's own reservation and leaves no rejected session installed;
  - a refused guest sign-in reported as an expected, retryable failure.
- [ ] 1.3 Add a domain-facing guest-session operation that reuses the existing sign-in, returns a `Result` with the identity and session, and reuses any existing session including a permanent one. Call it at the public attempt entry, persist the bound identity with the draft's client submission ID, send upload preparation and submit with the bound session's token, and stop on a different or unrecoverable identity. Verify with tests for:
  - sign-in failure sending nothing;
  - a same-guest refresh followed by a successful retry;
  - an account change after a lost response sending nothing;
  - at the HTTP boundary, the bearer actually sent for upload preparation and submit, and the outcome when a successor session is current or its refresh fails;
  - a staff session submitting publicly;
  - an Admin upload after authority loss creating no guest.
- [ ] 1.4 Wire `requestClear` to an explicit "discard and start a new suggestion" action shown only for a draft whose bound identity is unavailable, warning that the earlier submission may already have arrived. Verify that a new client submission ID is created only on that choice and that "Scarta ed esci" is unchanged.

## 2. Website

- [ ] 2.1 On `xmattjus/molise-is-webpage`, update Privacy Policy §3 so the anonymous account is created at the first contribution, not at first use, and deploy it before the app release. Verify the signed-out page on the built site.

## 3. End-to-end acceptance

- [ ] 3.1 On Android and iOS, verify a fresh installation that browses and syncs without creating an account, a first contribution that creates one, and an Admin logout that leaves no session. Hold an Admin login response, navigate with the real controls to the public form, start a submission and release the login before the final submit; no request of the attempt may use the successor identity. Record the evidence before release.
