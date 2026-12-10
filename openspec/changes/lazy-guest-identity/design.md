# Design

## Context

- **Anonymous access.** Catalog tables and `get_content_sync_cursor` are readable by `anon`, and no RPC is granted only to `authenticated`. Only `prepare-cloudinary-upload` and `submit-content` need a user.
- **Today's creation points.** `ensureAnonymousSupabaseSession` runs at bootstrap (`main.dart`), after Admin logout and after rejected-login cleanup (`AdminAuthViewModel`). It swallows `AuthException` and accepts any current user; a startup failure leaves the submit to fail with 401.
- **Existing admission.** `AdminAuthViewModel` reserves one admission behind `canLogin`, `requestLogin` and `requestLogout`. Rejected-login cleanup runs inside the login command.
- **Transport.** In the installed `supabase` 2.16.2, the authenticated HTTP client always reads the current session before sending and keeps an explicit `Authorization` header.
- **Idempotency.** Submissions are unique by user and client submission ID.

## Goals / Non-Goals

**Goals.**
- No identity until the first contribution.
- At most one session-changing operation at a time.
- No request of a public attempt sent under an identity other than the one it started with.

**Non-Goals.**
- Reserving reads or token refreshes.
- Changing Admin authority rules beyond the end of anonymous restoration.
- Deleting identities, which belongs to `delete-guest-account-data`.

## Decisions

### Starting a public attempt

Bootstrap and Admin logout stop creating anonymous sessions. The shared upload and submit transport never creates a session, so Admin uploads keep using the Admin session and never fall back to a guest.

A domain-facing guest-session operation runs at the entry of each public submit attempt, before the first upload or before a submit without photos:
- with no session, it signs in anonymously and reports a failure as an expected, retryable error that keeps the draft;
- with an existing session, including a permanent staff session, it reuses it as today. Public contribution stays available to staff who left the Workspace without logging out.

### One session-changing operation at a time

The operations that can install, replace or end the session are Admin login with its rejected-login cleanup, Admin logout and guest sign-in. They share the existing Auth admission, whose reservation moves from `AdminAuthViewModel` into an application-scoped boundary on the shared Supabase client. A later change may add a session-ending operation to it. Reads and token refreshes are not reserved.

A rejected login keeps its single reservation until its cleanup completes; cleanup never acquires a second one. The Admin ViewModel keeps its commands, feedback and editorial authority. While any of these operations is admitted, the others are refused; a refused guest sign-in reports an expected, retryable failure.

### Binding the attempt

The attempt captures the identity and session it started with and records the identity next to the draft's client submission ID, across restarts. Each remote request of the attempt, upload preparation and submit, carries that session's access token explicitly. Because the HTTP client still reads the current session, a failed refresh of a successor session can abort the request before sending; HTTP-boundary tests pin both the bearer actually sent and that abort.

A token refresh is accepted only for the same identity. If the current identity differs, or the bound session can no longer be refreshed, the attempt stops with an expected error before sending anything, and the draft is kept. Idempotency by user and client submission ID is therefore preserved.

### Leaving a draft bound to an unavailable identity

Only in that case, the form offers an explicit "discard and start a new suggestion" action through the existing explicit discard boundary (`requestClear`, currently unwired). The action explains that the earlier submission may already have arrived. Only that choice creates a new client submission ID. The ordinary "Scarta ed esci" restoring the checkpoint is unchanged.

*Alternatives considered:* keeping startup creation, which keeps an account for every installation that never contributes and recreates one after a deletion; and creating the session inside the shared repository, which changes the Admin upload path.

## Risks / Trade-offs

- **First contribution needs Auth.** A sign-in failure now surfaces at submit instead of startup. → It is an expected, retryable failure that keeps the draft.
- **Lost identities.** Reinstalling, clearing app data or signing in as Admin leaves an earlier guest unreachable in-app. → Unchanged from today; the explicit abandonment avoids a stuck draft.
- **Staff contributing publicly.** A staff session submits under its permanent identity, as today.

## Migration Plan

1. Update Privacy Policy §3 on the website.
2. Release the app. Installations upgraded with an existing anonymous session keep it; new installations create none until they contribute.

To roll back, restore bootstrap creation. No data migration is involved.
