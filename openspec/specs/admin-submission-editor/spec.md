# admin-submission-editor Specification

## Purpose

Define the account-owned Admin editor, remote Save and conflict recovery within its open in-memory session, and navigation around admitted work.

## Requirements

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

### Requirement: Successful Save preserves the open editor
Save success SHALL keep the editor open, adopt authoritative identity/status without erasing newer fields or known assets, and invalidate obsolete moderation confirmations. Other moderation operations SHALL retain their existing protections and SHALL NOT be moved into Save Progress.

#### Scenario: Save completes with a status dialog open
- **WHEN** the admitted Save settles
- **THEN** it neither closes the editor nor executes the old confirmation
- **AND** a fresh confirmation is required under current revision/authority

#### Scenario: Update response omits associations
- **WHEN** a field Update succeeds with an incomplete asset envelope
- **THEN** known confirmed associations are preserved until a complete authoritative asset refresh replaces them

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

### Requirement: Field recovery cannot revive moderation evidence
Existing source and preview guards SHALL also apply across field recovery. Accepting remote fields or preserving local fields against a new baseline SHALL invalidate prior acknowledgement, preview, apply-group and confirmation authority. SOURCE_CHANGED SHALL require current source observation; EVENT_CHANGED and Apply SUBMISSION_CHANGED SHALL require fresh preview. No recovery action SHALL replay moderation.

#### Scenario: Source refresh fails
- **WHEN** SOURCE_CHANGED invalidates acknowledgement and its original-detail refresh fails
- **THEN** explicit read retry is available without reviving old source acceptance or issuing another resolution

#### Scenario: Field reconciliation follows token conflict
- **WHEN** the user resolves fields after SUBMISSION_CHANGED or EVENT_CHANGED
- **THEN** old preview/groups/confirmation cannot apply, and current target/source evidence requires a separately requested preview and any required acknowledgement

#### Scenario: Recovery with an open confirmation
- **WHEN** recovery changes the accepted field baseline while an older moderation confirmation remains open
- **THEN** its captured callback cannot execute moderation or close the editor as a successful old operation

### Requirement: Platform exit controls preserve route ownership

AppBar Back, Android Back, iOS edge gestures, Escape and supported programmatic exits SHALL respect local route ownership and ahead-of-time eligibility. Clean idle gesture departure SHALL remain available. Dirty or busy state SHALL block unsafe gesture departure. Explicit Back SHALL still reach the dirty decision.

#### Scenario: Dirty and clean iOS gestures
- **WHEN** the current clean Editor receives a supported native Back gesture
- **THEN** commit removes only the Editor and cancel leaves it in place
- **AND** dirty or busy state blocks unsafe native departure while explicit Back can still reach the dirty decision when otherwise eligible

#### Scenario: Modal ownership and retirement
- **WHEN** a private modal owns Back or the Workspace retires during a gesture
- **THEN** Back cannot remove an underlying or successor route or reveal retired content

#### Scenario: Route covered or popped before disposal
- **WHEN** a private route is covered by Progress or a modal, or its pop is committed while the reverse transition keeps it mounted
- **THEN** coverage preserves eligible underlying ownership, subject to action-specific visibility and current-route checks
- **AND** committed pop immediately ends the originating presentation's admission, provisional activation and effect authority, even while its widget remains mounted

#### Scenario: Escape outside a modal
- **WHEN** Escape requests exit on a supported platform without a covering route
- **THEN** it follows the same originating-route policy

### Requirement: Running operations and retained pages are not dirty exits

Only the current editor's admitted mutations and existing local barriers SHALL refuse ordinary Editor departure, without prompting. A detail read SHALL be a barrier only until it ends. A read admitted before any detail was available SHALL be one only while there is unsaved work. Only the current successful moderation execution may close its Editor without another dirty decision. Save SHALL leave the Editor open.

#### Scenario: Mutation already admitted
- **WHEN** Back is requested during a mutation admitted by the current editor
- **THEN** ordinary departure is refused without prompting

#### Scenario: Back during the first detail load
- **WHEN** explicit Back is requested or a supported native Back gesture is committed before the first detail is available, with no unsaved work and no other barrier
- **THEN** the Editor closes without prompting, and the late response changes no later editor
- **AND** opening a submission again follows `An existing submission opens with its own detail request`

#### Scenario: Back gesture is cancelled during the first detail load
- **WHEN** a supported native Back gesture starts during an eligible first detail read and is cancelled while its editor remains authorized and current
- **THEN** the Editor remains in place and the read can publish its own detail under the existing authority rules

