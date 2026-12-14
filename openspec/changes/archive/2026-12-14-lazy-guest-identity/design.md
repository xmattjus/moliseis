# Design

## Context

- **Anonymous access.** Catalog tables and `get_content_sync_cursor` are readable by `anon`, and no RPC is granted only to `authenticated`. Only `prepare-cloudinary-upload` and `submit-content` need a user.
- **Today's creation points.** `ensureAnonymousSupabaseSession` runs at bootstrap (`main.dart`), after Admin logout and after rejected-login cleanup (`AdminAuthViewModel`). It swallows `AuthException` and accepts any current user; a startup failure leaves the submit to fail with 401.
- **Existing admission.** `AdminAuthViewModel` holds the only Auth reservation (`_active`) behind `canLogin`, `requestLogin` and `requestLogout`. It is taken synchronously before the deferred command entry and released only by the settlement barrier, never by Auth events. Rejected-login cleanup runs inside the login command under that reservation.
- **Draft checkpoint.** A submit attempt already checkpoints its draft through the draft repository before the first upload.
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

A domain-facing guest-session operation runs at the entry of each public submit attempt, before the first upload or before a submit without photos. The attempt reads the draft's bound identity first and only then decides whether a session may be created:

| Draft | Session | Outcome |
|---|---|---|
| Unbound | None | Anonymous sign-in, then bind |
| Unbound | Usable, including a permanent staff session | Reuse it, then bind |
| Bound to A | A usable | Continue under A |
| Bound to A | A recoverable through the SDK (stored session, refresh pending or failing transiently) | Recover A through the SDK; a transient failure is an expected, retryable error that keeps the draft |
| Bound to A | B current | Stop before sending; keep the draft |
| Bound to A | No session for A remains after SDK recovery settled | Stop before sending, without anonymous sign-in; offer explicit abandonment |

Only an unbound draft can trigger anonymous sign-in. A sign-in failure is an expected, retryable error that keeps the draft. Public contribution stays available to staff who left the Workspace without logging out.

### One session-changing operation at a time

The operations that can install, replace or end the session are Admin login with its rejected-login cleanup, Admin logout and guest sign-in. They share the existing Auth admission, whose reservation moves from `AdminAuthViewModel` into an application-scoped boundary on the shared Supabase client. That boundary becomes the only source of mutual exclusion for these operations: the ViewModel keeps no gate of its own, derives `canLogin` and `canLogout` from it, and only remembers which of its commands holds the reservation so that its settlement barrier can release it. A later change may add a session-ending operation to it. Reads and token refreshes are not reserved.

The existing guarantees carry over unchanged:
- the reservation is taken synchronously before deferred action entry, and a duplicate or conflicting intent is refused without queuing;
- it is released only after safe settlement, outside the old execution stack, so a reentrant request during settlement notifications cannot reopen it early;
- Auth events never release it;
- a rejected login keeps its single reservation until its cleanup completes, and cleanup never acquires a second one;
- stale enabled controls, obsolete intents and successor-session guards keep refusing as today.

Guest sign-in holds the reservation only until its own sign-in settles; the rest of the attempt is protected by its binding. The Admin ViewModel keeps its commands, feedback and editorial authority. While any of these operations is admitted, the others are refused; a refused guest sign-in reports an expected, retryable failure.

### Binding the attempt

The attempt captures the identity and session it started with and records the identity next to the draft's client submission ID, across restarts. For an unbound draft, the binding is written by the attempt's existing draft checkpoint, which must succeed before upload preparation or submit is sent; if it fails, the attempt stops before upload preparation or submit, even if guest sign-in already succeeded. No second store is added. Each remote request of the attempt, upload preparation and submit, carries that session's access token explicitly. Because the HTTP client still reads the current session, a failed refresh of a successor session can abort the request before sending; HTTP-boundary tests pin both the bearer actually sent and that abort.

A token refresh is accepted only for the same identity. If the current identity differs, or the bound session can no longer be refreshed, the attempt stops with an expected error before sending the affected request, and the draft is kept. Idempotency by user and client submission ID is therefore preserved.

*Implementation note:* the binding is the account ID. The guest-session operation returns that identity, not a session object.
- The attempt records the account current when the user's submit intent is accepted, before the form's checkpoint. It expects the draft's binding or, for an unbound draft, that account, and never adopts an account installed later: a mismatch stops it before binding or sending. An attempt admitted without a session creates an identity only if no session is current at the checks made immediately before guest sign-in.
- Before each Supabase request, the transport awaits the SDK's current session. If it belongs to the bound account, it sends that session's access token as an explicit bearer, refreshed if needed. Otherwise it refuses without sending that request.
- The installed SDK restores the persisted session as-is at initialization, even when expired. A retryable refresh failure keeps it; a rejected refresh removes it. So the current session's account is the bound identity during recovery and is absent only once the identity is definitively lost.
- The form follows Auth changes through the repository and republishes only when the binding's availability differs from the one last published.

### Leaving a draft bound to an unavailable identity

A bound identity is unavailable when another identity is current or no session for it remains after SDK recovery settled; a transient refresh or network failure is not unavailability. Only in that case, the form offers an explicit "discard and start a new suggestion" action through the existing explicit discard boundary (`requestClear`, currently unwired). The action explains that the earlier submission may already have arrived. Only that choice abandons the draft; a successful discard opens a new session with a new client submission ID. Completing local retirement of a submission acknowledged in the open form remains possible without it. The ordinary "Scarta ed esci" restoring the checkpoint is unchanged.

*Alternatives considered:* keeping startup creation, which keeps an account for every installation that never contributes and recreates one after a deletion; and creating the session inside the shared repository, which changes the Admin upload path.

### Drafts from before this change

A valid draft saved before this change is recovered without a binding. Its first later attempt binds it to the identity usable at that moment, and the guarantees above apply from then on. A legacy draft cannot tell whether an earlier, ambiguous attempt ran under that identity, so duplicate protection for attempts made before the upgrade is not promised. This limit predates the change; no migration, backend lookup across accounts or forced abandonment is added.

## Risks / Trade-offs

- **First contribution needs Auth.** A sign-in failure now surfaces at submit instead of startup. → It is an expected, retryable failure that keeps the draft.
- **A pending guest sign-in holds the admission.** Guest sign-in runs only without a session, so no Admin session can need logging out meanwhile, but Admin login is refused until the sign-in settles. The app sets no Auth timeout: iOS `URLSession` fails a stalled request after its default 60 s, while the Dart IO fallback used on Android without Play Services has no read timeout. → Accepted. Releasing the admission on a timer could let a late sign-in install a session outside it, so the reservation is held until the SDK call settles.
- **Lost identities.** Reinstalling, clearing app data or signing in as Admin leaves an earlier guest unreachable in-app. → Unchanged from today; the explicit abandonment avoids a stuck draft.
- **Legacy drafts.** An ambiguous attempt made before the upgrade under another identity can still produce a duplicate. → Accepted; it is the existing idempotency limit.
- **Staff contributing publicly.** A staff session submits under its permanent identity, as today.

## Migration Plan

1. Update Privacy Policy §3 on the website (continues in #69, change 7).
2. Release the app. Installations upgraded with an existing anonymous session keep it; new installations create none until they contribute.

To roll back, restore bootstrap creation. No data migration is involved.
