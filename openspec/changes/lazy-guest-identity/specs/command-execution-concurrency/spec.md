## MODIFIED Requirements

### Requirement: Admin session intents share synchronous admission

Admin login and logout SHALL use the application-scoped Auth admission shared with guest sign-in, as their only admission boundary. While either is admitted, duplicate and conflicting local intents SHALL be rejected before deferred action entry, without queuing, changing snapshots or replacing credentials. Admission SHALL remain reserved through safe execution settlement. Authentication events SHALL not reopen admission.

#### Scenario: Duplicate password intent before action entry
- **WHEN** a second login is requested before the first deferred action starts
- **THEN** only the first credentials are used and exactly one sign-in is issued

#### Scenario: Login during logout
- **WHEN** login is requested while sign-out is pending
- **THEN** login is rejected without retaining its credentials or queuing another sign-in

#### Scenario: Logout during login
- **WHEN** logout is requested while password sign-in or rejected-account cleanup is pending
- **THEN** logout is rejected and no independent sign-out is queued

#### Scenario: Guest sign-in pending
- **WHEN** login or logout is requested while a guest sign-in holds the admission
- **THEN** it is rejected without retaining credentials or queuing a sign-in or sign-out

#### Scenario: Duplicate logout
- **WHEN** logout is requested twice before settlement
- **THEN** one sign-out runs and the original execution state is preserved

#### Scenario: Reentrant settlement
- **WHEN** a consumer requests another operation during terminal or running-state notification
- **THEN** admission cannot reopen inside an old execution stack that could clear the next execution's busy state

### Requirement: Rejected login cleanup requires attempt correlation

A login SHALL succeed only with a correlated current attempt session and current Admin authorization. The returned snapshot SHALL never substitute for qualifying live SDK evidence. Rejected-account cleanup SHALL require a live owner and the same correlated current non-Admin session immediately before invocation. Missing or replaced-session evidence SHALL yield expected login failure without cleanup or session replacement.

#### Scenario: Correlated Admin login
- **WHEN** a fresh Admin password grant correlates to the current attempt and qualifying live account, session and credential
- **THEN** login may use that fresh grant as online evidence under Current verified session owns Admin authorization and does not install the returned snapshot as state

#### Scenario: Correlated rejected login
- **WHEN** response A and the actual current session demonstrate the same non-Admin login attempt
- **THEN** cleanup can start once after a final live correlation check, no anonymous session is created afterwards, and login remains access denied

#### Scenario: Different current Admin identity
- **WHEN** login returns A but actual current session belongs to B Admin
- **THEN** A's login reports expected session-changed failure, sign-out is not started, and only current valid evidence for B can establish Admin authority

#### Scenario: Different current nonadmin identity
- **WHEN** login returns A but actual current session belongs to distinct B non-Admin
- **THEN** A's login reports expected failure with zero cleanup calls on B and no Admin authorization

#### Scenario: Missing login correlation evidence
- **WHEN** response user/session evidence is absent, inconsistent, or no longer identifies the current attempt session, even with the same user ID
- **THEN** login reports expected unverifiable-session failure without cleanup or false success, while actual client session remains authoritative

#### Scenario: Reentrant identity change before cleanup
- **WHEN** notification or logging replaces correlated A with B before sign-out invocation
- **THEN** a final correlation check after all callbacks rejects cleanup of B, with no yield or application callback between that guard and an eligible invocation

#### Scenario: External identity after cleanup entry
- **WHEN** guarded cleanup has already entered sign-out and an external event establishes B
- **THEN** the owner does not claim cancellation or atomic session protection and preserves actual B on settlement

#### Scenario: Revoked before rejected-account cleanup
- **WHEN** the owner is revoked after password completion but before cleanup invocation
- **THEN** no sign-out, state publication or follow-up phase starts from the revoked owner

### Requirement: Current verified session owns Admin authorization

Admin access SHALL require a current non-anonymous SDK session with valid account and session correlation, Admin metadata exactly true, and fresh online authorization for that evidence. The application Auth owner SHALL own one pending verification and qualify its result against the active attempt and live evidence. An `AuthRetryableFetchException` SHALL never establish, restore or transfer authority. Login and logout SHALL follow live authority.

#### Scenario: Cold start with cached or unavailable evidence
- **WHEN** Workspace finds only a cached session, including while offline or following failed validation
- **THEN** it shows safe state and retry without exposing local drafts or admitting private requests
- **AND** only fresh qualifying evidence permits entry. Cached metadata, a returned session or refresh result, account equality alone and obsolete evidence confer no authority. Stored work is preserved.

#### Scenario: Cold-start credential refresh and retry
- **WHEN** validation needs a fresh online user lookup for an unverified session, including while SDK session recovery is in flight
- **THEN** validation obtains usable credentials through SDK `getSession()`, sharing any required refresh work, and rechecks live session evidence and attempt ownership before using those credentials for the lookup
- **AND** retryable failure for the current unverified attempt leaves private entry unavailable with explicit retry. Delivery after revocation cannot revive authority.

