# Admin Command Execution Delta

## ADDED Requirements

### Requirement: Privileged dispatch keeps its admitted principal

Each Admin endpoint phase SHALL recheck live originating authority, its qualifying principal and usable credentials after any needed SDK refresh. Without usable credentials it SHALL fail safely before dispatch, even with current local authority. Request preparation SHALL never substitute successor credentials. Server admission and physical settlement remain independent.

#### Scenario: SDK session changes during request preparation
- **WHEN** the shared SDK session changes after a current Admin phase enters request preparation
- **THEN** the request either fails safely or uses only the captured principal's credential
- **AND** the retired authority cannot start another privileged phase or publish effects
- **AND** errors and diagnostics expose no credential

#### Scenario: Credential unavailable at final invocation
- **WHEN** preparation succeeds or settles but the current originating credential is absent, malformed or expired at the final invocation check
- **THEN** no unusable request enters the SDK
- **AND** credential unavailability or expiry alone leaves an otherwise qualifying interval and editing work intact

#### Scenario: Malformed response during credential preparation
- **WHEN** the SDK cannot decode a credential refresh response
- **THEN** the operation safely releases its admission, reports the original failure through its responsible boundary and issues no request
- **AND** explicit retry remains available under current admission and unrelated programming errors retain unexpected-error handling

### Requirement: Admin work belongs to continuous authority

Established Admin authority SHALL have a distinct identity per continuous interval. The application Auth owner SHALL reconcile against live session evidence at Auth notifications and stream errors, Workspace entry, relevant resume, private operation admission, final privileged invocation and private publication or effects. Observed contradiction SHALL withdraw the interval before private listeners act. Admitted Logout and correlated current denial follow their specific withdrawal rules.

#### Scenario: Authority changes without an intermediate frame
- **WHEN** reconciliation observes session removal, invalidation, demotion or replacement, and the same or another account later gains authority before the next frame
- **THEN** old controls and results lose effect authority immediately and the new interval has a fresh Dashboard and private Navigator

#### Scenario: Historical snapshot and live session diverge
- **WHEN** a queued Auth notification, including a delayed signed-out notification, arrives while the live session still qualifies for the established interval
- **THEN** the notification alone cannot end the interval or grant authority
- **AND** an unobserved historical change supplies no independent revocation rule

#### Scenario: Continuity through refresh and resume
- **WHEN** reconciliation on refresh, notification or resume sees qualifying current evidence for the same authentication session
- **THEN** the Workspace retains its authorized presentation

#### Scenario: Retryable failure during established authority
- **WHEN** a retryable transport or service failure arrives without a live contradiction
- **THEN** the exact interval, Workspace and active Editor stay current, including uncheckpointed fields and any outstanding explicit checkpoint obligation
- **AND** a subsequent qualifying same-session refresh keeps that interval. Dispatch still requires usable credentials

#### Scenario: Unexpected stream error without contradiction
- **WHEN** a current, obsolete or replayed SDK stream error arrives while the live session still qualifies
- **THEN** authority and current work remain available
- **AND** the error is handled at the applicable diagnostics boundary, cannot authorize entry and does not relax dispatch credential checks

#### Scenario: Error arrives with contradictory or silently replaced live evidence
- **WHEN** a stream error or another reconciliation boundary sees absent, foreign, replaced or non-qualifying live evidence
- **THEN** the interval is withdrawn based on that evidence regardless of which notification or error triggered reconciliation
- **AND** the app does not promise detection of silent SDK changes or remote demotion before an applicable boundary observes contradictory evidence

### Requirement: A privileged phase enters at its guarded invocation

A privileged phase SHALL enter at the guarded SDK invocation carrying the captured request-scoped credential, with no application await or reentrant callback between the final authority and credential checks, the capture and the invocation. After revocation no further privileged invocation SHALL enter. An already-entered invocation MAY transmit or settle later with only its original credential, subject to independent server authorization.

#### Scenario: Revocation relative to guarded invocation
- **WHEN** authority is revoked before the guarded SDK invocation, after the invocation but before physical transmission, or before a later privileged phase
- **THEN** a revocation before invocation or before a later phase admits zero new privileged invocations from the retired interval
- **AND** an already-entered invocation uses only its original captured credential or fails safely
- **AND** local revocation implies no transport or server cancellation, prevention of every later physical transmission, remote rollback or invalidation of issued access tokens

