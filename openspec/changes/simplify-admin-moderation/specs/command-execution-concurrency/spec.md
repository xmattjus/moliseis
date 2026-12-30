# Spec Delta

## ADDED Requirements

### Requirement: Dashboard submissions read is single-flight

The Dashboard SHALL have one read, the list of submissions, and SHALL admit one at a time. A rejected request SHALL start no repository call and SHALL change no execution feedback. Filters SHALL remain local.

#### Scenario: Duplicate read
- **WHEN** a read is requested while another is reserved, including before its deferred action
- **THEN** the second request is rejected without a repository call and the first keeps its result

#### Scenario: Filter changes during a read
- **WHEN** the operator changes the status filter while a read is pending
- **THEN** the filter applies at once to the current list, and the response does not restore the old filter

### Requirement: Accepted dashboard refreshes settle privately

Each accepted dashboard refresh SHALL own an execution-correlated Future that completes normally once at safe command settlement, even after owner revocation. Revocation SHALL stop UI forwarding and new phases, not private settlement observation. Domain and handled runtime failures SHALL not be thrown or reported again through that Future. Physically nonterminating work SHALL remain pending; assertions SHALL remain fail-loud without fabricated business success.

#### Scenario: Accepted refresh settles after revocation
- **WHEN** an accepted refresh is repository-pending, its owner is revoked, then the work succeeds
- **THEN** the original Future stays pending until safe command settlement and completes normally exactly once without later state, snapshot or notification publication

#### Scenario: Revoked before refresh action entry
- **WHEN** an accepted refresh owner is revoked before deferred action entry or reentrantly during its running notification
- **THEN** no repository call starts and the original Future completes normally once through private skipped/no-I/O settlement

#### Scenario: Domain failure settles revoked refresh
- **WHEN** an accepted refresh returns an expected failure after owner revocation
- **THEN** the original Future completes normally once without public failure publication or an additional throw

#### Scenario: Runtime failure settles revoked refresh
- **WHEN** retained accepted work throws a handled runtime failure after revocation and beyond upstream deferred teardown time
- **THEN** its original error and stack are reported once by that command and the original Future completes normally without a second error/report or disposed-notifier failure

#### Scenario: Reentrant refresh settlement
- **WHEN** dispose occurs in terminal notification or competing private terminal and fallback callbacks both attempt settlement
- **THEN** the accepted Future resolves once, private resources release once after safe settlement and no revoked follow-up phase starts

#### Scenario: Assertion settles private receipt
- **WHEN** an assertion bypasses normal terminal routing in accepted refresh work
- **THEN** original fail-loud handling remains intact while the private Future settles normally once as an abnormal execution, without fabricated domain success/failure or duplicate reporting

#### Scenario: Nonterminating refresh
- **WHEN** an accepted refresh's underlying work never terminates
- **THEN** its Future and required private resources stay pending, without invented cancellation or premature disposal

### Requirement: Admin owner revocation stops later phases

Revoking an Admin owner SHALL stop public forwarding, state commits, callbacks and new remote phases immediately. Already-started SDK or repository I/O may settle privately. Pending ordinary execution owners SHALL remain retained until settlement for safe original-error reporting and exactly-once cleanup. Assertion failures SHALL remain fail-loud and SHALL NOT become domain results.

#### Scenario: Dispose auth during SDK work
- **WHEN** the auth owner is disposed while password sign-in or sign-out is pending
- **THEN** no later local cleanup, restore, cached-session publication or notification starts from that owner, while actual client events remain authoritative for a new owner

#### Scenario: Late raw failure after disposal threshold
- **WHEN** already-started work throws a handled runtime error after owner disposal and upstream deferred teardown time
- **THEN** the retained command reports the original error and stack once without a secondary disposed-notifier error or replacement-owner feedback

#### Scenario: Synchronous listener disposes owner
- **WHEN** a running, terminal or business-state listener revokes the owner during notification
- **THEN** no next remote phase or public notification starts and private resources release exactly once after settlement

#### Scenario: Assertion failure
- **WHEN** an execution fails an assertion with upstream assertions enabled
- **THEN** the original assertion remains fail-loud, is not normal domain feedback, and settled private cleanup still occurs

