# editor-picker-restoration Specification

## Purpose

Restore the account-owned Admin editor independently of interrupted media while preserving captured live-request authority and leaving Public Content Submission unchanged.

## Requirements

### Requirement: Public remains an unchanged dependency
Plan 2 SHALL preserve Public production code, initialization, picker/recovery, successful eligible lost-media staging, persistence, navigation and submission behavior. Existing regression tests and expectations SHALL remain unchanged. Public canonical specs SHALL remain authoritative. Admin integration SHALL not intercept Public retrieval, add a shared recovery gateway or introduce universal discard.

#### Scenario: Existing Public recovery remains supported
- **WHEN** the existing Public recovery suites run after Admin integration
- **THEN** recovers a single lost file and acquires lost media early and stages it after draft restoration pass with unchanged assertions
- **AND** Public draft/staging/submit/progress/lifecycle regressions remain supported without changing their expectations

### Requirement: Admin retains the pinned picker integration
Admin SHALL continue using the pinned image_picker gallery selection mechanism. New-target images SHALL enter exact-owner private staging; eligible persisted pending submissions SHALL retain immediate add behavior. No second picker dependency, native fork/channel or global media framework SHALL be introduced.

#### Scenario: Valid normal Admin selection
- **GIVEN** the exact account/session/activation is authorized and durably checkpointed before launch
- **WHEN** its gallery picker returns an eligible image under the original live request
- **THEN** new-target intake stages privately or persisted pending intake follows the existing immediate path
- **AND** subsequent phases recheck captured authority

### Requirement: Normal Admin resume preserves original request authority
An ordinary resumed or background lifecycle transition SHALL NOT invalidate a pending Admin picker request. While captured account/session/activation and request nonce remain valid, any image, cancellation or error completion SHALL be processed normally even if resume happened first. Rebuilds retaining the same activation and presentation SHALL preserve it.

#### Scenario: Resume precedes valid image completion
- **WHEN** a valid Admin request resumes before its original Future returns an image
- **THEN** the eligible image is accepted through ordinary owner-checked intake

#### Scenario: Resume precedes cancellation completion
- **WHEN** a valid Admin request resumes before its Future returns cancellation
- **THEN** cancellation settles without an asset and a later selection can be admitted

#### Scenario: Resume precedes error completion
- **WHEN** a valid Admin request resumes before its Future returns an error
- **THEN** the existing error path settles the action without a permanent application picker reservation

### Requirement: Admin navigation intent is independent of media provenance

Before native picking, Admin SHALL checkpoint and persist the account/session/target and request nonce for recovery. Cleanup SHALL compare and clear only its own nonce. Retirement of the originating request owner SHALL preserve recoverable evidence. The intent SHALL confer no native media provenance or shared-cache authority.

#### Scenario: Intent commits before death and before launch
- **WHEN** the process dies after intent persistence but before native launch
- **THEN** the original account can explicitly recover its durable work without inferring that the picker started or media exists

#### Scenario: Old cleanup follows a same-session next launch
- **WHEN** B replaces A's nonce and A's cleanup completes late
- **THEN** B's request remains and A cannot clear or release it

### Requirement: Admin restoration requires original account and session

An authorized Dashboard SHALL offer explicit recovery of an eligible persisted request. Recovery SHALL resolve the exact durable owner, compatible target and committed staged files regardless of native media availability. The same account, stable session and nonce may follow a legitimate Create adoption from local-new to its adopted remote target. An explicit remote target cannot match a different remote target. Login and restart SHALL preserve durable evidence and start without an open Editor.

#### Scenario: Login then original account resumes
- **WHEN** the original account reauthorizes and selects recovery
- **THEN** a new Editor opens its exact committed work without a native media lookup

#### Scenario: Adopted new-editor identity restores
- **WHEN** recovery selects a session already bound to its adopted remote target
- **THEN** the exact session opens without allocating another draft or issuing another Create

#### Scenario: Different account authenticates
- **WHEN** B authenticates while A's interrupted request exists
- **THEN** B can access only its eligible work and A's evidence remains available to A

#### Scenario: Activity recreation and process death
- **WHEN** an interruption ends the originating presentation
- **THEN** an original-account recovery can restore the committed checkpoint and valid files
- **AND** process death never reconstructs the native Future or starts Progress, Save, upload or association

### Requirement: Admin restoration performs no unattributed media recovery
Admin SHALL NOT call retrieveLostData, drain shared cache or upload/associate unattributed lost media. Restoration SHALL not start Save, upload or remote mutation. Public's existing retrieval SHALL remain untouched; this Admin contract SHALL not claim native cross-feature provenance or complete cache isolation.

#### Scenario: Interrupted Admin media is unavailable
- **WHEN** Admin restores after picker interruption without a valid live result
- **THEN** the editor and committed staged files remain usable without recovering that individual image or starting remote persistence

### Requirement: Native acceptance is scoped to new Admin behavior
Android verification SHALL distinguish Activity recreation from actual process death and exercise normal/late/cancel/error callbacks and subsequent explicit selection. Fake-picker tests SHALL not prove native ordering. New demonstrated regressions SHALL be addressed specifically; acceptance SHALL NOT require eliminating the accepted pre-existing shared-cache attribution limitation or rewriting Public behavior.

#### Scenario: Device verification scope
- **WHEN** Android acceptance runs for newly introduced Admin lifecycle/restoration paths
- **THEN** it verifies captured continuation safety, same-account restoration and no permanent application admission lock
- **AND** it does not assert that the plugin's shared cache can never expose Admin-origin lost media to existing Public recovery

