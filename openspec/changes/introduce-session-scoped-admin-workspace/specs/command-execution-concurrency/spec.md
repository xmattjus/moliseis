# Admin Command Execution Delta

## ADDED Requirements

### Requirement: Privileged dispatch keeps its admitted principal

Each Admin endpoint phase SHALL require its originating authority and use only that principal's credentials. A later phase SHALL recheck authority. Request preparation SHALL never substitute successor credentials. Server admission and physical settlement remain independent.

#### Scenario: SDK session changes during request preparation
- **WHEN** the shared SDK session changes after a current Admin phase enters request preparation
- **THEN** the request either fails safely or uses only the captured principal's credential
- **AND** the retired authority cannot start another privileged phase or publish effects
- **AND** errors and diagnostics expose no credential

### Requirement: Admin work belongs to continuous authority

Each continuous interval of established Admin authority SHALL have a distinct identity. Loss, replacement or invalidation SHALL end it before private listeners act. A valid same-account refresh SHALL preserve continuity. Admin UI and effects SHALL require the originating live owner and interval independently of reconciliation.

#### Scenario: Authority changes without an intermediate frame
- **WHEN** A loses authority and A or B gains authority before reconciliation, or B directly replaces A
- **THEN** A's old controls and results lose effect authority immediately and the new interval has a fresh Dashboard and private Navigator

#### Scenario: Historical snapshot and live session diverge
- **WHEN** a queued observation invalidates A while a later SDK session is current
- **THEN** the historical observation ends A's interval but cannot grant authority to the successor

#### Scenario: Continuity through refresh and resume
- **WHEN** a valid same-account refresh, metadata notification or normal resume preserves authority
- **THEN** the Workspace retains its authorized presentation

### Requirement: Dashboard validates authority before admission and publication

Each Dashboard SHALL receive its authority before its initial read and keep that binding for its lifetime. Reservation, deferred entry, publication, private feedback and follow-up phases SHALL require the current originating owner and authority. Started work retains its existing settlement contract.

#### Scenario: Old controls before reconciliation
- **WHEN** a retired Dashboard's callback runs before teardown
- **THEN** it admits no refresh, reactivation, selection, recovery or logout and emits no feedback

#### Scenario: Delayed read or follow-up
- **WHEN** a Dashboard read or mutation crosses retirement
- **THEN** the old outcome, pending item and follow-up reads cannot reach or be dispatched by the replacement Dashboard
- **AND** accepted work follows its original settlement contract

### Requirement: Admin editor effects consume current completion once

An Editor SHALL consume effects only from its current execution and originating live presentation. Binding to a previous terminal SHALL not replay it. Save SHALL keep that Editor open. Current successful moderation may close its Editor once. Changed revisions, superseding executions or obsolete dialogs SHALL revoke earlier confirmations.

#### Scenario: Stale confirmation or terminal
- **WHEN** a Save or newer execution invalidates an open confirmation, or a terminal occurs after coverage or retirement
- **THEN** no obsolete confirmation, pop or feedback takes effect
- **AND** a later effect needs current originating authority and the original runtime reporting contract remains in force

#### Scenario: Terminal repeats or is already present on binding
- **WHEN** an old terminal is present at binding or a consumed terminal is observed again
- **THEN** it does not replay feedback or navigation

### Requirement: Current verified session owns Admin authorization

Admin access SHALL require fresh evidence for the current non-anonymous session with Admin metadata exactly true. An unverified cached session SHALL require fresh online authorization before Workspace exposes private content or actions. Validation success and failure SHALL be qualified by current auth evidence and the initiating attempt. Login and logout SHALL update the entry through live authority.

#### Scenario: Cold start with cached or unavailable evidence
- **WHEN** Workspace finds only a cached session, including while offline or following failed validation
- **THEN** it shows safe state and retry without exposing local drafts or admitting private requests
- **AND** successful fresh validation for that session permits entry and stored work is preserved

#### Scenario: Obsolete validation
- **WHEN** current auth evidence changes, a stream error invalidates it or a retry supersedes a held validation, including A to invalid to A
- **THEN** old success cannot grant authority or clear a newer error and old failure cannot replace current evidence

#### Scenario: Fresh login or observed loss
- **WHEN** current evidence establishes or ends authority
- **THEN** the ordinary entry shows one current authorized Dashboard or safe state in place, independent of command-completion timing
- **AND** connectivity loss alone does not invalidate an established interval