#### Scenario: The first detail is published before its read settles
- **WHEN** the first detail is published while its read has not yet settled, including during a Back gesture
- **THEN** the read is still the first one and Back stays available without interruption while there is no unsaved work and no other barrier

#### Scenario: Back during a later detail reload
- **WHEN** Back is requested while a detail that was already available is being read again
- **THEN** ordinary departure is refused without prompting until the read settles

#### Scenario: A detail read ends unexpectedly
- **WHEN** a first or later detail read ends with an unexpected error or an assertion
- **THEN** the ended read no longer refuses departure, and the original error keeps its stack trace and existing single report or fail-loud behavior
- **AND** after a handled runtime error, the existing explicit Retry remains available under its admission rules

#### Scenario: Fields change during a later reload
- **WHEN** the operator edits a field while a later detail reload is pending and the reload then ends with any outcome while the same editor remains authorized and current
- **THEN** the edit is kept, and Back asks for the usual decision about unsaved work instead of being refused

#### Scenario: An obsolete read ends
- **WHEN** a detail read of a retired editor ends while a later editor has its own pending read
- **THEN** the later editor's read, barriers and state do not change

#### Scenario: Earlier editor's work is still pending
- **WHEN** Back is requested in a waiting or new editor while a mutation or read admitted by an earlier editor is still pending
- **THEN** that earlier work does not refuse the departure
- **AND** it keeps its reservation against conflicting new operations under the existing admission rules until it settles

#### Scenario: Progress return
- **WHEN** terminal Progress is dismissed
- **THEN** the same Editor remains without starting a dirty decision

#### Scenario: Moderation closure
- **WHEN** a qualifying moderation execution completes
- **THEN** only a current authorized effect can close its originating Editor
- **AND** covered, repeated or obsolete results cannot authorize another closure

### Requirement: Editor workspace leads with content identity
The editor SHALL present content identity and moderation status before editable content, photos/location, contextual verification, moderation decisions and secondary metadata. Urgent recovery and safety warnings SHALL remain prominent even when this interrupts the normal reading order.

#### Scenario: New or pending editor opens
- **WHEN** a new or pending submission is displayed
- **THEN** its title, municipality, place/event type and new/pending status are immediately understandable, with explicit placeholders for missing values
- **AND** every existing editable value and its validation remains available

#### Scenario: Identity changes during editing or hydration
- **WHEN** current authorized fields or status change
- **THEN** the identity summary reflects that state without resetting typing or creating edits
- **AND** preserved local content is distinguished from a conflicting remote final status

### Requirement: Editor decisions remain available across layouts
The editor SHALL provide one persistent decision area independent of content scroll position: a bottom area on compact layouts and a side panel only when available space supports both readable content and actions, with explicit toolbar access to the complete decision surface when height cannot support both. It SHALL expose applicable actions without duplicate decision controls in the scrollable body and explain blocked primary actions.

#### Scenario: Compact editor with keyboard and enlarged text
- **WHEN** the editor is used at a narrow width with the keyboard visible or enlarged text
- **THEN** decision controls remain reachable, respect safe insets and navigation, and neither obscure the focused field nor clip labels
- **AND** secondary actions remain reachable without scrolling through the form

#### Scenario: Expanded layout fits or stops fitting
- **WHEN** available width permits a readable content column and moderation side panel
- **THEN** content width is constrained and the panel remains available independently of body scrolling
- **AND** resizing or increased text size that makes this arrangement unusable returns to the compact arrangement without losing fields, focus intent or operation state

### Requirement: Save validation is independent of body visibility
Ordinary Save/Create SHALL validate content, coordinates and event time regardless of scroll position, viewport height, keyboard visibility or layout. Off-screen forms SHALL neither bypass validation nor block valid work solely through absence. Rejection SHALL provide visible actionable feedback and direct access to the invalid field or message. Captured-save recovery SHALL retain its intentional validation bypass and existing admission semantics.

#### Scenario: Valid forms are outside the viewport
- **WHEN** valid content or location sections are off-screen and ordinary Save/Create is selected in either layout, including a short viewport or visible keyboard
- **THEN** validation succeeds independently of body visibility and exactly one Save can be admitted and its current Editor can present local Progress

