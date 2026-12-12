## MODIFIED Requirements

### Requirement: Current verified session owns Admin authorization

Admin access SHALL require a current non-anonymous SDK session with valid account and session correlation, Admin metadata exactly true, and fresh online authorization for that evidence. The application Auth owner SHALL own one pending verification and qualify its result against the active attempt and live evidence. An `AuthRetryableFetchException` SHALL never establish, restore or transfer authority. Login and logout SHALL follow live authority.

#### Scenario: Cold start with cached or unavailable evidence
- **WHEN** Workspace finds only a cached session, including while offline or following failed validation
- **THEN** it shows safe state and retry without exposing private editor state or admitting private requests
- **AND** only fresh qualifying evidence permits entry. Cached metadata, a returned session or refresh result, account equality alone and obsolete evidence confer no authority. Previously saved remote work remains intact.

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

### Requirement: Admin authority binds its authentication session

Each interval SHALL bind its account and the authentication session named by the access token `session_id` claim. Session replacement SHALL end the interval even for the same Admin account. A same-session, same-account refresh with Admin metadata exactly `true` SHALL preserve it. Token equality, object identity or account equality alone SHALL NOT decide continuity. Session evidence is held in memory for correlation and grants no authorization by itself.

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

### Requirement: Current server denial revokes Admin authority

A `403 ADMIN_REQUIRED` response from `admin-content-submissions` SHALL reach the existing authority owner with the authority and credential captured at entry. The owner SHALL apply the denial and its retry requirement only to the originating current interval and live authentication session, including if that session has just become non-qualifying. No other response SHALL revoke authority by this rule. The repository SHALL NOT manipulate presentation or editor ownership.

#### Scenario: Current server denial of Admin authority
- **WHEN** a current-interval request receives `403 ADMIN_REQUIRED`, including before the SDK emits a changed Auth event
- **THEN** the owner revokes the interval and retires private presentation synchronously before private listeners act
- **AND** the retired interval starts no further privileged invocation or private publication, and the denied session requires explicit retry and fresh authorization even if live role evidence also requires withdrawal
- **AND** later same-session notifications, refresh or Workspace entry cannot bypass that retry requirement

#### Scenario: Obsolete or unrelated failure
- **WHEN** a denial arrives for a retired interval or replaced authentication session, or a request fails with another status or code, a credential failure or a retryable transport or service error
- **THEN** the current interval is unaffected by that response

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
- **AND** route authority stays current under the same ownership rules

#### Scenario: REF-12 Other reads retain ordinary presentation
- **WHEN** initial, retry, filter-triggered, Editor-return or reactivation reads start
- **THEN** they do not acquire the manual-refresh waiting surface and retain existing list rendering and retry behavior

### Requirement: Admin work belongs to continuous authority

Established Admin authority SHALL have a distinct identity per continuous interval. The application Auth owner SHALL reconcile live session evidence on Auth notifications and stream errors, before private Workspace entry, on foreground return with an authorized Workspace retained, at private admission and final privileged invocation, and before private publication or effects. Observed contradiction SHALL withdraw the interval before private listeners act.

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
- **THEN** the exact interval, Workspace and active Editor stay current, including unsaved fields and selected images
- **AND** a subsequent qualifying same-session refresh keeps that interval. Dispatch still requires usable credentials

#### Scenario: Unexpected stream error without contradiction
- **WHEN** a current, obsolete or replayed SDK stream error arrives while the live session still qualifies
- **THEN** authority and current work remain available
- **AND** the error is handled at the applicable diagnostics boundary, cannot authorize entry and does not relax dispatch credential checks

#### Scenario: Error arrives with contradictory or silently replaced live evidence
- **WHEN** a stream error or another reconciliation boundary sees absent, foreign, replaced or non-qualifying live evidence
- **THEN** the interval is withdrawn based on that evidence regardless of which notification or error triggered reconciliation
- **AND** the app does not promise detection of silent SDK changes or remote demotion before an applicable boundary observes contradictory evidence


### Requirement: Admin editor revocation preserves private physical settlement

Editor revocation SHALL immediately stop new admission, UI forwarding and new repository phases. Authority loss SHALL discard unsaved Admin edits without creating a local copy. Already-entered work SHALL retain its original private settlement.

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

## REMOVED Requirements

### Requirement: Admin editor Save success identifies the persisted draft
**Reason**: Save confirms captured fields remotely and adopts Create identity within the open editor.
**Migration**: See `Admin Save confirms its captured work` in this capability.