### Requirement: Current server denial revokes Admin authority

A `403 ADMIN_REQUIRED` response from `admin-content-submissions` SHALL reach the existing authority owner with the authority and credential captured at entry. The owner SHALL apply the denial and its retry requirement only to the originating current interval and live authentication session, including if that session has just become non-qualifying. No other response SHALL revoke authority by this rule. The repository SHALL NOT manipulate presentation or durable draft ownership.

#### Scenario: Current server denial of Admin authority
- **WHEN** a current-interval request receives `403 ADMIN_REQUIRED`, including before the SDK emits a changed Auth event
- **THEN** the owner revokes the interval and retires private presentation synchronously before private listeners act
- **AND** the retired interval starts no further privileged invocation or private publication, and the denied session requires explicit retry and fresh authorization even if live role evidence also requires withdrawal

#### Scenario: Obsolete or unrelated failure
- **WHEN** a denial arrives for a retired interval or replaced authentication session, or a request fails with another status or code, a credential failure or a retryable transport or service error
- **THEN** the current interval is unaffected by that response

### Requirement: Admin authority binds its authentication session

Each interval SHALL bind its account and the authentication session named by the access token `session_id` claim. Session replacement SHALL end the interval even for the same Admin account. A same-session, same-account refresh with Admin metadata exactly `true` SHALL preserve it. Token equality, object identity or account equality alone SHALL NOT decide continuity. Session evidence correlates but never authorizes, and is not persisted in drafts.

#### Scenario: Authentication session replaced for the same account
- **WHEN** session S2 directly replaces S1 for the same Admin account, including before the SDK delivers the event
- **THEN** S1's interval ends at the next applicable live reconciliation boundary, and obsolete S1 callbacks, decisions, reads and phases have no effect
- **AND** S2 needs fresh authorization before a new interval begins

#### Scenario: Credential refresh within one authentication session
- **WHEN** an established S1/T1 is refreshed to qualifying S1/T2 for the same Admin account
- **THEN** the exact interval, its Workspace and its work stay current

#### Scenario: Missing or malformed session evidence
- **WHEN** reconciliation sees missing or malformed required session or subject evidence, or the token subject differs from the live session account
- **THEN** an established interval ends and no interval is established

### Requirement: Dashboard validates authority before admission and publication

Each Dashboard SHALL receive its authority before its initial read and keep that binding for its lifetime. Reservation, deferred entry, publication, private feedback and follow-up phases SHALL require the current originating owner and reconciled authority. Started work retains its existing settlement contract.

#### Scenario: Old controls before reconciliation
- **WHEN** a retired Dashboard's callback runs before teardown
- **THEN** it admits no refresh, reactivation, selection, recovery or logout and emits no feedback

#### Scenario: Delayed read or follow-up
- **WHEN** a Dashboard read or mutation crosses retirement
- **THEN** the old outcome, pending item and follow-up reads cannot reach or be dispatched by the replacement Dashboard
- **AND** accepted work follows its original settlement contract

### Requirement: Admin editor effects consume current completion once

An Editor SHALL consume effects only from its current execution, reconciled authority and originating active presentation bound to the exact installed Editor context. Binding to a previous terminal SHALL not replay it. Save SHALL keep that Editor open. Current successful moderation may close its Editor once. Changed revisions, superseding executions or obsolete dialogs SHALL revoke earlier confirmations.

#### Scenario: Stale confirmation or terminal
- **WHEN** a Save or newer execution invalidates an open confirmation, or a terminal occurs after coverage or retirement
- **THEN** no obsolete confirmation, pop or feedback takes effect
- **AND** a later effect needs current originating authority and the original runtime reporting contract remains in force

#### Scenario: Terminal repeats or is already present on binding
- **WHEN** an old terminal is present at binding or a consumed terminal is observed again
- **THEN** it does not replay feedback or navigation

### Requirement: Current verified session owns Admin authorization

