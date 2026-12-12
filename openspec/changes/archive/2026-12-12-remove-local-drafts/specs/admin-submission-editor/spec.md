## REMOVED Requirements

### Requirement: Terminal Save states remain usable and honest
**Reason**: The terminal-state contract now applies to in-memory Save and receipt state.
**Migration**: See `Terminal Save states support return and qualified recovery` in this capability.

### Requirement: Auth revocation preempts exit decisions
**Reason**: Auth revocation still withdraws the editor and its exit decision immediately. It retires live work without a checkpoint.
**Migration**: See `Auth revocation withdraws the editor and its exit decision` in this capability.

### Requirement: Remote hydration preserves local intent
**Reason**: These requirements refer to local Admin drafts, checkpoints and the preservation contract of `admin-draft-persistence`, which is removed.
**Migration**: Admin Save capture, exit confirmation and Auth-driven retirement without local preservation are defined in `editor-session-state`.

### Requirement: Save confirms only captured work
**Reason**: These requirements refer to local Admin drafts, checkpoints and the preservation contract of `admin-draft-persistence`, which is removed.
**Migration**: Admin Save capture, exit confirmation and Auth-driven retirement without local preservation are defined in `editor-session-state`.

### Requirement: Exit prompts reflect local field changes only
**Reason**: These requirements refer to local Admin drafts, checkpoints and the preservation contract of `admin-draft-persistence`, which is removed.
**Migration**: Admin Save capture, exit confirmation and Auth-driven retirement without local preservation are defined in `editor-session-state`.

### Requirement: Save and Exit confirms a local checkpoint
**Reason**: These requirements refer to local Admin drafts, checkpoints and the preservation contract of `admin-draft-persistence`, which is removed.
**Migration**: Admin Save capture, exit confirmation and Auth-driven retirement without local preservation are defined in `editor-session-state`.

### Requirement: Cancel and discard retain private work boundaries
**Reason**: These requirements refer to local Admin drafts, checkpoints and the preservation contract of `admin-draft-persistence`, which is removed.
**Migration**: Admin Save capture, exit confirmation and Auth-driven retirement without local preservation are defined in `editor-session-state`.

### Requirement: Admin operation assumes sequential trusted-device use
**Reason**: These requirements refer to local Admin drafts, checkpoints and the preservation contract of `admin-draft-persistence`, which is removed.
**Migration**: Admin Save capture, exit confirmation and Auth-driven retirement without local preservation are defined in `editor-session-state`.

### Requirement: Editor offers explicit choices for incompatible remote fields
**Reason**: Retire comparison outcomes that accept or replace a local checkpoint.
**Migration**: `Admin conflict comparison allows a later versioned Save` preserves the grouped comparison and Keep Local with in-memory fields and a separately admitted conditional Save.

### Requirement: Unresolved Update recovery distinguishes version and projection
**Reason**: Unresolved Update recovery was defined against durable intents, checkpoints and process death, which no longer exist.
**Migration**: Create replay, ambiguous Update read-back and the explicit choice against a new version are defined for the open editor in `editor-session-state` (`Admin Save outcomes are resolved within the open editor`); stale choices are covered by `Admin recovery choices retain their observation authority`.

### Requirement: Recovery choices require current observation authority
**Reason**: Recovery choices apply to an open editor and no longer arbitrate durable draft checkpoints.
**Migration**: `Admin recovery choices retain their observation authority` in `editor-session-state` preserves live observation and field-revision checks.

### Requirement: Fresh Save authority cannot replace unresolved request authority
**Reason**: Unresolved Update recovery was defined against durable intents, checkpoints and process death, which no longer exist.
**Migration**: Create replay, ambiguous Update read-back and the explicit choice against a new version are defined for the open editor in `editor-session-state` (`Admin Save outcomes are resolved within the open editor`); stale choices are covered by `Admin recovery choices retain their observation authority`.

## MODIFIED Requirements

### Requirement: Account and activation authority guard every effect

Editor effects SHALL require the originating live presentation, reconciled continuous Admin authority and exact installed activation. Physical work SHALL retain its original owner and reservation through settlement. Revoked work SHALL have no stale publication or further unauthorized privileged phase.