### Requirement: Only authoritative completion can commit asynchronous data
**Reason**: The application keeps execution commit authority and private settlement after Admin retirement. Retirement stops creating a checkpoint.
**Migration**: See `Asynchronous commits require live execution authority` in this capability.

## ADDED Requirements

### Requirement: Admin Save confirms its captured work

Save SHALL capture the immutable field snapshot and exact account, session, target and replay identity at admission. A successful response SHALL confirm only that execution's captured work. It SHALL keep the Editor open and preserve later edits. Confirmed Create identity SHALL be adopted by its original session in the same open editor, without automatic follow-up Save.

#### Scenario: Newer fields while Save is pending

- **WHEN** Save persists revision A while newer revision B exists locally
- **THEN** B remains unconfirmed and visible and the Editor stays open
- **AND** no automatic later Save can persist B

#### Scenario: Snapshot and original identity

- **WHEN** accepted Save inputs or nested description data are changed before deferred entry
- **THEN** the accepted immutable snapshot and its captured owner and replay identity determine the request
- **AND** confirmed adoption makes a later explicit Save of that same session target the adopted remote record

### Requirement: Asynchronous commits require live execution authority

For restartable or latest-intent operations, migrated asynchronous actions SHALL retrieve/compute and return application Results without mutating ViewModel state after awaits.

#### Scenario: Commit authority across asynchronous work and disposal
- **WHEN** a ViewModel owns an asynchronous operation or its work remains in flight after disposal
- **THEN** A synchronous completion observer owned by the live ViewModel SHALL perform commits only for authoritative completions. Superseded, invalidated or disposed executions SHALL NOT commit data or presentation state, including when their physical work continues. These guarantees SHALL continue to apply to the existing Search and Map selection lanes.
- **AND** For ordinary single-flight operations, the feature SHALL be allowed to retain its intended optimistic updates, progressive publication and presentation rollback within its asynchronous continuations. Every local commit SHALL require a live ViewModel and an execution that still holds the authority required for that state. This allowance SHALL NOT permit obsolete restartable work to commit, introduce latest-intent semantics into ordinary operations, or force terminal-only staging on features with observable intermediate publication.
- **AND** Disposal SHALL revoke presentation commit authority for both kinds of operation. After disposal, no continuation SHALL perform new presentation commits, presentation rollback or ViewModel notifications. New repository phases SHALL remain prohibited except for separately authorized application-owned persistence under the consent and Search-history exceptions below. Already started external persistence SHALL NOT be represented as cancelled or remotely rolled back solely because its owner was disposed. ViewModels SHALL remove completion and public forwarding observers before disposing execution owners and before disposing their notifier. Existing unrelated lifecycle defenses SHALL remain until equivalent regressions prove their removal safe. Private execution cleanup and unexpected-error reporting SHALL retain the capability’s existing settlement and reporting guarantees.
- **AND** Reconciling shared application consent after already-started persistence SHALL use the repository’s currently committed value, even when the initiating presentation owner has been disposed. The captured request and the owner’s optimistic state SHALL NOT be authoritative for that reconciliation. After presentation-owner disposal, consent reconciliation SHALL initiate no new external I/O other than application-owned SDK shutdown required by currently committed consent. It SHALL start no new repository phase, restore no presentation publication authority, reinitialize no telemetry, introduce no preference-persistence serialization and promise no request-order persistence. It SHALL relax none of the restartable Search or Map guarantees. Previously started persistence, separately accepted Search history work, private cleanup and unexpected-error reporting SHALL retain their existing ownership and settlement guarantees.
- **AND** Already-accepted Search history writes whose persistence ownership was transferred before presentation disposal SHALL remain eligible under Accepted history persistence survives presentation disposal. This narrow exception SHALL allow neither new acceptance nor presentation access after disposal and SHALL NOT authorize new phases for any other feature. Separate persistence ownership SHALL NOT depend on a particular helper-class topology.

#### Scenario: Admin retirement discards edits and lets entered work settle
- **WHEN** Auth-driven retirement revokes an Admin editor with unsaved work
- **THEN** the editor discards unsaved work and starts no local preservation phase, including from delayed or disposed callbacks
- **AND** already-entered work retains private settlement and existing error reporting without new repository work or presentation effects
- **AND** Search, Map, Settings and other features retain their own disposal and settlement guarantees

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