Admin access SHALL require fresh online evidence for the exact current non-anonymous session with Admin metadata exactly true. The application Auth owner SHALL own one pending verification and qualify its result against the active attempt and live evidence. An `AuthRetryableFetchException` SHALL never establish, restore or transfer authority. Login and logout SHALL follow live authority.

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

#### Scenario: Fresh online promotion
- **WHEN** a current fresh online lookup verifies Admin before the SDK has updated cached role metadata
- **THEN** the exact still-installed snapshot and credential verified by that attempt may qualify
- **AND** a replacement non-Admin snapshot cannot inherit that exception even if it carries the same access token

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

#### Scenario: Sign-out failure with real session remaining
- **WHEN** sign-out fails and a non-anonymous session remains current
- **THEN** the failure is logged, restoration respects the existing session, and logout exposes expected restore failure
- **AND** if the original non-anonymous session remains installed, its Admin authority is not automatically re-established. Explicit retry requires fresh authorization

#### Scenario: Sign-out failure after session clearance
- **WHEN** sign-out logs an expected failure after clearing the session and anonymous restoration succeeds
- **THEN** logout succeeds according to the final anonymous session

#### Scenario: Anonymous restoration fails
- **WHEN** anonymous restoration has an expected authentication failure
- **THEN** it is logged, no anonymous session is fabricated, and logout returns expected failure if final session is not anonymous

### Requirement: Dashboard entry and manual refresh retain their presentation

Dashboard SHALL load submissions once on authorized entry. Manual refresh and retry SHALL use the selected list under ordinary admission. Toolbar and pull refresh SHALL share a centered `EmptyView.loading` with `Caricamento in corso` and one progress indicator. Both SHALL expose an accessible secondary action labelled `Annulla` while the wait is visible. Its accessibility description SHALL explain that dismissing the wait does not stop the admitted update.

#### Scenario: Initial loading and empty result
- **WHEN** a new Dashboard begins its first submissions request then returns an empty list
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
- **AND** matching settlement clears the wait even while Dashboard is covered. This bookkeeping requires the matching execution and originating owner and cannot authorize topmost feedback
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

### Requirement: Execution states distinguish never-run and failure kinds

A Result-aware command SHALL distinguish never-run/neutral, running, completed application success, expected application failure and unexpected execution failure.

#### Scenario: Result, runtime failure and assertion handling
- **WHEN** a Result-aware command exposes its execution state or outcome
- **THEN** Expected Result.error SHALL retain its Exception without converting it to a throw. Unexpected runtime failures handled by the command runtime SHALL be terminal execution failures with stack trace, not fabricated domain failures. Assertion failures SHALL preserve the upstream fail-loud development/test policy and SHALL NOT be converted into normal terminal UI failures or not-found feedback. A neutral null initial result SHALL NOT be interpreted as completed success.

#### Scenario: New command has no result
- **WHEN** a command has never run
- **THEN** it is neutral and neither completed nor failed

#### Scenario: Void application success
- **WHEN** an action returns a non-null successful Result whose contained value is null
- **THEN** the execution is completed success distinctly from never-run

#### Scenario: Domain and unexpected failure
- **WHEN** an action returns an expected failure or throws an unexpected runtime failure handled by the command runtime
- **THEN** the respective domain or unexpected failure is terminal and running ends for that authoritative execution

### Requirement: Unexpected errors use the existing privacy-aware reporting boundary

Every unexpected runtime execution failure handled by the command runtime SHALL reach the existing application logging boundary exactly once with its original Object, stack trace and only approved non-sensitive command context.

#### Scenario: Execution failure reporting
- **WHEN** a command encounters an execution failure
- **THEN** This SHALL include stale handled runtime failures and programming errors such as StateError and TypeError. Assertion failures SHALL retain their upstream development rethrow policy rather than this normal terminal/reporting contract. Reporting SHALL respect runtime telemetry opt-out and SHALL NOT automatically include command parameters or stringify parameter-bearing wrappers. Expected application failures SHALL NOT automatically enter unexpected-error reporting.

#### Scenario: Stale failure remains diagnosable
- **WHEN** superseded physical work throws a handled unexpected runtime failure
- **THEN** its error is reported once but cannot change the latest UI state