#### Scenario: Invalid off-screen fields reject Save visibly
- **WHEN** ordinary Save/Create encounters invalid required content or coordinate drafts outside the viewport
- **THEN** no backend Save or Save Progress presentation starts, and a visible validation summary identifies the problem with direct access to its field or message without searching the whole editor
- **AND** coordinate validation remains effective in both Map and Coordinates modes; a hidden invalid coordinate field can be revealed for correction

#### Scenario: Responsive changes retain validation state
- **WHEN** the editor changes layout with typed content, rich-text selection, coordinate drafts or validation errors
- **THEN** the same form state and values remain available without remount-induced loss or validation bypass

#### Scenario: Captured-save continuation is selected
- **WHEN** the existing recovery state offers Resume Captured Save
- **THEN** continuation retains its intentional current-form validation bypass, captured input and admission rules rather than being routed through ordinary Save validation

### Requirement: Primary action reflects current editorial work
The decision area SHALL emphasize one appropriate next action while retaining applicable secondary actions and existing admission rules. Priority SHALL be running/recovery state, new or unsaved work, external comparison/resolution, then publication. Workflow offering, interactive prerequisites and current command admission SHALL remain distinct; a retained target alone SHALL NOT grant eligibility. Backend acceptance remains authoritative.

#### Scenario: New submission
- **WHEN** a new submission is editable
- **THEN** Create is the primary action and publication/rejection are unavailable
- **AND** invalid input remains subject to existing Save validation

#### Scenario: Pending work is unsaved
- **WHEN** a pending submission has unconfirmed fields or selected image work
- **THEN** Save is primary when admitted, with an explanation that moderation requires saved work
- **AND** publication, rejection, linking and update application cannot bypass existing dirty guards

#### Scenario: Clean submission is ready to publish
- **WHEN** a clean pending submission is eligible for publication, is not an external update and has no selected eligible Event linking intent
- **THEN** the appropriate event/place publication action is primary and Reject and Save remain secondary where applicable
- **AND** publication invokes the existing confirmation and readiness checks separately from Save

#### Scenario: Publication category is missing
- **WHEN** a clean pending submission that offers publication lacks a concrete publication category
- **THEN** publication stays disabled with guidance to select and save a category
- **AND** category editing is easy to locate and rejection retains its independent eligibility

#### Scenario: External proposal needs a target or preview
- **WHEN** an external submission requires linking or comparison
- **THEN** target selection and its current identity are discoverable in contextual verification
- **AND** Link or Preview is emphasized only for its applicable state, while missing prerequisites are explained
- **AND** unlinked create proposals retain the separate publication alternative where eligible

#### Scenario: Human Event submission can still link
- **WHEN** a clean persisted human Event submission has a non-null eligible Event start and an eligible selected target
- **THEN** Link remains available under its existing guards and takes priority over publication for that selected linking intent
- **AND** linking does not become restricted to imported submissions or overwrite Event content

#### Scenario: Selected target outlives Event eligibility
- **GIVEN** a persisted human Event has a selected target
- **WHEN** its start becomes missing or unresolved, or it is converted to Place and saved while the target remains selected
- **THEN** target presence and command admission alone do not offer or enable Link as an eligible primary action; Place-like content cannot link to an Event
- **AND** stale callbacks cannot bypass the existing request-time start, dirty, activation or other mutation guards, and ineligible linking issues no repository mutation
- **AND** publication still follows Event/Place semantics and Reject does not inherit publication-category readiness

#### Scenario: External update has a current preview
- **WHEN** an external update has a valid merge preview
- **THEN** Apply is primary subject to its existing guards, while Preview, Link and Reject remain available where applicable
- **AND** each group's Keep Current remains next to its comparison rather than being duplicated as a global action

#### Scenario: Save is invoked from either layout
- **WHEN** the user selects Save or Create and existing validation and admission succeed
- **THEN** the current Editor opens local Save Progress for the exact execution, subject to presentation retirement, and terminal dismissal retains the same Editor
- **AND** no automatic publication, remote auto-save or combined Save-and-Publish behavior is introduced

### Requirement: Verification emphasizes consequential source information
External submissions SHALL show recognizable provenance and stale-source state before resolution. Existing comparison groups SHALL emphasize meaningful differences and overwrite conflicts, with their complete underlying values accessible. Disclosure SHALL NOT conceal safety-critical warnings, required acknowledgement controls or their consequences.