#### Scenario: External auth event during password request
- **WHEN** an external auth event occurs while password sign-in is pending
- **THEN** the live owner observes the actual client session immediately and a later completion cannot install its captured response as authority

#### Scenario: Wrong password
- **WHEN** password sign-in returns an expected authentication exception
- **THEN** it is logged and exposed as an expected Result failure, without unexpected-error reporting

#### Scenario: Sign-out failure with real session remaining
- **WHEN** sign-out fails and a non-anonymous session remains current
- **THEN** the failure is logged, restoration respects the existing session, and logout exposes expected restore failure

#### Scenario: Sign-out failure after session clearance
- **WHEN** sign-out logs an expected failure after clearing the session and anonymous restoration succeeds
- **THEN** logout succeeds according to the final anonymous session

#### Scenario: Anonymous restoration fails
- **WHEN** anonymous restoration has an expected authentication failure
- **THEN** it is logged, no anonymous session is fabricated, and logout returns expected failure if final session is not anonymous

### Requirement: Dashboard entry and manual refresh retain their presentation

Dashboard SHALL load submissions once on authorized entry. Manual refresh and retry SHALL use the selected list under ordinary admission. Toolbar and pull refresh SHALL share one centered `EmptyView.loading` with `Caricamento in corso` and an accessible `Annulla` action. An accepted pull callback SHALL await its own execution's safe settlement.

#### Scenario: Initial loading and empty result
- **WHEN** a new dashboard begins its first request then returns an empty list
- **THEN** loading is shown before deferred action entry and then the existing empty state is shown

#### Scenario: Initial failure and retry
- **WHEN** the first request fails and the user retries
- **THEN** the existing error/retry UI appears and one new read is admitted after settlement

#### Scenario: Refresh retains existing submissions
- **WHEN** a refresh fails with previously displayed submissions
- **THEN** those rows are retained and become visible again after any admitted manual-refresh loading presentation ends; the existing main-list error visibility policy is preserved

#### Scenario: Refresh ignored sources with retained data
- **WHEN** ignored-source refresh fails with existing sources
- **THEN** retained sources and the existing ignored-source error/retry feedback become visible again after any admitted manual-refresh loading presentation ends; outside that presentation their existing visibility policy is preserved

#### Scenario: REF-01 Toolbar refresh communicates admitted progress
- **GIVEN** the selected list can admit a manual read
- **WHEN** the toolbar refresh is activated in compact or wide layout
- **THEN** only the selected list is requested and the shared centered manual-refresh presentation appears with a single indicator, the AppBar visible and the entire filter bar and previous list, empty or error content hidden
- **AND** loading remains correctly centered in the available content region in compact and wide layouts, with enlarged text and after scrolling, until safe settlement or presentation revocation; no route replacement is introduced

#### Scenario: REF-02 Pull refresh waits for its own safe settlement
- **GIVEN** the selected list can admit a pull refresh
- **WHEN** the native pull interaction begins
- **THEN** it displays the same loading presentation as REF-01 without a simultaneous native pull spinner, and its callback awaits that exact admitted execution's safe settlement
- **AND** the pull gesture, nested scrolling and notification-depth behavior remain functional; presentation revocation does not prematurely complete or strand the admitted callback

#### Scenario: REF-03 Accepted success is quiet
- **WHEN** an admitted manual refresh successfully settles
- **THEN** the intended list updates, progress ends and no success Snackbar is shown

#### Scenario: REF-04 Expected failure retains usable data
- **GIVEN** a manual refresh owns current presentation authority
- **WHEN** its admitted read settles with an expected application failure
- **THEN** loading ends, the filters and retained selected content become available again, and one established custom error notification appears without resetting the local filter

#### Scenario: REF-05 Handled unexpected failure preserves reporting
- **WHEN** an admitted manual read settles through its existing handled unexpected-error channel under live presentation authority
- **THEN** the same user-facing error feedback appears once while the original command retains sole runtime reporting ownership
- **AND** presentation causes no additional capture, throw or fabricated domain result

#### Scenario: REF-06 Unavailable admission is silent
- **GIVEN** the relevant lane is busy or coordinated reactivation excludes external reads
- **WHEN** another manual refresh is requested
- **THEN** it starts no repository call, does not join or restart the accepted read, and causes no new success, error or loading feedback

#### Scenario: REF-07 Retained data and retry
- **WHEN** manual refresh fails after previously loading data and a later retry is admitted
- **THEN** retained rows and local status selection are available again after loading ends, and retry requests only the affected read