#### Scenario: Sensitive argument and opt-out
- **WHEN** a failed execution had a user-text parameter and remote reporting is disabled
- **THEN** application logging contains the original error and stack without command argument data and no telemetry exception is sent

### Requirement: Logical cancellation and lifecycle are separate from physical work

Superseding or disposing a restartable owner SHALL stop public forwarding immediately.

#### Scenario: Physical settlement across an owner lifecycle
- **WHEN** a restartable owner admits, supersedes, settles or disposes an execution
- **THEN** Starting the new intent SHALL NOT wait for obsolete physical work. Foundation execution SHALL support ordinary Result-producing actions without a progress or cooperative-cancellation specialization. Public owner disposal SHALL emit no later state and allow no later application commits; private cleanup SHALL occur exactly once per settled execution without premature disposal of live work. Assertion failures SHALL remain visible through upstream development error handling and SHALL NOT prevent settled private child cleanup.

#### Scenario: Noncooperative future
- **WHEN** an obsolete operation continues physically after logical cancellation
- **THEN** B starts without waiting for A and A cannot publish, with private resources cleaned after A settles

#### Scenario: Dispose during fetch
- **WHEN** the owning ViewModel disposes while work remains in flight
- **THEN** no later public result or ViewModel notification occurs, while late handled unexpected runtime failures remain reportable and private settled resources are cleaned once

#### Scenario: Assertion preserves development policy
- **WHEN** an execution encounters an assertion failure with upstream assertions enabled
- **THEN** the assertion reaches the upstream development error path, is not normalized to Result.error or not-found feedback and its settled private resources are still cleaned once

### Requirement: Only authoritative completion can commit asynchronous data

For restartable or latest-intent operations, migrated asynchronous actions SHALL retrieve/compute and return application Results without mutating ViewModel state after awaits.

#### Scenario: Commit authority across asynchronous work and disposal
- **WHEN** a ViewModel owns an asynchronous operation or its work remains in flight after disposal
- **THEN** A synchronous completion observer owned by the live ViewModel SHALL perform commits only for authoritative completions. Superseded, invalidated or disposed executions SHALL NOT commit data or presentation state, including when their physical work continues. These guarantees SHALL continue to apply to the existing Search and Map selection lanes.
- **AND** For ordinary single-flight operations, the feature SHALL be allowed to retain its intended optimistic updates, progressive publication and presentation rollback within its asynchronous continuations. Every local commit SHALL require a live ViewModel and an execution that still holds the authority required for that state. This allowance SHALL NOT permit obsolete restartable work to commit, introduce latest-intent semantics into ordinary operations, or force terminal-only staging on features with observable intermediate publication.
- **AND** Disposal SHALL revoke presentation commit authority for both kinds of operation. After disposal, no continuation SHALL perform new presentation commits, presentation rollback or ViewModel notifications. New repository phases SHALL remain prohibited except for separately authorized application-owned persistence under the narrow exceptions below. Already started external persistence SHALL NOT be represented as cancelled or remotely rolled back solely because its owner was disposed. ViewModels SHALL remove completion and public forwarding observers before disposing execution owners and before disposing their notifier. Existing unrelated lifecycle defenses SHALL remain until equivalent regressions prove their removal safe. Private execution cleanup and unexpected-error reporting SHALL retain the capability’s existing settlement and reporting guarantees.
- **AND** Reconciling shared application consent after already-started persistence SHALL use the repository’s currently committed value, even when the initiating presentation owner has been disposed. The captured request and the owner’s optimistic state SHALL NOT be authoritative for that reconciliation. After presentation-owner disposal, consent reconciliation SHALL initiate no new external I/O other than application-owned SDK shutdown required by currently committed consent. It SHALL start no new repository phase, restore no presentation publication authority, reinitialize no telemetry, introduce no preference-persistence serialization and promise no request-order persistence. It SHALL relax none of the restartable Search or Map guarantees. Previously started persistence, separately accepted Search history work, private cleanup and unexpected-error reporting SHALL retain their existing ownership and settlement guarantees.
- **AND** Already-accepted Search history writes whose persistence ownership was transferred before presentation disposal SHALL remain eligible under Accepted history persistence survives presentation disposal. This narrow exception SHALL allow neither new acceptance nor presentation access after disposal and SHALL NOT authorize new phases for any other feature. Separate persistence ownership SHALL NOT depend on a particular helper-class topology.