### Requirement: Dashboard entry and refresh retain their presentation

Dashboard SHALL load submissions once on authorized entry. Manual refresh and retry SHALL use the same read under ordinary admission. Toolbar and pull refresh SHALL share a centered `EmptyView.loading` with `Caricamento in corso` and one progress indicator. Both SHALL expose an accessible secondary action labelled `Annulla` while the wait is visible. Its accessibility description SHALL explain that dismissing the wait does not stop the admitted update.

#### Scenario: Initial loading and empty result
- **WHEN** a new Dashboard begins its first submissions request then returns an empty list
- **THEN** loading is shown before deferred action entry and then the existing empty state is shown

#### Scenario: Initial failure and retry
- **WHEN** the first request fails and the user retries
- **THEN** the existing error/retry UI appears and one new read is admitted after settlement

#### Scenario: Refresh retains existing submissions
- **WHEN** a refresh fails with previously displayed submissions
- **THEN** those rows are retained and become visible again after any admitted manual-refresh loading presentation ends; the existing main-list error visibility policy is preserved

#### Scenario: REF-01 Toolbar refresh communicates admitted progress
- **GIVEN** the list can admit a manual read
- **WHEN** the toolbar refresh is activated in compact or wide layout
- **THEN** the list is requested once and the shared centered manual-refresh presentation appears with a single indicator, the AppBar visible and the entire filter bar and previous list, empty or error content hidden
- **AND** loading remains correctly centered in the available content region in compact and wide layouts, with enlarged text and after scrolling, until safe settlement or presentation revocation; no route replacement is introduced

#### Scenario: REF-02 Pull refresh waits for its own safe settlement
- **GIVEN** the list can admit a pull refresh
- **WHEN** the native pull interaction begins
- **THEN** it displays the same loading presentation as REF-01 without a simultaneous native pull spinner, and its callback awaits that exact admitted execution's safe settlement
- **AND** the pull gesture, nested scrolling and notification-depth behavior remain functional; presentation revocation does not prematurely complete or strand the admitted callback

#### Scenario: REF-03 Accepted success is quiet
- **WHEN** an admitted manual refresh successfully settles
- **THEN** the list updates, progress ends and no success Snackbar is shown

#### Scenario: REF-04 Expected failure retains usable data
- **GIVEN** a manual refresh owns current presentation authority
- **WHEN** its admitted read settles with an expected application failure
- **THEN** loading ends, the filters and retained selected content become available again, and one established custom error notification appears without resetting the local filter

#### Scenario: REF-05 Handled unexpected failure preserves reporting
- **WHEN** an admitted manual read settles through its existing handled unexpected-error channel under live presentation authority
- **THEN** the same user-facing error feedback appears once while the original command retains sole runtime reporting ownership
- **AND** presentation causes no additional capture, throw or fabricated domain result

#### Scenario: REF-06 Unavailable admission is silent
- **GIVEN** a read is pending
- **WHEN** another manual refresh is requested
- **THEN** it starts no repository call, does not join or restart the accepted read, and causes no new success, error or loading feedback

#### Scenario: REF-07 Retained data and retry
- **WHEN** manual refresh fails after previously loading data and a later retry is admitted
- **THEN** retained rows and local status selection are available again after loading ends, and retry requests one new read

#### Scenario: REF-09 Selection changes are not reverted
- **WHEN** a user changes the status filter before a manual read settles
- **THEN** the old loading presentation is revoked and normal content for the current selection returns; accepted data can commit through existing ownership, but completion never restores the old selection

#### Scenario: REF-10 Obsolete presentation cannot emit feedback
- **GIVEN** a manual refresh belongs to the originating Dashboard, continuous authority and current list selection
- **WHEN** Dashboard coverage by its Editor, owner retirement or selection change revokes that presentation before settlement
- **THEN** stale loading is removed and no obsolete error notification is published, even if the same account or filter later returns; an old completion cannot clear a newer presentation or alter the current selection
- **AND** matching settlement clears the wait even while Dashboard is covered. This bookkeeping requires the matching execution and originating owner and cannot authorize topmost feedback
- **AND** accepted physical work and private settlement remain intact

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
- **AND** the read retains its single-flight restriction, and ordinary Back/navigation behavior remains available
- **AND** eventual results follow existing ViewModel publication and safe-settlement rules, but dismissed or obsolete presentation callbacks cannot recreate loading, show stale feedback, dismiss a newer presentation or change current selection
- **AND** route authority stays current under the same ownership rules