#### Scenario: Pending validation
- **WHEN** a validation request remains unsettled
- **THEN** the entry exposes no private content and ordinary Back remains available
- **AND** entry retirement leaves the application-owned verification in flight. A still-valid completion may establish authority without an entry, and a later entry reconciles before using the grant
- **AND** neither completion nor departure drives navigation or effects for a retired presentation. Unadmitted verification callbacks from a retired entry cannot start an attempt. A successor can share the pending verification without being cancelled by its predecessor
- **AND** an indefinitely pending transport depends on SDK settlement or app restart

#### Scenario: Online Admin with stale cached SDK metadata
- **WHEN** a fresh online lookup confirms Admin while its correlated live SDK session still has non-qualifying role metadata
- **THEN** the lookup alone grants no authority. The matching application-owned attempt may perform one correlated SDK session refresh for that evidence
- **AND** a grant requires re-reading qualifying live evidence for the same authentication session and account and fresh online authorization for the resulting credential. Neither an obsolete result nor a replacement snapshot inherits a grant
- **AND** refresh failure or continuing non-qualification leaves the safe unverified presentation with explicit Retry that can refresh the evidence, or reauthentication. The attempt does not automatically loop or bypass a current explicit-retry requirement

#### Scenario: Malformed verification response
- **WHEN** the SDK cannot decode the refresh or online lookup response used in verification
- **THEN** the matching attempt settles without granting authority, current retry remains available and an obsolete failure cannot modify successor state
- **AND** the original cause and stack are reported through the responsible diagnostics boundary without credential disclosure or duplicate remote capture from the two delivery paths

#### Scenario: Same-account refresh during validation
- **WHEN** a qualifying same-account refresh changes live evidence during validation
- **THEN** validation continues with that evidence or is superseded by a current attempt under the same correlation rules
- **AND** any SDK observation used in place of a fresh lookup independently satisfies the same freshness, exact-session, non-anonymous and strict Admin metadata requirements

#### Scenario: Obsolete validation
- **WHEN** auth evidence is replaced or invalidated, or logout, Auth-owner disposal, refresh or retry invalidates or supersedes a held verification, including across A → invalid → A
- **THEN** old success cannot grant authority or clear a newer error and old failure cannot replace current evidence

#### Scenario: Fresh login or observed loss
- **WHEN** current evidence establishes or ends authority
- **THEN** the ordinary entry shows one current authorized Dashboard or safe state in place, independent of command-completion timing

#### Scenario: External auth event during password request
- **WHEN** an external auth event occurs while password sign-in is pending
- **THEN** the live owner observes the actual client session immediately and a later completion cannot install its captured response as authority

#### Scenario: Wrong password
- **WHEN** password sign-in returns an expected authentication exception
- **THEN** it is logged and exposed as an expected Result failure, without unexpected-error reporting

#### Scenario: Session remains when logout determines its result
- **WHEN** the application Auth owner is live, sign-out returns normally or with a logged expected failure, and a session is current when the logout action determines its result, whether the original session or a successor installed meanwhile
- **THEN** that session is respected and logout exposes expected failure
- **AND** if the original non-anonymous session remains installed, its Admin authority is not automatically re-established. Explicit retry requires fresh authorization

#### Scenario: No session remains when logout determines its result
- **WHEN** the application Auth owner is live, sign-out completes normally or with a logged expected failure, and no session is current when the logout action determines its result
- **THEN** logout succeeds and no anonymous session is created

#### Scenario: Anonymous restoration fails
- **WHEN** logout or rejected-login cleanup ends the current session
- **THEN** no anonymous sign-in is attempted, so no restoration failure can occur, and the outcome depends only on sign-out

### Requirement: Logout availability matches shared Auth admission

Logout SHALL use the shared Auth gate and require a live originating control and any Admin interval that authorizes it at admission. Admission withdraws private Admin authority without invalidating its own reservation. SDK sign-out SHALL require the still-valid admitted reservation, live application Auth owner and current authentication-session evidence matching the captured session. Obsolete intents SHALL cause no sign-out or feedback.

#### Scenario: Logout unavailable during local login
- **WHEN** another Auth operation owns admission, including a login whose fresh authority already opened Dashboard
- **THEN** compact and wide Logout controls are disabled and a stale callback admits nothing

#### Scenario: Stale enabled logout callback
- **WHEN** a previously enabled Logout callback runs after another Auth operation reserves admission
- **THEN** definitive admission rejects it without sign-out or feedback

#### Scenario: Admitted logout withdraws private authority before invocation
- **WHEN** a current Logout is admitted and its captured authentication session remains live
- **THEN** private authority is withdrawn immediately and the application's still-valid reservation invokes SDK sign-out exactly once
- **AND** the deliberate withdrawal and resulting presentation retirement do not invalidate that reservation

#### Scenario: Reentrant admitted logout navigation
- **WHEN** a reentrant notification or navigation occurs before deferred sign-out
- **THEN** only the still-valid reservation under the live application Auth owner and matching captured session can invoke sign-out
- **AND** replacement, invalidation of the captured session, supersession of the intent or Auth-owner disposal prevents an obsolete invocation
- **AND** no obsolete result publishes effects or signs out a successor session