#### Scenario: Admitted Admin retirement preservation crosses disposal
- **WHEN** the responsible application owner qualifies and admits local preservation during editing-context retirement before the required runtime evidence is destroyed
- **THEN** the separate preservation may enter its ordered local phase after presentation or editing-context retirement only while its ownership and required resources remain valid under `admin-draft-persistence`
- **AND** obsolete or disposed continuations cannot accept new preservation, publish state or effects, or start privileged work
- **AND** this exception changes no disposal or settlement guarantee for Search, Map, Settings or other features

#### Scenario: Superseded retrieval returns data
- **WHEN** obsolete retrieval returns content after a newer request
- **THEN** no synchronous application commit occurs for obsolete content

#### Scenario: Ordinary optimism and rollback
- **WHEN** an ordinary preference or favourite write updates presentation optimistically and later returns an application failure while its owner and execution remain authoritative
- **THEN** the feature retains its intended optimistic notification and exact presentation rollback without requiring a terminal completion observer

#### Scenario: Progressive favourite publication
- **WHEN** favourite place retrieval completes while event retrieval remains pending
- **THEN** the live authoritative ordinary load can publish its place collection and membership IDs before event retrieval settles, and a later event failure does not undo that successful side

#### Scenario: Disposal before asynchronous completion
- **WHEN** an ordinary or restartable owner is disposed before pending work returns success or application failure
- **THEN** the late continuation performs no local commit, presentation rollback or notification and starts no subsequent repository phase

#### Scenario: Disposal from an optimistic notification
- **WHEN** a synchronous observer disposes an ordinary owner during an optimistic notification before persistence starts
- **THEN** the continuation starts no persistence phase and emits no further presentation update

#### Scenario: Obsolete restartable success cannot use ordinary permissions
- **WHEN** superseded Search or Map selection retrieval completes after a newer intent was accepted
- **THEN** only the live authoritative completion observer can commit and the obsolete result cannot use the ordinary-operation allowance to publish state

#### Scenario: Persisted consent outlives the presentation owner
- **WHEN** a consent write already started by a disposed Settings owner settles
- **THEN** shared runtime consent is reconciled from the repository’s confirmed value without local presentation commits, notifications or new repository I/O; application-owned telemetry shutdown remains eligible

#### Scenario: Consent commits and completion delivery have different orders
- **WHEN** old and replacement Settings owners share the repository and consent flag, and commit order differs from delivery of their Results
- **THEN** each reconciliation uses the current committed repository value rather than either request’s captured value, without promising serialization or request-order persistence

#### Scenario: Replacement intent precedes stale consent delivery
- **WHEN** an old opt-out Result arrives after replacement-owner opt-in has committed and shutdown has not begun
- **THEN** that stale request cannot initiate shutdown using its captured false value
- **AND** once shutdown was validly initiated under committed opt-out, later opt-in never reverses it in the same process

### Requirement: Map selection has one cross-type latest-intent domain

Map event selection, place selection and default-map/clear invalidation SHALL share one authoritative restartable selection domain.

#### Scenario: Map selection resolves under the current owner
- **WHEN** Map handles a selection, invalidation, result or route update
- **THEN** Current route/query encoding, restoration, Map owner retention and default-sheet behavior SHALL be preserved. Stale selections and failures SHALL NOT restore cleared selection or trigger current not-found feedback. Current malformed repository identity SHALL be rejected before ViewModel content commit, leave selectedContent null and terminate with existing not-found feedback exactly once without retry. Equal route identity and equal selection owner across unrelated widget/router refreshes SHALL NOT admit a new selection intent, reset selection or refetch content. A changed route identity or selection owner SHALL resolve anew.

#### Scenario: Event followed by place
- **WHEN** an event lookup is pending and a place is selected
- **THEN** only the place lookup may commit or finish the current selection UI