#### Scenario: REF-12 Other reads retain ordinary presentation
- **WHEN** initial, retry or Editor-return reads start
- **THEN** they do not acquire the manual-refresh waiting surface and retain existing list rendering and retry behavior

## MODIFIED Requirements

### Requirement: Admin editor admission binds one execution synchronously

The editor SHALL reserve each accepted request and its immutable inputs before notifications or deferred execution. Same-operation duplicates and busy conflicting requests SHALL be refused without queueing, joining, replacing an accepted request or publishing a terminal result for the refused attempt. Refusal SHALL change neither desired input nor execution snapshots. Admission success SHALL NOT mean persistence success.

#### Scenario: Duplicate before deferred entry

- **WHEN** two Save requests arrive before the first action enters
- **THEN** only the first is accepted and persists its own captured fields once
- **AND** the second changes no request slot or result snapshot

#### Scenario: Conflicting mutations

- **WHEN** Save, Reject, Promote, AddAsset or DeleteAsset owns the editor mutation reservation
- **THEN** all other mutation requests are refused until safe settlement
- **AND** disabled UI controls are supplementary to the editor admission check

#### Scenario: Refusal and validation failure remain distinct

- **WHEN** a busy request is refused and a later idle request fails normal validation
- **THEN** refusal leaves execution snapshots unchanged while the admitted invalid attempt produces its expected application error
- **AND** a corrected explicit retry can execute after safe settlement

### Requirement: Admin editor hydration cannot erase accepted work

Public detail loading SHALL be exclusive with other operations. Unsaved fields alone SHALL NOT refuse an explicit Load. While the originating editor stays current and authorized, a Load SHALL NOT replace unsaved local fields or report them as saved. A detail response SHALL hydrate only the still-current owner and the draft revision its read began with.

#### Scenario: Public load conflicts with work

- **WHEN** Load is reserved or another editor operation is reserved
- **THEN** overlapping public Load and editor work are refused in both admission orders

#### Scenario: Draft changes during load

- **WHEN** local fields change after the detail read has begun but before its response
- **THEN** the response cannot replace the newer draft or publish a current hydration success

#### Scenario: Load is requested with unsaved fields

- **WHEN** the operator explicitly requests a Load while the editor holds unsaved fields and nothing else blocks admission
- **THEN** the Load is admitted once
- **AND** its outcome follows the scenarios below while the same editor remains current and authorized

#### Scenario: Compatible response with earlier unsaved fields

- **WHEN** fields are already unsaved when the detail read begins, including edits made after Load admission, do not change during the read, and the response is a usable detail with an exact field token, compatible with the accepted baseline, with no unresolved write or field decision
- **THEN** the response becomes the qualifying observation and the Load succeeds
- **AND** the local fields remain in the editor as unsaved work

#### Scenario: Incompatible response with earlier unsaved fields

- **WHEN** fields are already unsaved when the detail read begins, including edits made after Load admission, do not change during the read, and the response is a usable detail with an exact field token, incompatible with the accepted baseline
- **THEN** the local fields remain unsaved and the Load does not succeed
- **AND** a pending remote submission follows `Admin conflict comparison allows a later versioned Save` in `admin-submission-editor`

#### Scenario: Load fails with unsaved fields

- **WHEN** a Load ends with an expected failure or a handled unexpected runtime failure while the editor holds unsaved fields
- **THEN** the fields remain unsaved, the failure keeps its existing kind and reporting, and only an explicit request reads again

#### Scenario: Editor retires with unsaved fields and a pending Load

- **WHEN** authority is lost or the editor is disposed while it holds unsaved fields and a Load is pending
- **THEN** the unsaved fields are discarded as `Authority loss closes editors without local preservation` in `editor-session-state` and the existing disposal rules require
- **AND** the late completion restores nothing and changes no later editor