#### Scenario: Stale source evidence is outside the viewport
- **WHEN** an external submission is stale and its current-source details are off-screen
- **THEN** both compact and expanded decision areas visibly indicate a newer source revision and offer a labeled accessible action "Esamina fonte aggiornata" to reveal/focus the current-source evidence
- **AND** complete displayed source values and the existing explicit acknowledgement checkbox remain accessible with acknowledgement bound to the displayed source hash
- **AND** navigation performs no mutation or automatic acknowledgement, and copy explains that resolving this proposal does not automatically acknowledge newer source revisions
- **AND** resolution without acknowledgement remains available under existing guards; no visit, reading, confirmation or acknowledgement gate is added

#### Scenario: Source context changes
- **WHEN** source state is reloaded or changes, or the activation is replaced
- **THEN** the stale indicator and navigation target reflect the current authorized source or disappear when no longer stale, without displaying a prior activation's evidence
- **AND** existing SOURCE_CHANGED refresh-and-review and explicit renewed acknowledgement rules remain effective; no checkbox selection is inferred from navigation or reload

#### Scenario: Merge preview contains an overwrite conflict
- **WHEN** a valid preview group would overwrite current editorial content
- **THEN** the persistent decision area shows an explicit accessible warning with the number of overwrite groups and an action labeled "Esamina sovrascritture" in both compact and expanded layouts
- **AND** overwrite groups appear first, prioritizing their warning and complete proposed moderated/current destination values without secondary disclosure
- **AND** complete base/source values and other comparison evidence remain accessible, and Keep Current retains its original merge-group identity and behavior
- **AND** the warning is informational: no new confirmation, per-group acknowledgement or requirement to visit conflicts changes Apply eligibility

#### Scenario: Long preview leaves overwrite evidence off-screen
- **GIVEN** a valid preview has enough comparison groups and content for an overwrite group to be outside the viewport
- **WHEN** Apply remains accessible in the persistent decision area while the conflicting comparison is off-screen
- **THEN** the overwrite-count warning and its evidence access remain visible independently of secondary-action disclosure in both layouts; when full messages cannot fit alongside usable actions, a labeled combined risk surface identifies the count and newer-source condition and immediately exposes "Esamina sovrascritture" and "Esamina fonte aggiornata"
- **AND** selecting that action reveals the current preview's first overwrite group, its warning and complete proposed moderated/current destination values for reading without secondary disclosure, with long values scrollable in full
- **AND** navigation executes neither Apply nor Keep Current and does not add an Apply admission requirement

#### Scenario: Preview invalidation or replacement changes overwrite navigation
- **WHEN** the current preview is invalidated or replaced, including replacement with no overwrite groups
- **THEN** the warning/count and navigation target update to the current valid preview or disappear when none contains overwrites
- **AND** obsolete navigation callbacks cannot reveal a retired preview or affect a replacement activation
- **AND** preview changes, rebuilds and layout changes do not automatically scroll or execute moderation

#### Scenario: Secondary metadata is disclosed
- **WHEN** the user opens technical details
- **THEN** existing available identifiers and timestamps remain accessible under the same authorization and private-data access rules
- **AND** no contributor name or email is shown, because submissions no longer hold them
- **AND** disclosure does not grant editing, acknowledgement or mutation authority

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

#### Scenario: Submission is no longer pending
- **WHEN** a moderation request is refused because the submission is no longer pending, including after an earlier moderation response was lost
- **THEN** the feedback says so and tells the operator to return to the list and reopen the submission
- **AND** it names no command that the current screen does not offer, and reopening shows the current remote status

### Requirement: Workspace controls use accessible application styling
The workspace SHALL use established semantic colors, typography and shapes, meaningful action labels, accessible focus order and at least 48 logical-pixel interactive targets. Status and blockers SHALL be understandable without color alone, and text SHALL respect ambient scaling.

#### Scenario: Keyboard and assistive-technology review
- **WHEN** a user navigates the workspace with keyboard or assistive technology
- **THEN** identity, content, verification, decisions and disclosures have a meaningful reading/focus order and action names
- **AND** locked fields cannot capture editing focus, disabled actions expose an understandable nearby reason and disclosure controls expose expanded state

#### Scenario: Photo removal is available
- **WHEN** an editable photo exposes removal
- **THEN** its labeled target meets the minimum interactive size without obscuring neighboring controls or changing deletion eligibility

### Requirement: Remediated presentation reflects current editorial meaning
The workspace SHALL render semantic comparisons and target identities from existing authorized state, without changing merge groups, command eligibility or validation ownership.