#### Scenario: Place followed by event
- **WHEN** a place lookup is pending and an event is selected
- **THEN** the old place cannot overwrite the event or produce stale feedback

#### Scenario: Same-type replacement
- **WHEN** a newer event or place selection replaces a pending selection of the same type
- **THEN** it starts without waiting for or retrying the previous command

#### Scenario: Pending selection followed by default Map
- **WHEN** navigation returns to the default Map while selection is pending
- **THEN** the selection is invalidated, existing default Map/sheet behavior is restored and later old completion is ignored

#### Scenario: Wrong current identity
- **WHEN** the current repository returns content with a different identity than requested
- **THEN** no invalid ViewModel content commit occurs, selectedContent remains null, not-found feedback occurs once and no second lookup is issued

#### Scenario: Same URI while pending
- **WHEN** an unrelated widget/router refresh rebuilds the same content identity with the same selection owner while lookup is pending
- **THEN** the pending intent remains authoritative and repository call count remains one

#### Scenario: Same URI after success
- **WHEN** an unrelated widget/router refresh rebuilds the same content identity with the same selection owner after success
- **THEN** no new intent, repository refetch, selection reset or loading flicker occurs

#### Scenario: Selection owner changes
- **WHEN** route identity remains the same but the selection ViewModel owner is replaced
- **THEN** the new owner resolves that identity and prior-owner callbacks cannot affect its selection

### Requirement: Forecast widget owns current-weather initialization across updates

The current-weather widget SHALL own automatic initial and updated owner/target forecast requests.

#### Scenario: Forecast initialization, publication and modal ownership
- **WHEN** a forecast widget and its owner manage the current target, forecast requests or modal across updates and teardown
- **THEN** The containing Map or ordinary Post screen SHALL bind the Weather owner to the current authoritative content identity/coordinates and retain its established owner disposal/rebinding responsibility; screens SHALL NOT initialize forecasts. Deferred widget or modal requests SHALL NOT change that binding. Replacing the Weather owner or changing semantic content identity/coordinates SHALL initialize current weather for the current target exactly once; unchanged owner/identity/coordinates rebuilds SHALL NOT request again. Initial/update callbacks SHALL avoid duplicate admission and recheck current owner and target at request admission, since mounted alone does not establish semantic freshness.
- **AND** A new target SHALL immediately revoke current/hourly/daily publication authority and reset old target projections. Latest current-weather work SHALL be admitted without waiting for obsolete physical Futures. Superseded results SHALL NOT publish into the new target; independent forecast lanes SHALL all respect the same target binding. Hourly/daily SHALL remain lazy until modal opening. Expected failures, unexpected runtime errors, fail-loud assertions and restartable child cleanup SHALL follow the unchanged general foundation execution contract. Disposal SHALL detach completion observers and stop forwarding without notifying during owner teardown or prematurely disposing live ordinary children.
- **AND** Each WeatherForecastButton instance SHALL synchronously admit at most one outstanding modal before lazy forecast requests or route push, including the interval before its builder executes and the exit transition. Rejected openings SHALL perform no hourly/daily requests or navigation. Target/owner change SHALL revoke that opening and release only its exact route while retaining the admission guard until full closure. Modal Future completion and captured route transition completion SHALL safely release only the matching opening token; stale callbacks SHALL NOT clear newer ownership. A fully closed modal SHALL permit another valid opening. Disposal SHALL leave deferred completion/dismissal unable to access unmounted State/context or an invalid Navigator.
- **AND** An open modal SHALL remain bound to its captured content/target and owner, SHALL NOT display another target's data, and SHALL be safely released when its owning forecast widget changes target/owner or is removed. Such release SHALL affect only that modal route, never a newer or parent route. Weather API/cache behavior SHALL remain unchanged.

#### Scenario: Initial owner
- **WHEN** the forecast widget mounts with a bound content target
- **THEN** it requests current forecast once using the current coordinates

#### Scenario: Same widget receives new forecast owner
- **WHEN** the retained widget receives a new Weather owner for unchanged content/coordinates
- **THEN** the new owner receives one current-forecast request without another Map content lookup, and the widget observes the new owner only

