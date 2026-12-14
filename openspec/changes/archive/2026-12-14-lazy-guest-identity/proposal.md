# Proposal

## Why

The app creates an anonymous Supabase account at every startup and after every Admin logout, although only contributions need an identity. Catalog browsing and sync already work as `anon`. An account per installation is unnecessary personal data, and it would make in-app deletion ([TASK-61](https://app.notion.com/p/42c1b5e75aa781b8bcf2eb93320c93fe), change `delete-guest-account-data`) recreate an account at the next start. This change defines the identity lifecycle on which deletion builds.

## What Changes

- Bootstrap, Admin logout and rejected-login cleanup stop creating anonymous sessions.
- A public submit attempt for a draft not yet bound to an identity obtains a guest identity at its entry when no session exists, and reuses any existing session, including a permanent staff session. A bound draft never creates one.
- The existing Admin Auth admission moves into an application-scoped boundary on the shared Supabase client and remains the only admission for these operations. It covers exactly the operations that can install, replace or end the session: Admin login with its rejected-login cleanup, Admin logout and guest sign-in. Later changes may add session-ending operations to it.
- A public attempt stays bound to the identity it started with: the binding is persisted before upload preparation or submit, every Supabase request of the attempt, upload preparation and submit, carries that session's token, and a different identity stops the attempt before sending the affected request.
- A draft bound to an identity that is no longer available can be explicitly abandoned to start a new suggestion.
- The Privacy Policy update stating that the anonymous account is created at the first contribution continues in #69 (change 7).

## Capabilities

### New Capabilities

- `guest-identity-lifecycle`: on-demand creation of the anonymous identity and exclusion between session-changing operations.

### Modified Capabilities

- `content-submission-draft-persistence`: a submit attempt stays bound to the identity it started with, and a draft bound to an unavailable identity can be explicitly abandoned.
- `command-execution-concurrency`: Admin logout and rejected-login cleanup end with no session instead of restoring an anonymous one.

## Impact

- Flutter: bootstrap, the Admin Auth ViewModel and its admission, a domain-facing guest-session operation, the public submit attempt and the content submission form.
- Supabase: no change; existing grants already serve `anon` reads.
- Website [`xmattjus/molise-is-webpage`](https://github.com/xmattjus/molise-is-webpage): Privacy Policy §3, continuing in #69 (change 7).
- Release: ships in the same app version as `delete-guest-account-data` or earlier.