### Requirement: Recovery card belongs to the current Dashboard

Dashboard SHALL render an inline recovery card for its eligible exact request, independently of transient feedback. Dismissal or verified initialization SHALL immediately make the matching request invisible and inadmissible for this Dashboard owner while preserving durable intent. Obsolete lookups, selections and outcomes SHALL have no recovery effects.

#### Scenario: DRAFT-04 Dismissal preserves durable work
- **WHEN** the user dismisses the card
- **THEN** equivalent requests stay hidden for this Dashboard and its session, nonce, checkpoint, write intent and staged files are preserved
- **AND** a new Dashboard can independently discover eligible evidence

#### Scenario: DRAFT-05 Explicit recovery revalidates the exact request
- **WHEN** the user activates recovery
- **THEN** Dashboard passes the selected request to one authoritative Editor activation boundary that validates and initializes from exact durable account, session, compatible target and nonce evidence
- **AND** missing or changed request evidence refuses activation without substitution or durable consumption. The obsolete offer stops being actionable and a changed candidate can be discovered independently
- **AND** ordinary target selection and exact-session reopening without a navigation request do not require a nonce

#### Scenario: DRAFT-05 Refusal, failure and successful retry
- **WHEN** recovery is refused or Editor initialization fails
- **THEN** the request remains eligible on current revalidation and no durable work is consumed
- **AND** the current Dashboard continues to offer eligible recovery and initialization retry
- **AND** successful initialization, including an explicit initialization retry, suppresses the exact validated request for the current Dashboard
- **AND** admission, an equal already-installed owner and ordinary route return cannot independently establish recovery success

#### Scenario: DRAFT-08 Suppression follows the request
- **WHEN** the same session gains a new picker nonce or another session becomes active after successful recovery
- **THEN** the new request is independently eligible and the handled old request remains suppressed in that Dashboard, even if discovery has not settled

#### Scenario: DRAFT-09 Obsolete recovery cannot act
- **WHEN** pending discovery, revalidation or activation loses its originating owner or authority
- **THEN** its result cannot install state, show feedback, navigate or suppress a later request
- **AND** committed evidence remains available to the original account

#### Scenario: Card and ordinary feedback coexist
- **WHEN** an eligible card and ordinary Admin feedback are both available
- **THEN** feedback does not suspend, dismiss or replay the card
- **AND** the resume and dismiss controls remain accessible at supported widths, themes and text sizes

### Requirement: Public ordinary feedback retains its lifecycle

Public ordinary feedback SHALL retain its finite timeout, semantic styling, action behavior, default ordering and opt-in replacement. Private retirement SHALL leave public feedback under its existing owner.

#### Scenario: Public clearing and ordinary replacement
- **WHEN** a public caller shows ordinary or replacement feedback, or clears public feedback explicitly
- **THEN** existing queue and action behavior applies, including clearing the previous Favourite Undo
- **AND** no private recovery state is consumed

### Requirement: Dashboard recovery requires authoritative request eligibility

Dashboard SHALL offer recovery only after successful lookup of a current-account request. Absence SHALL hide the offer. Failure SHALL leave eligibility unknown and preserve durable data. Automatic failure SHALL be silent. Explicit lookup failure SHALL show the established generic error once while its original owner is live.

#### Scenario: DRAFT-01 No eligible intent
- **WHEN** only an ordinary draft or no current-account request is found
- **THEN** no recovery card is offered

#### Scenario: DRAFT-02 Eligible request
- **WHEN** the authorized Dashboard resolves a valid exact request
- **THEN** it offers one card with resume and accessible dismissal, independently of initial remote loading, empty state or error
- **AND** normal Editor return and manual refresh can recheck eligibility independently of remote refresh admission or success. Concurrent discovery cannot replace newer eligible state or make a suppressed request actionable

#### Scenario: DRAFT-06 Other account
- **WHEN** the candidate belongs to another account
- **THEN** no card or activation becomes available for that candidate

#### Scenario: DRAFT-07 Fresh authorization
- **WHEN** the original account is freshly authorized
- **THEN** its Dashboard can discover existing eligible evidence before any Editor opens

#### Scenario: DRAFT-10 Lookup error and retry
- **WHEN** an automatic or explicit current lookup fails
- **THEN** no stale card action or navigation is authorized, explicit failure alone displays the error, and durable evidence is unchanged
- **AND** a later authorized successful lookup can restore eligibility

### Requirement: Admin picker settlement follows native results and owner retirement

The pinned native picker SHALL provide ordinary selection and cancellation. Retirement of the originating authority, presentation or activation SHALL revoke its publication and settle only its local reservation without awaiting native completion. Local settlement SHALL confer no native cancellation or relaunch. Expected native errors SHALL use the existing error and explicit retry behavior.

#### Scenario: Originating owner retires while native selection is pending
- **WHEN** the originating authority, presentation or activation retires before the native result arrives
- **THEN** its local reservation settles even if its Future remains pending and cannot permanently block an authorized successor
- **AND** later image, cancellation or error results cannot stage, upload, publish, release a successor reservation or clear its nonce

#### Scenario: A1 cannot revive after A to B to A
- **WHEN** A1 is retired, B activates, A2 activates and A1 completes late
- **THEN** originating activation and nonce checks reject A1 despite equal account, session and target

#### Scenario: Native state still reports already active
- **WHEN** a separately requested selection receives `already_active`
- **THEN** the existing error path settles the attempt and later explicit retry remains available without an application-owned lockout
- **AND** no automatic retry or relaunch is scheduled