#### Scenario: Unchanged target rebuild
- **WHEN** owner, semantic content identity and coordinates are unchanged on rebuild
- **THEN** no additional current-forecast request occurs

#### Scenario: Changed target during same-owner pending request
- **WHEN** a retained widget changes content identity or coordinates while the same owner's old request is physically pending
- **THEN** the newest bound target becomes authoritative immediately, current forecast can start without waiting for old settlement, and old-target data cannot publish or render as the new target's weather

#### Scenario: Changed target after completion
- **WHEN** a retained widget changes content identity or coordinates after the prior request settles
- **THEN** it requests forecast for the new target once, even if the previous command completed or failed

#### Scenario: Old owner completes late
- **WHEN** the previous owner completes after replacement
- **THEN** it cannot change the new owner's state or widget observations, and no lifecycle exception or late owner notification occurs

#### Scenario: Update before initial deferred request
- **WHEN** owner or target changes before the initial request callback runs
- **THEN** only the still-current owner/target is requested once, and the old callback cannot restore or restart the old target

#### Scenario: Cross-lane invalidation and laziness
- **WHEN** target A changes to B with A current/hourly/daily data pending or stored
- **THEN** all A lanes lose authority and their projections reset, B current initializes, and B hourly/daily remain neutral until its modal is opened

#### Scenario: Target returns before deferred admission
- **WHEN** A changes to B or no target and returns to A before deferred widget admission
- **THEN** A's neutral current lane initializes once rather than being skipped because of a historical A request

#### Scenario: Obsolete modal request
- **WHEN** a still-mounted old modal issues a request after its target or owner changed
- **THEN** request admission rejects it without changing the binding or invalidating newer work

#### Scenario: Owner teardown with modal open
- **WHEN** the forecast widget is removed or receives another owner while its modal is open
- **THEN** only its captured modal is released safely, no disposal-time ViewModel notification is required, and late physical forecasts cannot publish

#### Scenario: Rapid duplicate openings
- **WHEN** two valid opening requests occur in one scheduling interval, including before the first modal builder executes
- **THEN** only the first acquires admission, pushes one modal and requests each lazy forecast lane; the second performs no requests or navigation

#### Scenario: Target replacement during opening
- **WHEN** A changes to B while A's modal is being established or dismissed
- **THEN** A is revoked immediately, its builder cannot render forecasts and only its exact route is released when available; B cannot open another modal until A fully closes

#### Scenario: Captured modal is beneath another route
- **WHEN** old modal cancellation runs while a newer unrelated Navigator route is current
- **THEN** only the captured active modal is removed, preserving the newer and parent routes

#### Scenario: Dismissal and normal reopening
- **WHEN** the modal Future settles before its exit transition completes and another opening is attempted
- **THEN** admission remains occupied until full route closure, after which a valid fresh opening succeeds

#### Scenario: Owner replacement or unmount during pending modal Future
- **WHEN** the Button changes owner or unmounts before its modal Future settles
- **THEN** captured-route cancellation remains safe and completion accesses no unmounted State/context or invalid Navigator

#### Scenario: Obsolete modal callback after reopening
- **WHEN** a dismissal/completion callback from an old opening runs after a valid later opening is admitted
- **THEN** token identity and exact-route checks preserve the later opening's admission and route

### Requirement: Ordinary operation feedback reflects the current execution

Consumers SHALL distinguish neutral, loading, application success (including void), application failure and handled runtime failure from the current execution.

#### Scenario: Current execution controls visible feedback
- **WHEN** an ordinary operation consumer presents execution state or feedback
- **THEN** Retained values, ignored/joined requests, waiter completion or disposal SHALL NOT imply success. Settings success feedback SHALL require persistence success of the caller’s own accepted request and current committed intent; disable success SHALL additionally require the application-owned shutdown outcome. A saved preference with shutdown unconfirmed SHALL produce distinct error feedback without persistence rollback. Enable and disable success SHALL use the same Snackbar mechanism and ownership eligibility. Handled runtime failures SHALL end loading and preserve global reporting; assertion policy SHALL remain unchanged.