### Requirement: Admin editor results preserve failure kind and original reporting

Each accepted attempt SHALL have a distinct logical attempt identity even for equal Result values. New admission SHALL publish its own running state and revoke previous terminal authority. Outcomes SHALL distinguish neutral, success, expected Result error and runtime failure. Original handled runtime Object and stack SHALL report once, including after revocation. Assertions SHALL remain fail-loud.

#### Scenario: Real void success

- **WHEN** an operation returns successful void Result
- **THEN** it is completed success distinct from never-run neutral state

#### Scenario: Late raw failure

- **WHEN** retained editor work throws a handled raw error after owner disposal
- **THEN** its original error and stack are reported once without a fabricated Result.error, duplicate report or disposed-notifier secondary failure

#### Scenario: Nested phase failure

- **WHEN** a private phase of Save or moderation throws
- **THEN** only the owning outer operation reports that original runtime failure
- **AND** no internal Save completion navigates the editor

#### Scenario: Equal outcomes belong to different executions

- **WHEN** two consecutive accepted executions produce equal Results regardless of physical command topology
- **THEN** they retain distinct logical attempt identities and separately observable running and terminal outcomes
- **AND** old callbacks cannot publish a duplicate into the second attempt or reset its busy state

### Requirement: Dashboard validates authority before admission and publication

Each Dashboard SHALL receive its authority before its initial read and keep that binding for its lifetime. Reservation, deferred entry, publication, private feedback and follow-up phases SHALL require the current originating owner and reconciled authority. Started work retains its existing settlement contract.

#### Scenario: Old controls before reconciliation
- **WHEN** a retired Dashboard's callback runs before teardown
- **THEN** it admits no refresh, selection, recovery or logout and emits no feedback

#### Scenario: Delayed read or follow-up
- **WHEN** a Dashboard read crosses retirement
- **THEN** the old outcome cannot reach the replacement Dashboard
- **AND** accepted work follows its original settlement contract

### Requirement: Normal Editor return requests best-effort Dashboard refresh

Ordinary Editor return SHALL request one best-effort submissions refresh on its originating authorized Dashboard regardless of result or edits. Ordinary admission applies and busy refusal SHALL create no retained demand or waiter. Manual refresh and retry SHALL remain available.

#### Scenario: Editor returns normally
- **WHEN** the Dashboard's local Editor completes a normal return
- **THEN** one eligible refresh is requested, even for an untouched Editor
- **AND** a busy read may refuse it, accepted failure follows the existing list/reporting policy without automatic retry, and an assertion cannot authorize another phase

#### Scenario: Progress closes or owner retires
- **WHEN** Progress returns to its Editor or a retired presentation completes
- **THEN** no Dashboard Editor-return refresh is requested
- **AND** a previously accepted read still settles through its original owner without an obsolete follow-up

## REMOVED Requirements

### Requirement: Accepted dashboard refresh Futures settle privately
**Reason**: Its scenarios on the removed functions go away. The rest continues under a new name, because a modified requirement cannot lose a scenario.
**Migration**: "Accepted dashboard refreshes settle privately" replaces it.

### Requirement: Admin owner revocation prevents new phases
**Reason**: Its scenarios on the removed functions go away. The rest continues under a new name, because a modified requirement cannot lose a scenario.
**Migration**: "Admin owner revocation stops later phases" replaces it.

### Requirement: Dashboard entry and manual refresh retain their presentation
**Reason**: Its scenarios on the removed functions go away. The rest continues under a new name, because a modified requirement cannot lose a scenario.
**Migration**: "Dashboard entry and refresh retain their presentation" replaces it.

### Requirement: Dashboard reads and reactivation share coordinated admission
**Reason**: The Dashboard no longer has ignored sources or their reactivation.
**Migration**: "Dashboard submissions read is single-flight" covers the read that stays.

### Requirement: Reactivation success and refresh outcomes stay distinct
**Reason**: Source reactivation is removed.
**Migration**: None. No source is ignored in production.

### Requirement: Admin editor explicit reads publish only current context
**Reason**: The candidate search and the merge preview are removed. They were the only reads that this requirement covered.
**Migration**: None. The detail read keeps its own requirement.