#### Scenario: Account A to B
- **WHEN** an operation completes after its account authority ends and B is authorized
- **THEN** B receives no private data or effects from A

#### Scenario: Session A1 to B to A2
- **WHEN** an old setter, dialog, picker or operation completes after its activation retires
- **THEN** equal account, session or target identifiers do not restore its authority

### Requirement: Staged Save preserves monotonic confirmed progress
New submissions SHALL permit local selection, preview and exact-identity removal before Create. Intake and direct upload SHALL follow `submission-image-upload`. Save SHALL keep in memory, for the open editor, the selected picker files and the confirmed upload and association facts. Retry SHALL skip confirmed work and retain failed/unstarted files. Moderation SHALL remain unavailable while fields, selected image work or remote outcomes remain unconfirmed.

#### Scenario: Second image upload fails
- **WHEN** the first association is confirmed and the second image upload fails
- **THEN** retry skips the first association and uploads the second in its original order

#### Scenario: Second association needs retry with a valid receipt
- **GIVEN** the first association is confirmed and the second image has a confirmed, still-usable upload receipt
- **WHEN** retry is explicitly admitted
- **THEN** confirmed association is not uploaded or inserted again, and confirmed second upload is reused
- **AND** unstarted files retain deterministic order

#### Scenario: Association reply is lost
- **WHEN** database association may have committed but its response is unavailable
- **THEN** the upload receipt and selected file remain available in the open editor and retry uses association replay rather than another upload

#### Scenario: Existing pending submission receives a new image
- **WHEN** a normal live picker returns for an already-persisted pending submission
- **THEN** its existing immediate upload/association behavior remains available with existing size/status/capacity protections
- **AND** media lost with an Android activity is never imported or uploaded

### Requirement: Unavailable recovery outcomes are explicit and settled
Existing protected failures SHALL additionally distinguish retryable reads, incompatible detail, finalized targets, missing targets and denied authority. Each attempt SHALL stop loading and retain local work. Explicit retry or recheck SHALL use new read authority without remote replay. Final/missing/denied state SHALL not authorize remote mutations or silently become Create.

#### Scenario: Transient read failure after a previous success
- **WHEN** a current remote read fails with a transport or expected transient error
- **THEN** current fields, baselines and selected images remain in the open editor, old mutation authority is unavailable, and explicit Retry and return remain usable
- **AND** retry starts one read without Save, upload, association or moderation

#### Scenario: Pending becomes final
- **WHEN** a fresh observation reports accepted or rejected status while local work remains
- **THEN** remote final status is shown separately from preserved local fields and Save, remote asset changes and moderation are unavailable. Final status alone does not clear an unresolved intent
- **AND** return and deliberate recheck remain available

#### Scenario: Initial or later record is missing
- **WHEN** a read returns typed NOT_FOUND
- **THEN** a settled record-unavailable state retains local work and permits return and deliberate recheck
- **AND** it offers no acceptance of invented remote fields or conversion to Create

#### Scenario: Backend denies authorization before local auth updates
- **WHEN** a current request returns 401 or 403
- **THEN** remote mutation and recovery-choice authority and old moderation acceptance are invalidated immediately
- **AND** only valid current staff authorization plus a new successful detail observation can restore remote availability
- **AND** actual account/role revocation closes the editor and discards its unsaved work through the existing auth lifecycle

#### Scenario: Observation has no usable token or identifies another target
- **WHEN** a detail response lacks an exact field token, identifies another remote target or has unsupported context
- **THEN** it authorizes no field choice or Save, retains local work and settles unavailable with explicit reload/return

#### Scenario: Local initialization or remote decoding is incompatible
- **WHEN** editor initialization fails or detail cannot be decoded into a usable observation
- **THEN** the attempt settles unavailable with explicit retry and return and creates no substitute owner
- **AND** field choices remain disabled until a usable remote observation exists

### Requirement: Final submissions are readable and explicitly read-only
Accepted and rejected submissions SHALL present content and location at normal reading contrast with explicit final status and read-only labeling. Applicable publication linkage SHALL be discoverable. Presentation SHALL prevent editing through pointer and keyboard input without dimming the entire content.