#### Scenario: Structured merge values are reviewed
- **WHEN** name, category, description, schedule or location groups contain structured, null or long values
- **THEN** proposed/current values use understandable Italian labels and complete evidence remains accessible
- **AND** differing rich and plain description representations remain distinguishable, and Keep Current receives the original group

#### Scenario: Failed Save feedback is corrected
- **WHEN** a relevant field changes after ordinary Save fails validation
- **THEN** outdated summary feedback is retired while unrelated notifications preserve meaningful feedback
- **AND** ordinary retry revalidates all existing requirements and captured continuation retains its bypass

#### Scenario: Selected Link identity changes
- **WHEN** an administrator taps a current Event candidate
- **THEN** its ID, name and municipality remain readable in verification and decision context after search-result invalidation and query changes
- **AND** manual entry, a different target or owner/activation replacement retire the captured identity; obsolete responses and callbacks cannot relabel the selected target
- **AND** the ViewModel's selected ID remains authoritative, with an unverified numeric fallback when no identity was explicitly selected, without a lookup or new eligibility condition

#### Scenario: Short decision viewport retains usable alternatives
- **WHEN** compact or expanded decisions coexist with keyboard insets and enlarged text
- **THEN** feasible layouts keep primary decisions and meaningful risks visible while reserving an editing viewport, with complete 48-pixel alternatives and isolated secondary scrolling
- **AND** when height is genuinely insufficient, a visible accessible "Decisioni" control identifies risks and opens the complete independently scrollable decision surface; primary, risk navigation and secondary targets remain sequentially reachable without requiring simultaneous visibility
- **AND** returning to content preserves form state, typed drafts and focus intent; evidence and invalid-Save navigation reveal actual reachable fields after closing that surface
- **AND** keyboard disappearance/reappearance does not unexpectedly close or reopen a deliberately selected surface

#### Scenario: Staged thumbnail rebuilds or changes owner
- **WHEN** ordinary edits, notifications or upload receipts rebuild the same selected-photo thumbnail
- **THEN** the rebuild performs no repeated file integrity I/O and retains the decode target adjusted to the device pixel ratio
- **AND** live selection, validation and upload behavior remain unchanged
- **AND** replacing the file, changing the owner or activation, or removing the photo invalidates the pending preview. An obsolete completion cannot expose another owner's media, and existing verification and private-media access boundaries continue to apply
- **AND** if the selected file is unavailable, the editor shows the error state and lets the operator replace the photo by picking again, as specified by `image-presentation`

#### Scenario: Finalized external update is reviewed
- **WHEN** an accepted or rejected external update has a missing start or comparison target
- **THEN** no instruction asks the administrator to correct its read-only fields; equivalent pending states retain their existing guidance and admission guards

### Requirement: Dashboard opens one local Editor

The app SHALL retain one active editing session. Dashboard alone SHALL admit one Editor selection at a time, including New and Edit. Another Editor SHALL open only after the previous one departs. Create adoption SHALL keep the same open editor.

#### Scenario: Competing Dashboard selections
- **WHEN** two Editor openings compete before the first route is installed
- **THEN** only one selection owns opening, and refusal, failure, return or retirement releases its reservation as applicable

#### Scenario: A subsequent selection
- **WHEN** an Editor departs and Dashboard admits a different selection
- **THEN** it opens at most one Editor for that selection subject to the existing dirty-field and route-ownership barriers. Unsaved fields require an explicit successful exit decision before replacement
- **AND** unsettled work of the departed Editor delays conflicting operations under the existing admission rules without delaying the new Editor's opening

#### Scenario: Ordinary reopen and initialization retry
- **WHEN** an authorized selection reopens a submission or retries failed initialization
- **THEN** the editor loads the server's current row and holds no state from an earlier editor
- **AND** installing or replacing the editing context starts no remote work by itself. Only the current authorized editor requests the detail, as defined in `An existing submission opens with its own detail request`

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

### Requirement: Local Save Progress observes admitted execution

An ordinary local fullscreen Progress route SHALL observe the exact admitted execution and retain the underlying authorized Editor. It SHALL own visible interaction, accessibility and Back. Running Progress SHALL refuse ordinary dismissal. Terminal dismissal SHALL reveal the same Editor. Progress installation SHALL confer no operation admission.

