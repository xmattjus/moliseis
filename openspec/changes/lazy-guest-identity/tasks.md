# Tasks

## 1. App

- [x] 1.1 Remove anonymous sign-in from bootstrap, Admin logout and rejected-login cleanup, and update the tests that expect a second sign-in, keeping the stale-logout guards. Leave the shared transport unchanged. Verify that catalog sync runs as `anon` without a session.
- [x] 1.2 Move the Auth admission from `AdminAuthViewModel` into an application-scoped boundary on the shared Supabase client, reserved by Admin login with its rejected-login cleanup, Admin logout and guest sign-in. It becomes the only admission for them: the ViewModel derives `canLogin`/`canLogout` from it and keeps only which of its commands holds the reservation, releasing it from its existing settlement barrier. The ViewModel keeps its commands, feedback and authority. Verify with tests for:
  - an Admin login held pending while a public attempt starts, with no request under the successor identity;
  - a guest sign-in pending while Admin login is requested;
  - Admin logout and guest sign-in requested concurrently, in both orders;
  - two incompatible intents before deferred action entry;
  - a rejected login whose cleanup runs under the login's own reservation, requests no second one and leaves no rejected session installed;
  - a reentrant request during settlement notifications;
  - an Auth event while an operation is admitted;
  - a stale callback from a previously enabled control;
  - a refused guest sign-in reported as an expected, retryable failure.

  Run the existing Admin Auth, command admission, authority and session-correlation suites unchanged except for removed anonymous restoration.
- [x] 1.3 Add a domain-facing guest-session operation that reuses the existing sign-in and returns a `Result` with the account identity, not a session. The attempt records the account current when the user's submit intent is accepted, before the form's checkpoint, and reuses that session, including a permanent one; it never adopts an account installed later. Call the operation at the public attempt entry after reading the draft's binding; it creates an identity only for an unbound draft admitted without a session. Persist the bound identity with the draft's client submission ID through the existing draft checkpoint before upload preparation or submit. Send upload preparation and submit with the bound account's current access token, resolved before each request. Stop on a different or unrecoverable identity. Verify with tests for:
  - sign-in failure sending nothing;
  - binding persistence failure sending nothing;
  - the binding surviving a restart between persistence and the first remote request;
  - a draft bound to a lost identity, reopened with no session, causing no anonymous sign-in;
  - a draft bound to A never sent under B;
  - a valid draft saved before this change recovered without a binding and bound to the usable identity by its first attempt;
  - a transient refresh failure keeping the draft and its binding and allowing a retry;
  - a same-guest refresh followed by a successful retry;
  - an account change after a lost response sending nothing;
  - at the HTTP boundary, the bearer actually sent for upload preparation and submit, and the outcome when a successor session is current or its refresh fails;
  - a staff session submitting publicly;
  - an Admin upload after authority loss creating no guest.
- [x] 1.4 Wire `requestClear` to an explicit "discard and start a new suggestion" action shown only for a draft whose bound identity is unavailable, warning that the earlier submission may already have arrived. Verify that the draft can be abandoned only through that choice, that a successful discard opens a new session with a new client submission ID, that the new draft is unbound and may create a guest, and that "Scarta ed esci" is unchanged.

## 2. Website

- [ ] 2.1 On `xmattjus/molise-is-webpage`, update Privacy Policy §3 so the anonymous account is created at the first contribution, not at first use, and deploy it before the app release. Verify the signed-out page on the built site.

## 3. End-to-end acceptance

- [x] 3.1 On Android and iOS, verify a fresh installation that browses and syncs without creating an account, a first contribution that creates one, and an Admin logout that leaves no session. Hold an Admin login response, navigate with the real controls to the public form, start a submission and release the login before the final submit; no request of the attempt may use the successor identity. Record the evidence before release.

### Task 3.1 verification results

Verified on application commit `9ab7cd14544cffab53be6d2bc7f497de6808563f`.

- Production smoke passed on a Pixel 10 Pro emulator (Android 17) and an iPhone 18 Pro simulator (iOS 27.2). Each fresh installation synced and browsed without a session. The first suggestion with one image created exactly one anonymous account and a cold restart reused it. Admin logout and the following cold restart left the app signed out and created no guest account.
- The controlled native integration suite passed both scenarios on both platforms. A sessionless attempt sent no upload or submit request while Admin sign-in was pending. An attempt bound to the existing guest prepared its upload as that guest and stopped before final submit after the Admin session arrived.

Final controlled native regression on application commit `ec153c7d4e5734850e589274d174ced864d4e68a`. All three scenarios passed on a Pixel 10 Pro emulator (Android 17, API 37.2) and an iPhone 18 Pro simulator (iOS 27.2), using Flutter 3.47.5. The tests used the real Supabase SDK, repositories, ViewModels and application controls with a controlled local HTTP transport and temporary ObjectBox stores. A and B are synthetic identities.

- With no initial session, the attempt started while Admin login was held. It sent zero signups, preparations or submissions and kept the draft unbound after B arrived. Only the explicit retry submitted as B.
- With guest A already installed, preparation reached HTTP as A while Admin login was held. Releasing login installed B before final submit. The original attempt sent no further preparation or submit, kept its binding to A, and showed the unavailable-identity notice with submit disabled.
- A sessionless first contribution made one anonymous signup. The Auth reservation was held during signup and available at preparation. ObjectBox held the binding before preparation, and both preparation and submit carried A. The subsequent Admin login installed B, logout carried B, and the session cleared without another signup.
- The passing runs skipped no native scenarios. Earlier attempts hit host disk and ADB failures and an offscreen menu in the new iOS test flow. The controlled upload used a duplicate-asset response. Production smoke evidence above remains specific to the earlier commit.