#### Scenario: Accepted or rejected content is reviewed
- **WHEN** a finalized submission opens
- **THEN** content, photos and location are readable, final status is evident and any existing publication linkage is visible
- **AND** Save and moderation mutation controls are absent, with editing unavailable through focus or pointer interaction

### Requirement: Recovery and operation feedback remains actionable
The workspace SHALL visibly distinguish loading, running operations, recoverable errors, conflicts and uncertain remote-save outcomes. It SHALL prioritize the current allowed recovery step over moderation, retain progress/error information for photos and preserve access to existing recovery choices without implying remote success.

#### Scenario: Recovery or unknown save outcome blocks normal work
- **WHEN** the editor has a conflict, unavailable remote state or unresolved save outcome
- **THEN** a prominent summary explains the blocker and exposes the existing applicable read-back, reload, retry, field-settlement, comparison or return choices
- **AND** no new save/retry is inferred from displaying or expanding recovery information

#### Scenario: Operation runs or fails
- **WHEN** an operation is running or returns a failure
- **THEN** its action shows recognizable progress or actionable error feedback, competing operations retain their existing disabled states and repeated taps do not start duplicate work
- **AND** an error does not clear fields, selected images, confirmed progress or review evidence beyond existing invalidation rules

### Requirement: Dashboard opens one local Editor

The app SHALL retain one active editing session. Dashboard alone SHALL admit one Editor selection at a time, including New and Edit. Another Editor SHALL open only after the previous one departs. Create adoption SHALL keep the same open editor.

#### Scenario: Competing Dashboard selections
- **WHEN** two Editor openings compete before the first route is installed
- **THEN** only one selection owns opening, and refusal, failure, return or retirement releases its reservation as applicable

#### Scenario: A subsequent selection
- **WHEN** an Editor departs and Dashboard admits a different selection
- **THEN** it opens at most one Editor for that selection subject to the existing unsettled-work and dirty-field barriers. Unsaved fields require an explicit successful exit decision before replacement

#### Scenario: Ordinary reopen and initialization retry
- **WHEN** an authorized selection reopens a submission or retries failed initialization
- **THEN** the editor loads the server's current row and holds no state from an earlier editor
- **AND** replacement does not start remote work

### Requirement: Editor readiness and operation evidence belong to one installed context

Editor readiness, private publication and work admission SHALL agree on the exact installed activation and its account, stable editing session and target. A failed, refused, superseded or retired attempt SHALL confer no readiness or operation authority. Reuse SHALL require a coherent installed context. Equal identifiers alone SHALL never revive obsolete runtime authority.

#### Scenario: An interrupted replacement is retried
- **GIVEN** A was installed and a selection for B started initialization
- **WHEN** B's source retires before installation and its physical initialization completes, even without a successor selection
- **THEN** that attempt cannot install or publish B or lend A's evidence to B
- **AND** reopening B must successfully establish its own context before exposing ready state, without consuming A's retained work or barriers on refusal or failure

#### Scenario: Evidence qualifies an operation
- **WHEN** rendering or admitting an operation depends on remote detail, status, exact version, contributor, metadata, assets or capacity, moderation selection, acknowledgment, preview, candidates, recovery observations or receipt qualification
- **THEN** the target and required evidence agree with the installed activation and editor identity, regardless of which presentation fields were reset
- **AND** delayed observations cannot affect a different activation and failed reads preserve eligible partial observations and previously accepted evidence under their existing rules
- **AND** a remote observation alone does not become an accepted remote baseline, and field-only local work or Create has no remote-detail prerequisite

#### Scenario: Create adopts its remote target during Save
- **WHEN** a confirmed Create adopts a remote target
- **THEN** the same account and open editor retain current fields, newer typing, selected images and in-memory receipts
- **AND** old target-bound callbacks and incompatible evidence become obsolete. Only the legitimate admitted Save continuation and newly qualified context can act on the adopted target
- **AND** Progress retains the same admitted execution and a later Update obtains its own qualifying target evidence

### Requirement: One decision owns voluntary local Editor departure

Voluntary Editor departures SHALL share one current dirty decision. Only its originating route and exact reviewed activation may consume the result. The decision SHALL be revalidated after awaits and before removal. Cancellation or failure SHALL release only the originating decision.