#### Scenario: Admission and presentation
- **WHEN** the Editor admits Save
- **THEN** eligible presentation observes that execution, and repeated taps while it is admitted or settling cannot add a second execution or Progress route
- **AND** if retirement prevents Progress installation, the work still follows its original admission and settlement contract

#### Scenario: Terminal actions
- **WHEN** the live Progress shows a terminal execution
- **THEN** Back dismisses Progress only, and applicable explicit Retry or repair may bind Progress to a newly admitted execution
- **AND** rebuild or restart never starts or replays Save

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
- **AND** this includes location/coordinate, Material date/time pickers, and moderation, photo removal and dirty-exit dialogs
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

### Requirement: Restructured surfaces preserve moderation privacy

Newly composed or moved editor surfaces SHALL preserve authorized readability and existing access boundaries for private or unpublished material. Deliberately public content and approved administrator account context SHALL retain their intended visibility.

#### Scenario: Private moderation evidence is rendered
- **WHEN** the editor renders private contributor details, unpublished material, comparison evidence, recovery details or private asset previews
- **THEN** those values remain readable only within their existing authorized scope
- **AND** Admin access, final status or publication of a related Event alone does not make the original private values public
- **AND** adjacent public content and approved administrator context retain their intended visibility

### Requirement: An existing submission opens with its own detail request

Each opening of an existing submission SHALL admit at most one automatic detail request, only for the current authorized editor. While earlier work blocks admission and the execution owner has not stopped, the editor SHALL show a waiting state with usable Back and no editing or moderation controls. Admission SHALL proceed automatically once unblocked. Waiting SHALL neither release nor cancel earlier work. Explicit Retry and recovery requests SHALL retain their admission rules.

#### Scenario: Reopening after leaving with a pending read
- **WHEN** the operator leaves submission A while its candidate search or preview is pending and opens the same or another submission with an execution owner that has not stopped
- **THEN** the new editor shows the waiting state while work blocks admission, then requests its own detail once after all earlier work settles, regardless of earlier success or failure, if it remains current and the execution owner has not stopped
- **AND** it shows only the detail of the submission that was opened

#### Scenario: Reopening after an authority change overtakes entered work
- **WHEN** authority is replaced while a mutation or detail read of submission A is already entered, and the new authority opens the same or another submission with an execution owner that has not stopped
- **THEN** the new editor waits for all earlier work to settle before it requests its detail, provided it remains current and the execution owner has not stopped
- **AND** for the same submission, the detail is requested only after the earlier mutation has settled

#### Scenario: Nothing is pending
- **WHEN** a current authorized editor opens an existing submission, no earlier work is pending and the execution owner has not stopped
- **THEN** its detail request is admitted at once without an operator action, and enters the repository once unless the editor is retired before entry

#### Scenario: Several earlier operations are pending
- **WHEN** more than one operation of an earlier editor is still pending and they settle in any order while the new editor remains current and the execution owner has not stopped
- **THEN** the detail request is admitted only after the last of them settles, and only once

#### Scenario: Earlier work never settles
- **WHEN** the earlier work stays pending indefinitely while the editor remains current and the execution owner has not stopped
- **THEN** the editor keeps showing the waiting state, does not repeat requests and lets the operator return to the Dashboard
- **AND** it does not report the earlier work as cancelled or completed

#### Scenario: The editor is retired while waiting
- **WHEN** the waiting editor is closed, loses authority or is replaced before its request is admitted
- **THEN** no detail request is ever admitted for it
- **AND** the later settlement publishes no data, error or effect of the earlier work, but it can make a current successor's own request admissible

#### Scenario: The editor is retired after its request was admitted
- **WHEN** the editor is closed, loses authority or is replaced after its detail request was admitted
- **THEN** a request that has not entered the repository never enters it, and one that has entered settles privately without publishing data, errors or effects to a later editor
- **AND** a later editor waits for that settlement if the earlier work is still pending when it opens and the execution owner has not stopped

#### Scenario: The execution owner has stopped
- **WHEN** an assertion has stopped the execution owner and an existing submission has no available detail, whether it is being opened or its first read ended that way
- **THEN** the editor states that editing has stopped and that the app must be restarted, and offers a usable Back
- **AND** it does not describe the ended execution as still running, promise an automatic start or attempt recovery

#### Scenario: The initial request fails
- **WHEN** the initial detail request ends with an expected failure or a handled runtime error after waiting, while the editor remains current and the execution owner has not stopped
- **THEN** the existing load failure is shown with its explicit Retry and return, and nothing is retried automatically