#### Scenario: REF-08 Independent read lanes remain independent
- **WHEN** manual submissions and ignored-source reads overlap after selection changes
- **THEN** each lane retains its own single-flight admission and settlement without cancelling the other
- **AND** visible loading belongs only to the current selection authority; revoking an earlier presentation does not cancel either accepted execution

#### Scenario: REF-09 Selection changes are not reverted
- **WHEN** a user changes status or selected list before a manual read settles
- **THEN** the old loading presentation is revoked and normal content for the current selection returns; accepted data can commit through existing ownership, but completion never restores the old selection

#### Scenario: REF-10 Obsolete presentation cannot emit feedback
- **GIVEN** a manual refresh belongs to the originating Dashboard, continuous authority and current list selection
- **WHEN** Dashboard coverage by its Editor, owner retirement or selection change revokes that presentation before settlement
- **THEN** stale loading is removed and no obsolete error notification is published, even if the same account or filter later returns; an old completion cannot clear a newer presentation or alter the current selection
- **AND** accepted physical work and private settlement remain intact

#### Scenario: REF-11 Reactivation retains mandatory refresh ordering
- **WHEN** source reactivation commits while manual intents are refused
- **THEN** its ignored-then-submissions reads still run under their existing reservation and publish mutation readiness only after their safe settlement
- **AND** those internal reads do not generate manual-refresh feedback


#### Scenario: Hidden refresh content is unavailable to interaction and accessibility
- **GIVEN** an admitted manual refresh owns the loading presentation
- **WHEN** the filter bar and previous content are hidden
- **THEN** they are not visible, cannot be interacted with or receive keyboard focus, and are excluded from accessibility traversal
- **AND** restoration preserves appropriate data, selection and relevant scroll state without requiring every widget to remain mounted or retain element identity


#### Scenario: Dismiss pending manual-refresh presentation without cancelling execution
- **GIVEN** a toolbar or pull refresh has been admitted and remains pending, possibly indefinitely
- **WHEN** the user activates its accessible `Annulla` action
- **THEN** its loading presentation disappears immediately and retained filters and content become visible, interactive, keyboard-focusable and accessible again with appropriate selection and scroll state
- **AND** the original read remains admitted and pending without another repository request, fabricated cancellation or completion; a pull callback still awaits that exact execution's safe settlement
- **AND** the independent lane remains available through normal authorized admission while the original lane retains its single-flight restriction, and ordinary Back/navigation behavior remains available
- **AND** eventual results follow existing ViewModel publication and safe-settlement rules, but dismissed or obsolete presentation callbacks cannot recreate loading, show stale feedback, dismiss a newer presentation or change current selection
- **AND** route authority and independently owned recovery card state are unchanged

#### Scenario: REF-12 Other reads retain ordinary presentation
- **WHEN** initial, retry, filter-triggered, Editor-return or reactivation reads start
- **THEN** they do not acquire the manual-refresh waiting surface and retain existing list rendering and retry behavior

### Requirement: Normal Editor return requests best-effort Dashboard refresh

Ordinary Editor return SHALL request one best-effort submissions refresh on its originating authorized Dashboard regardless of result or edits, followed by ignored sources only if still selected. Ordinary admission applies and busy refusal SHALL create no retained demand or waiter. Manual refresh and retry SHALL remain available.

#### Scenario: Editor returns normally
- **WHEN** the Dashboard's local Editor completes a normal return
- **THEN** one eligible refresh is requested, even for an untouched Editor
- **AND** a busy lane may refuse it, accepted failure follows the existing list/reporting policy without automatic retry, and an assertion cannot authorize another phase

#### Scenario: Progress closes or owner retires
- **WHEN** Progress returns to its Editor or a retired presentation completes
- **THEN** no Dashboard Editor-return refresh is requested
- **AND** a previously accepted read still settles through its original owner without an obsolete follow-up

## MODIFIED Requirements

### Requirement: Admin editor Save success identifies the persisted draft

Save SHALL capture the immutable field snapshot and exact account, session, target and replay identity at admission. A successful response SHALL confirm only that execution's captured work. It SHALL keep the Editor open and preserve later edits. Confirmed Create identity SHALL be adopted by its original session under the existing durable adoption contract, without automatic follow-up Save.

#### Scenario: Newer draft while Save is pending

- **WHEN** Save persists revision A while newer revision B exists locally
- **THEN** B remains unconfirmed and visible and the Editor stays open
- **AND** no automatic later Save can persist B

#### Scenario: Snapshot and original identity