#### Scenario: Competing Back or obsolete result
- **WHEN** another Back request overlaps a dirty decision or the source loses authority while the dialog is pending
- **THEN** at most one eligible request removes the originating Editor
- **AND** no obsolete completion can discard newer edits, show stale feedback or remove another presentation


## ADDED Requirements

### Requirement: Terminal Save states support return and qualified recovery
Progress SHALL distinguish completed, partial, recoverable failure, unknown remote outcome and unexpected failure. Every terminal state SHALL allow return to the same editor. Retry SHALL require matching presentation authority and a safe phase policy; ambiguous Update SHALL use explicit read-back rather than blind resend.

#### Scenario: Unknown Update
- **WHEN** Update response is lost
- **THEN** the editor retains local fields and progress offers return/read-back without claiming failure or success
- **AND** equality confirms only the observed row and token, and further writes remain conditional on the exact server token and the eligibility defined in `Admin Save outcomes are resolved within the open editor`

#### Scenario: The editor closes before it observes remote success
- **WHEN** remote work is confirmed but the editor is closed before it records the outcome in memory
- **THEN** no local repair is attempted, reopening the submission starts from the server's current row and confirmed remote work is not repeated solely to clean up

### Requirement: Auth revocation withdraws the editor and its exit decision

Authority loss SHALL immediately revoke private effects. The authorized subtree and its private surfaces SHALL retire together on reconciliation or mandatory removal. Withdrawal SHALL never wait for consent, persistence or physical work. The retired editor SHALL discard unsaved state without saving a local copy.

#### Scenario: Private Flutter surface belongs to its originating presentation
- **WHEN** a private Admin presentation opens a Flutter modal route, dialog, picker, popup, menu or overlay
- **THEN** it belongs to the appropriate private presentation owner and retires with that owner without exposing content, input, focus, semantics or obsolete effects
- **AND** route-backed surfaces dismiss through their actual owning route or dialog context, and other surfaces dismiss through their presentation owner
- **AND** this includes location/coordinate, Material and Cupertino date/time pickers, and moderation, photo removal and dirty-exit dialogs
- **AND** shared public callers retain their presentation and Navigator ownership, and the external native image picker retains its separate request and settlement contract

#### Scenario: Logout with an open exit dialog or entered work
- **WHEN** retirement overtakes an open modal, pending exit decision, gesture or admitted operation
- **THEN** old callbacks have no authority and outgoing layers expose no retired content, controls or feedback after reconciliation
- **AND** already-entered work follows its original settlement contract. Removal of only a child surface keeps the live editor and its work under the existing rules
- **AND** recapturing Admin authority opens a fresh editor from remote state without restoring discarded local work

### Requirement: Admin conflict comparison allows a later versioned Save
A fresh incompatible pending observation SHALL preserve local work and show the existing grouped local and remote comparison. It SHALL offer in-memory adoption of the observed fields or «Mantieni i miei campi», with notice that a later Save can replace the shown remote fields. Keep Local accepts only the examined version for a separate validated Save.

#### Scenario: A fresh incompatible observation leaves a way to save
- **WHEN** an authorized editor with unsaved fields reads incompatible pending remote fields
- **THEN** the editor shows the grouped comparison and keeps live fields and images. Ordinary Save cannot use the observation until the operator explicitly chooses to keep the local fields
- **AND** description, schedule and city/coordinates remain coherent comparison groups
- **AND** that choice sends nothing. A separate Save uses the exact examined version and rejects a further version change without overwrite

#### Scenario: Operator adopts the pending remote fields
- **WHEN** the operator explicitly adopts the shown remote fields for the current authorized observation and no unresolved intent blocks the choice
- **THEN** the editor updates its live fields and accepted baseline without changing selected images, remote state or previously confirmed progress

#### Scenario: Comparison cannot replace unresolved write authority
- **WHEN** an earlier Update remains unresolved
- **THEN** the existing exact-intent recovery must settle or fence it before the comparison can authorize another Save

#### Scenario: Review becomes stale
- **WHEN** typing, a newer read or revocation invalidates the shown comparison
- **THEN** its older choice changes neither local fields nor write authority