#### Scenario: Retry after failure
- **WHEN** the user retries a failed ordinary discovery operation
- **THEN** the current failure is replaced by loading and then the actual new terminal outcome, without false success from a retained value

#### Scenario: Runtime failure on discovery
- **WHEN** the current retrieval throws a handled unexpected runtime failure
- **THEN** loading ends, failure and retry presentation is available, and the original failure is globally reported without fabricating an application error

#### Scenario: Preference write fails
- **WHEN** enabling crash reporting returns an application failure
- **THEN** its established optimistic rollback occurs and no successful-persistence snackbar is shown

#### Scenario: Ignored duplicate preference request
- **WHEN** a second crash-reporting request is ignored while an earlier write is active
- **THEN** the second caller produces no success feedback based on joining or observing the earlier request

#### Scenario: Owner disposal completes a waiter
- **WHEN** an owner is disposed before an awaited operation physically completes
- **THEN** completion of that wait alone produces no success feedback, local commit or later ViewModel notification

#### Scenario: Saved opt-out has incomplete shutdown
- **WHEN** the current caller's opt-out persisted but SDK shutdown fails or observation times out
- **THEN** the preference remains disabled and current eligible presentation shows saved-preference/shutdown error feedback rather than disable success or optimistic rollback

#### Scenario: Current success uses symmetric feedback
- **WHEN** the admitted current Settings operation completes with enable-deferred or disable-completed outcome
- **THEN** the same Snackbar component and mounted/current-owner/current-intent checks apply, with accurate next-start or current-session wording

### Requirement: Admin editor revocation preserves private physical settlement

Editor revocation SHALL stop ordinary admission, UI forwarding and new ordinary phases immediately. The application owner may separately admit qualified local retirement preservation under `admin-draft-persistence`.

#### Scenario: Admin Editor admission and settlement across revocation
- **WHEN** the Admin Editor admits or settles work, or its execution owner is revoked
- **THEN** Started work SHALL retain safe original runtime reporting and exactly one effective resource release after settlement, outside active dispatch. Converging owner, skipped-admission, late-completion and reentrant cleanup SHALL NOT repeat release or listener teardown. Application revocation SHALL remain distinct from physical completion and resource release. While owner authority remains live, accepted requests SHALL execute once and normal retries SHALL remain usable. Revocation before action entry SHALL skip I/O without public success. Physical command identity, observer counts and receipt topology SHALL NOT be application contracts.

#### Scenario: Failed execution then successful retry reuses its lane
- **WHEN** a request returns expected error and an explicit retry is accepted after completion
- **THEN** the retry executes once with its own visible running/outcome; no physical identity or observer-count assertion is required

#### Scenario: Revoke during second execution
- **WHEN** owner revocation occurs during a second accepted request
- **THEN** no late UI outcome appears; original handled runtime error/stack reports once without disposed-notifier error and settled resources release safely

#### Scenario: Dispose before deferred action
- **WHEN** owner revocation precedes admitted action entry
- **THEN** no picker or repository phase starts; resources release without public success

#### Scenario: Reentrant terminal admission
- **WHEN** a terminal observer requests another operation
- **THEN** the request follows current reservation admission; after a terminal outcome is publicly released it may be admitted, executes once and cannot have its busy state cleared by the previous operation

#### Scenario: Revocation between private phases
- **WHEN** owner revokes after one private phase or from a state notification
- **THEN** no subsequent repository phase, presentation commit or navigation starts

#### Scenario: Nonterminating work and assertion
- **WHEN** physical work stays pending or an assertion bypasses normal terminal routing
- **THEN** pending work is not declared cancelled; assertion remains fail-loud, causes no fabricated normal outcome, eligible resources release safely and further owner work may stop instead of automatic assertion recovery

#### Scenario: Overlapping cleanup of a never-started command
- **WHEN** an admission observer revokes the editor before action entry and owner cleanup, skipped-admission cleanup and queued callbacks converge
- **THEN** no picker/repository phase, fabricated success or late ViewModel notification occurs; each private command has one effective release and all later release attempts are no-ops without secondary disposal/listener errors or loss of an original runtime error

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
- **AND** no obsolete result publishes effects or authorizes anonymous restoration over a successor session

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