- **WHEN** accepted Save inputs or nested description data are changed before deferred entry
- **THEN** the accepted immutable snapshot and its captured owner and replay identity determine the request
- **AND** confirmed adoption makes a later explicit Save of that same session target the adopted remote record

### Requirement: Logout availability matches shared Auth admission

Logout SHALL reflect the shared Auth admission boundary in the UI. Definitive admission SHALL require its live originating control. Deferred SDK sign-out SHALL recheck the captured authority and current session before dispatch. Obsolete intents SHALL cause no sign-out or feedback.

#### Scenario: Logout unavailable during local login
- **WHEN** another Auth operation owns admission, including a login whose fresh authority already opened Dashboard
- **THEN** compact and wide Logout controls are disabled and a stale callback admits nothing

#### Scenario: Stale enabled logout callback
- **WHEN** a previously enabled Logout callback runs after another Auth operation reserves admission
- **THEN** definitive admission rejects it without sign-out or feedback

#### Scenario: Reentrant admitted logout navigation
- **WHEN** accepted logout loses its originating authority or live-session correlation before SDK invocation
- **THEN** it does not sign out the successor or publish obsolete feedback

### Requirement: Rejected login cleanup requires attempt correlation

A login SHALL succeed only with a correlated current attempt session and current Admin authorization. Its SDK response SHALL supply correlation evidence, never authorization. Rejected-account cleanup SHALL require a live owner and the same correlated current non-Admin session immediately before invocation. Missing or replaced-session evidence SHALL yield expected login failure without cleanup or session replacement.

#### Scenario: Correlated Admin login
- **WHEN** response identity and session demonstrably match the current attempt session and the current user is Admin
- **THEN** login succeeds using current-session authorization without installing the response as state

#### Scenario: Correlated rejected login
- **WHEN** response A and the actual current session demonstrate the same non-Admin login attempt
- **THEN** cleanup can start once after a final live correlation check, anonymous restoration requires an absent session, and login remains access denied

#### Scenario: Different current Admin identity
- **WHEN** login returns A but actual current session belongs to B Admin
- **THEN** A's login reports expected session-changed failure, sign-out and anonymous restoration are not started, and only current valid evidence for B can establish Admin authority

#### Scenario: Different current nonadmin identity
- **WHEN** login returns A but actual current session belongs to distinct B non-Admin
- **THEN** A's login reports expected failure with zero cleanup calls on B and no Admin authorization

#### Scenario: Missing login correlation evidence
- **WHEN** response user/session evidence is absent, inconsistent, or no longer identifies the current attempt session, even with the same user ID
- **THEN** login reports expected unverifiable-session failure without cleanup, anonymous restoration or false success, while actual client session remains authoritative

#### Scenario: Reentrant identity change before cleanup
- **WHEN** notification or logging replaces correlated A with B before sign-out invocation
- **THEN** a final correlation check after all callbacks rejects cleanup of B, with no yield or application callback between that guard and an eligible invocation

#### Scenario: External identity after cleanup entry
- **WHEN** guarded cleanup has already entered sign-out and an external event establishes B
- **THEN** the owner does not claim cancellation or atomic session protection, preserves actual B on settlement, and starts no anonymous restoration while B exists

#### Scenario: Revoked before rejected-account cleanup
- **WHEN** the owner is revoked after password completion but before cleanup invocation
- **THEN** no sign-out, restore, state publication or follow-up phase starts from the revoked owner

## REMOVED Requirements

### Requirement: Admin navigation follows session once

**Reason**: Auth changes render inside the one Workspace entry.
**Migration**: Use current authority and the ordinary landing Back policy.

### Requirement: Admin editor navigation consumes current completion once

**Reason**: Save-close latch scenarios are retired.
**Migration**: Apply the Admin editor effects consume current completion once requirement.

### Requirement: Actual Supabase session owns Admin authorization

**Reason**: Fresh correlation replaces cached authority and the duplicate cleanup scenarios belong to rejected-login correlation.
**Migration**: Apply the Current verified session owns Admin authorization requirement.

### Requirement: Dashboard entry and refresh consumers retain behavior

**Reason**: The manual and entry behavior remains while old location-driven return scenarios move to the single local return contract.
**Migration**: Apply the Dashboard entry and manual refresh retain their presentation requirement.

### Requirement: Editor return requests best-effort dashboard refresh

**Reason**: Revision-batch cases are replaced by ordinary admission and one local return.
**Migration**: Apply the Normal Editor return requests best-effort Dashboard refresh requirement.
