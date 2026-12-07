# admin-submission-editor Specification

## Purpose

Provide one account-owned durable Admin editing session with continuous Save, recoverable staged progress and navigation that observes admitted work.

## Requirements

### Requirement: Account and activation authority guard every effect

Editor effects SHALL require the originating live presentation, reconciled continuous Admin authority and exact installed activation. Physical work SHALL retain its original owner and reservation through settlement. Revoked work SHALL have no stale publication or further unauthorized privileged phase.

#### Scenario: Account A to B
- **WHEN** an operation completes after its account authority ends and B is authorized
- **THEN** B receives no private data or effects from A, and original durable settlement remains recoverable only for its correct owner

#### Scenario: Session A1 to B to A2
- **WHEN** an old setter, dialog, picker or operation completes after its activation retires
- **THEN** equal durable identifiers do not restore its authority

### Requirement: Remote hydration preserves local intent
Restoration and fresh detail loading SHALL keep physical durability, effective local baseline and confirmed remote state distinct. Hydration SHALL not erase typing or checkpointed unconfirmed edits. Incompatible or failed loading SHALL settle as unavailable/conflicting while preserving work and permitting return or explicit reload.

#### Scenario: Typing during restore or hydration
- **GIVEN** a remote request was admitted before local edit B
- **WHEN** that request completes
- **THEN** B is not replaced, and stale success/failure cannot authorize a newer activation

#### Scenario: Checkpointed unconfirmed edit
- **GIVEN** local checkpoint A differs from its recorded remote baseline
- **WHEN** incompatible fresh remote B arrives
- **THEN** A remains intact even if locally checkpoint-clean and remote mutation stays unavailable until compatible authority exists

### Requirement: Save confirms only captured work
Save SHALL capture immutable fields and ordered staged identities at admission, checkpoint the attempt, persist remotely, adopt Create identity, then persist remaining staged assets in order. Later fields/checkpoints or uncaptured staged items SHALL remain pending. All remote calls SHALL execute outside local persistence arbitration.

#### Scenario: Checkpoint A settles after typing B
- **WHEN** A's checkpoint or remote confirmation finishes while C contains B
- **THEN** A alone is confirmed and B remains current and remotely unconfirmed
- **AND** a newer physical checkpoint B is not overwritten with A

#### Scenario: First Save followed by Save
- **GIVEN** new local UUID A has no remote ID
- **WHEN** Create and local adoption succeed and the user later Saves again
- **THEN** the same logical session uses Update for the authoritative ID and never issues a second Create

### Requirement: Staged Save preserves monotonic confirmed progress
New submissions SHALL permit local selection, preview and exact-identity removal before Create. Save SHALL preserve separate local bytes, confirmed upload and confirmed association facts. Retry SHALL skip confirmed work and retain failed/unstarted files. Moderation SHALL remain unavailable while fields, staged work or remote outcomes remain unconfirmed.

#### Scenario: Second image upload fails
- **GIVEN** first association and second upload receipt are confirmed but later work fails
- **WHEN** retry is explicitly admitted
- **THEN** confirmed association is not uploaded or inserted again, and confirmed second upload is reused
- **AND** unstarted files retain deterministic order

#### Scenario: Association reply is lost
- **WHEN** database association may have committed but its response is unavailable
- **THEN** the upload receipt and local file remain available and retry uses association replay rather than another upload

#### Scenario: Existing pending submission receives a new image
- **WHEN** a normal live picker returns for an already-persisted pending submission
- **THEN** its existing immediate upload/association behavior remains available with existing size/status/capacity protections
- **AND** interrupted-media restoration never starts that upload automatically

### Requirement: Terminal Save states remain usable and honest
Progress SHALL distinguish completed, partial, recoverable failure, unknown remote outcome and unexpected failure. Every terminal state SHALL allow return to the same editor. Retry SHALL require matching presentation authority and a safe phase policy; ambiguous Update SHALL use explicit read-back rather than blind resend.

#### Scenario: Unknown Update
- **WHEN** Update response is lost
- **THEN** the editor retains local fields and progress offers return/read-back without claiming failure or success
- **AND** equality confirms observed fields and further writes remain conditional on the exact server token, while different/missing/moderated remote state follows the guarded recovery branches below

#### Scenario: Local adoption or receipt persistence fails
- **WHEN** remote work is confirmed but local metadata is not committed
- **THEN** progress reports partial/local repair, preserves confirmed evidence and does not repeat confirmed remote work solely to clean up

### Requirement: Successful Save preserves the open editor
Save success SHALL keep the editor open, adopt authoritative identity/status without erasing newer fields or known assets, and invalidate obsolete moderation confirmations. Other moderation operations SHALL retain their existing protections and SHALL NOT be moved into Save Progress.

#### Scenario: Save completes with a status dialog open
- **WHEN** the admitted Save settles
- **THEN** it neither closes the editor nor executes the old confirmation
- **AND** a fresh confirmation is required under current revision/authority

#### Scenario: Update response omits associations
- **WHEN** a field Update succeeds with an incomplete asset envelope
- **THEN** known confirmed associations are preserved until a complete authoritative asset refresh replaces them

### Requirement: Unresolved Update recovery distinguishes version and projection
Read-back SHALL compare captured A/V with the authoritative row. Compatible pending A SHALL confirm only its observed row/token. A compatible pending row still at V SHALL permit explicit original A/V retry through the existing Save Command. Other outcomes SHALL follow the scenarios below without borrowing a fresh token or inferring old HTTP settlement. All branches SHALL preserve newer C/P.

#### Scenario: A first Update has a proven pre-invocation refusal
- **WHEN** the repository proves that the newly captured Update never entered endpoint invocation and exact local settlement succeeds
- **THEN** the current Editor retains its fields, reports a recoverable failure and requires fresh compatible remote evidence before another explicit Save
- **AND** an error after invocation entry provides no such proof, including a timeout or response decoding failure. A restored or previously attempted intent still requires conservative recovery

#### Scenario: Intent committed before dispatch and remote remains V
- **GIVEN** durable Update A/V and newer local checkpoint B survive process death
- **WHEN** explicit read-back observes the compatible pending row at V with fields different from A
- **THEN** the editor/progress offers explicit original A/V continuation, leaving B untouched
- **AND** initialization and read-back perform no Update

#### Scenario: Original A and retry race
- **WHEN** explicit original A/V retry races the old request
- **THEN** the existing exact-token predicate fences a later incompatible write
- **AND** token rejection requires read-back again rather than blind retry, fresh-token substitution or presumed success

#### Scenario: Newer remote fields have another token
- **WHEN** read-back returns fields other than A at a different exact token
- **THEN** local work remains and the obsolete intent is locally settled as conflict
- **AND** no immediate Save using the historical token or automatic overwrite with the new token is allowed

#### Scenario: Read-back cannot establish a compatible pending row
- **WHEN** the row is missing, finalized, provenance-incompatible, or cannot be read
- **THEN** no remote mutation is admitted and local work is retained
- **AND** a read failure retains the unresolved intent rather than proving non-application

### Requirement: Recovery choices require current observation authority
Existing account and operation guards SHALL also govern recovery choices. A choice SHALL bind exact account, session, target, activation, observation and current local field revision. Superseding reads, edits, mutations or revocation SHALL invalidate old choices. Rechecking SHALL occur before baseline effects; rejected stale choices SHALL produce no field, persistence, mutation or navigation effect.

#### Scenario: Repeated callback after a completed choice
- **WHEN** a recovery choice has already completed for an observation
- **THEN** its consumed callback cannot apply another choice or repeat baseline effects

#### Scenario: Edit or refresh supersedes a rendered choice
- **WHEN** a field edit, another read admission or a mutation occurs after a recovery choice is rendered
- **THEN** the old callback is refused and a current comparison must be reviewed
- **AND** failure of a newer read does not reactivate the older observation

#### Scenario: Account and session return do not revive callbacks
- **WHEN** A1's read or choice completes after account/session replacement B then A2
- **THEN** none of A1's fields, receipt effects, errors, navigation or authority publishes into A2 even if durable identities match
- **AND** physically running work retains and releases only its original reservation on settlement

#### Scenario: Choice races queued checkpoint
- **WHEN** a recovery choice waits behind local work and its captured revision becomes obsolete
- **THEN** it is refused without resetting any newer checkpoint or accepted baseline

### Requirement: Fresh Save authority cannot replace unresolved request authority
Existing A/V recovery SHALL remain authoritative until safe durable settlement and physical barriers release. New Save SHALL capture its token from the accepted remote baseline, qualified by account/session/target/activation/observation. Display metadata SHALL grant no authority or change an intent. Token observation SHALL NOT imply cancellation or retry. Conditional Update and no-op field skipping SHALL remain.

#### Scenario: Original request remains possible at V
- **GIVEN** unresolved Update A/V and newer local B
- **WHEN** read-back observes compatible pending fields different from A at V
- **THEN** only existing explicit original A/V continuation or another read-back is available
- **AND** accepting or preserving an observation cannot clear the intent or authorize B/V, while checkpoint/return preserves B

#### Scenario: Another token fences the original request
- **GIVEN** unresolved A/V and observed incompatible fields at another exact token W
- **WHEN** existing read-back durably settles A/V as fenced conflict
- **THEN** no Save is automatically admitted
- **AND** a subsequent current observation and explicit local-preservation choice can authorize only a new captured Save against W

#### Scenario: Local proof settlement fails
- **WHEN** clearing a proven rejected or fenced intent fails in local persistence
- **THEN** all field choices granting mutation remain blocked, original work remains, and only existing safe local repair or read-back paths can remove that barrier
- **AND** retrying repair sends no remote field request

#### Scenario: Replayed Create returns changed remote content
- **WHEN** same-UUID Create replay discovers a changed or finalized authoritative record
- **THEN** existing atomic identity adoption is retained and subsequent recovery reviews that record without allocating another owner or creating again

#### Scenario: F2 New field attempt captures authorized W
- **GIVEN** original A/V was safely durably settled or fenced, its physical operation settled, and a current pending observation W is explicitly reconciled with Keep local
- **WHEN** a separate validated Save of local B is admitted
- **THEN** it captures the exact W from the accepted remote baseline and current account/session/submission/activation/observation qualification
- **AND** the same qualification is checked before new intent persistence and dispatch; the new B/W intent cannot take its token from display metadata
- **AND** later detail publication cannot rewrite B/W or historical A/V

#### Scenario: F2 Unresolved A/V cannot borrow W
- **GIVEN** original A/V still requires read-back or settlement and W is displayed by a detail refresh
- **WHEN** Keep local or a new Save tries to use W
- **THEN** no new field Save is authorized and any permitted original continuation still sends captured A/V unchanged

#### Scenario: F2 Superseded observation cannot authorize the attempt
- **WHEN** W is superseded, fails current qualification or becomes obsolete before reconciliation commits or before a newly captured attempt passes its pre-dispatch checks
- **THEN** that completion authorizes no new Save, performs no token substitution and preserves current local work for renewed recovery

#### Scenario: F2 Server advances W to X
- **GIVEN** a new local B/W attempt was safely admitted from reconciled W
- **WHEN** a concurrent server change advances W to X before the conditional Update applies
- **THEN** existing SUBMISSION_CHANGED handling preserves local fields/checkpoint and follows existing intent-settlement/read-back rules
- **AND** no automatic retry substitutes X

#### Scenario: F2 A1 token cannot authorize A2
- **WHEN** A1's observed W or reconciliation callback arrives after B and A2 activate, even with the same durable account/session/target identifiers
- **THEN** A1 cannot publish or supply the accepted baseline/token for A2 or release its operation reservation

#### Scenario: F2 No-op and asset-only Save preserve field skipping
- **GIVEN** no unresolved field intent and captured fields equal the current qualified accepted remote projection
- **WHEN** explicit Save has no field changes or only staged work
- **THEN** no field Update is sent merely to consume W
- **AND** existing local checkpoint and eligible staged receipt work retain their ordering without another mutable token authority

### Requirement: Unavailable recovery outcomes are explicit and settled
Existing protected failures SHALL additionally distinguish retryable reads, incompatible detail, finalized targets, missing targets and denied authority. Each attempt SHALL stop loading and retain local work. Explicit retry or recheck SHALL use new read authority without remote replay. Final/missing/denied state SHALL not authorize remote mutations or silently become Create.

#### Scenario: Transient read failure after a previous success
- **WHEN** a current remote read fails with a transport or expected transient error
- **THEN** current/effective/physical/remote baselines and staged evidence remain, old mutation authority is unavailable, and explicit Retry, local checkpoint and return remain usable
- **AND** retry starts one read without Save, upload, association or moderation

#### Scenario: Pending becomes final
- **WHEN** a fresh observation reports accepted or rejected status while local work remains
- **THEN** remote final status is shown separately from preserved local fields and Save, remote asset changes and moderation are unavailable
- **AND** local checkpoint/removal, return and deliberate recheck remain available without clearing unresolved intent merely because status is final

#### Scenario: Initial or later record is missing
- **WHEN** a read returns typed NOT_FOUND
- **THEN** a settled record-unavailable state retains local work and permits return, checkpoint when initialized, and deliberate recheck
- **AND** it offers no acceptance of invented remote fields, conversion to Create or automatic owner/intent deletion

#### Scenario: Backend denies authorization before local auth updates
- **WHEN** a current request returns 401 or 403
- **THEN** remote mutation and recovery-choice authority and old moderation acceptance are invalidated immediately
- **AND** only valid current staff authorization plus a new successful detail observation can restore remote availability
- **AND** actual account/role revocation hides private local state through the existing auth lifecycle

#### Scenario: Observation has no usable token or identifies another target
- **WHEN** a detail response lacks an exact field token, identifies another remote target or has unsupported context
- **THEN** it authorizes no field choice or Save, retains local work and settles unavailable with explicit reload/return

#### Scenario: Local initialization or remote decoding is incompatible
- **WHEN** local restoration/reconciliation fails or detail cannot be decoded into a usable observation
- **THEN** the attempt settles unavailable with explicit retry and return, creates no substitute owner and preserves rows/files
- **AND** recovery choices remain disabled until complete local initialization and a usable remote observation exist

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

### Requirement: Exit prompts reflect local field changes only
Voluntary Editor departure SHALL compare current fields with the effective local baseline. Remote unsaved work, durable staged assets, receipts and unresolved write intent SHALL NOT alone trigger field-discard confirmation. Existing moderation dirtiness SHALL retain its broader remote-work meaning.

#### Scenario: Pristine new editor
- **WHEN** an untouched new Editor is left with no running barrier
- **THEN** departure needs no dialog, local write or remote request

#### Scenario: Remote work is locally checkpoint-clean
- **WHEN** current fields equal the effective baseline but remote confirmation, staged assets or an unresolved write outcome remain
- **THEN** ordinary departure needs no field-discard prompt and retains all durable work
- **AND** this does not grant remote Save or moderation authority

#### Scenario: Uncheckpointed fields
- **WHEN** current fields differ from the effective baseline and an otherwise eligible voluntary departure is requested
- **THEN** exactly one three-choice Save and Exit, Discard and Exit, Cancel dialog is presented

### Requirement: Save and Exit confirms a local checkpoint
Save and Exit SHALL checkpoint only immutable reviewed fields for the exact activation, accepting incomplete input and preserving intents and staged work. Superseded field or baseline/recovery state SHALL refuse before persistence, without substituting newer fields. Voluntary departure SHALL require confirmed reviewed fields, checkpoint-clean current fields and current decision authority. Copy SHALL distinguish local checkpoint from separately admitted remote Save/Progress.

#### Scenario: Local checkpoint succeeds
- **WHEN** Save and Exit checkpoints the captured current fields successfully with unchanged exit authority
- **THEN** removal is authorized once and the same session can restore those fields
- **AND** no Create, Update, upload, association or moderation request is issued

#### Scenario: Checkpoint fails or newer typing remains
- **GIVEN** the originating Editor and authority remain current
- **WHEN** checkpointing fails or newer edits remain uncheckpointed after it finishes
- **THEN** voluntary departure is refused and local work remains available, including newer edits without overwriting or implicitly persisting them
- **AND** checkpoint failure leaves explicit retry available with feedback owned by the still-current Editor

#### Scenario: Retirement overtakes a dirty decision or checkpoint
- **WHEN** authority is revoked or mandatory Workspace retirement overtakes an open dirty decision, a queued checkpoint or a write already in progress
- **THEN** the private presentation retires without awaiting consent or settlement
- **AND** an obsolete decision cannot start a checkpoint or discard, publish feedback or remove another presentation
- **AND** a queued write that has not entered persistence cannot start, while already-entered persistence follows its exact-owner settlement contract without affecting the successor

#### Scenario: Reviewed fields superseded before checkpoint execution
- **GIVEN** the exit decision reviewed immutable fields A and their effective baseline, field revision and recovery context
- **WHEN** the Exit checkpoint waits behind local work and current fields change to B before its serialized action executes
- **THEN** that action refuses before any Exit checkpoint write or baseline advancement
- **AND** it neither persists nor silently reselects B, and while the Editor remains current voluntary departure is refused and B remains available

#### Scenario: Newer fields arrive after reviewed persistence begins
- **GIVEN** the reviewed A passed serialized admission and its persistence has begun
- **WHEN** current fields become B before that write completes successfully
- **THEN** the write may finish for A without rollback, P/E become A under the same activation, and current B remains uncheckpointed
- **AND** B is neither overwritten nor confirmed and, while the Editor remains current, voluntary departure is refused

#### Scenario: Equal fields do not revive a superseded decision
- **WHEN** current fields still equal reviewed A but its effective baseline, relevant baseline/recovery identity, field revision or activation has been superseded before persistence
- **THEN** the Exit checkpoint refuses without writing even if a clean-state check would pass
- **AND** an obsolete A1 result cannot authorize removal in A2 or another route

#### Scenario: Affirmative exit requires the reviewed checkpoint and current authority
- **WHEN** the reviewed checkpoint completes and the originating local decision is about to authorize departure
- **THEN** it requires confirmed reviewed A, unchanged reviewed field intent, checkpoint-clean current fields and the original route/account/session/target/activation authority
- **AND** only its own checkpoint baseline advancement is permitted; unrelated supersession prevents the decision from authorizing voluntary departure

### Requirement: Cancel and discard retain private work boundaries
Cancel or dismissal SHALL retain a still-current Editor unchanged. Discard and Exit SHALL authorize voluntary departure only after successful restoration to the reviewed effective baseline with current authority. It SHALL preserve physical checkpoints, accepted remote evidence, staged work, unresolved intents and navigation evidence. Mandatory retirement remains independent of this decision.

#### Scenario: Source decisions after voluntary exit
- **WHEN** a current Editor successfully completes Discard
- **THEN** the source acknowledgment, its hash and the ignore-source choice are cleared before reopening
- **AND** Cancel and unsuccessful or obsolete Discard retain those choices

#### Scenario: Discard succeeds with different physical baseline
- **GIVEN** P=A and E=B with current edits C
- **WHEN** current authorized Discard and Exit succeeds
- **THEN** C becomes B and the owning voluntary departure proceeds once while P remains A

#### Scenario: Discard fails
- **WHEN** discard fails or its reviewed revision is superseded while the Editor and authority remain current
- **THEN** voluntary departure is refused and newer fields and durable work remain available

#### Scenario: Cancel and modal Back
- **WHEN** Cancel, Escape, modal Back or barrier dismissal occurs
- **THEN** no field, persistence or underlying route-pop effect is authorized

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

Admitted mutations and existing local operation barriers SHALL refuse ordinary Editor departure without prompting. Only the current successful moderation execution may close its Editor without another dirty decision. Save SHALL leave the Editor open.

#### Scenario: Mutation already admitted
- **WHEN** Back is requested during an admitted mutation
- **THEN** ordinary departure is refused without prompting

#### Scenario: Progress return
- **WHEN** terminal Progress is dismissed
- **THEN** the same Editor remains without starting a dirty decision

#### Scenario: Moderation closure
- **WHEN** a qualifying moderation execution completes
- **THEN** only a current authorized effect can close its originating Editor
- **AND** covered, repeated or obsolete results cannot authorize another closure

### Requirement: Auth revocation preempts exit decisions

Authority loss SHALL immediately revoke private effects. The authorized subtree and its private surfaces SHALL retire together on reconciliation or mandatory removal. Withdrawal SHALL never wait for consent, persistence or physical work. Qualifying Auth-driven retirement of the installed editing context SHALL independently trigger the preservation contract in `admin-draft-persistence`.

#### Scenario: Private Flutter surface belongs to its originating presentation
- **WHEN** a private Admin presentation opens a Flutter modal route, dialog, picker, popup, menu or overlay
- **THEN** it belongs to the appropriate private presentation owner and retires with that owner without exposing content, input, focus, semantics or obsolete effects
- **AND** route-backed surfaces dismiss through their actual owning route or dialog context, and other surfaces dismiss through their presentation owner
- **AND** this includes location/coordinate, Material and Cupertino date/time pickers, and moderation, photo removal and dirty-exit dialogs
- **AND** shared public callers retain their presentation and Navigator ownership, and the external native image picker retains its separate request and settlement contract

#### Scenario: Logout with open dialog or checkpoint
- **WHEN** retirement overtakes an open modal, pending exit decision, gesture or admitted operation
- **THEN** old callbacks have no authority and outgoing layers expose no retired content, controls or feedback after reconciliation
- **AND** already-entered work follows its original settlement contract. Same-authority presentation removal retains the installed editing context and its ordinary work under the existing rules, without emergency checkpointing
- **AND** original-account reopening after successful emergency preservation uses the preserved fields as the effective local baseline for later Discard. Ordinary Discard continues to restore the current effective baseline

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
- **WHEN** a pending submission has unconfirmed fields or staged work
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
- **WHEN** the user opens contributor or technical details
- **THEN** existing available email, identifiers and timestamps remain accessible under the same authorization and sensitive-data masking
- **AND** disclosure does not grant editing, acknowledgement or mutation authority

### Requirement: Final submissions are readable and explicitly read-only
Accepted and rejected submissions SHALL present content and location at normal reading contrast with explicit final status and read-only labeling. Applicable publication linkage SHALL be discoverable. Presentation SHALL prevent editing through pointer and keyboard input without dimming the entire content.

#### Scenario: Accepted or rejected content is reviewed
- **WHEN** a finalized submission opens
- **THEN** content, photos and location are readable, final status is evident and any existing publication linkage is visible
- **AND** Save and moderation mutation controls are absent, with editing unavailable through focus or pointer interaction
- **AND** separately preserved local recovery work retains its existing allowed local-only actions

### Requirement: Recovery and operation feedback remains actionable
The workspace SHALL visibly distinguish loading, running operations, recoverable errors, conflicts and uncertain remote-save outcomes. It SHALL prioritize the current allowed recovery step over moderation, retain progress/error information for photos and preserve access to existing recovery choices without implying remote success or durability.

#### Scenario: Recovery or unknown save outcome blocks normal work
- **WHEN** the editor has a conflict, unavailable remote state or unresolved save outcome
- **THEN** a prominent summary explains the blocker and exposes the existing applicable read-back, reload, resume, field-settlement, comparison, checkpoint or return choices
- **AND** no new save/retry is inferred from displaying or expanding recovery information

#### Scenario: Operation runs or fails
- **WHEN** an operation is running or returns a failure
- **THEN** its action shows recognizable progress or actionable error feedback, competing operations retain their existing disabled states and repeated taps do not start duplicate work
- **AND** an error does not clear fields, staged progress or review evidence beyond existing invalidation rules

### Requirement: Workspace controls use accessible application styling
The workspace SHALL use established semantic colors, typography and shapes, meaningful action labels, accessible focus order and at least 48 logical-pixel interactive targets. Status and blockers SHALL be understandable without color alone, and text SHALL respect ambient scaling.

#### Scenario: Keyboard and assistive-technology review
- **WHEN** a user navigates the workspace with keyboard or assistive technology
- **THEN** identity, content, verification, decisions and disclosures have a meaningful reading/focus order and action names
- **AND** locked fields cannot capture editing focus, disabled actions expose an understandable nearby reason and disclosure controls expose expanded state

#### Scenario: Photo removal is available
- **WHEN** an editable photo exposes removal
- **THEN** its labeled target meets the minimum interactive size without obscuring neighboring controls or changing deletion eligibility

### Requirement: Restructured surfaces retain selective Replay classification
Every newly composed or moved editor surface SHALL preserve the canonical session-replay-privacy classification through official masking boundaries. Protection SHALL follow the rendered values, including disclosed comparison evidence and private assets, rather than Admin access, final status or related publication alone. Deliberately public content and approved administrator account context SHALL retain their intended visibility.

#### Scenario: Classified private moderation evidence is rendered
- **WHEN** redesigned pending human, imported create/update, stale-source, recovery or finalized presentations render classified private values
- **THEN** original contributor name/email, unpublished identity, private authored content/location, private or unpublished source snapshots, moderated values, classified private base/source/current evidence, pending-submission warnings, recovery/technical details and private asset previews retain official masking ancestors
- **AND** adjacent deliberately public Event content and approved create-mode administrator identity retain their intended visibility
- **AND** publication of a related Event does not by itself reclassify original or unpublished values as public

#### Scenario: Masking regression coverage is assessed
- **WHEN** focused widget tests inspect the restructured private/public boundaries
- **THEN** they verify official application masking ancestors and authorized readability, without claiming native Replay pixel output or changing global privacy configuration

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
- **WHEN** ordinary edits, notifications or upload receipts rebuild a staged thumbnail
- **THEN** the existing resolution Future is retained without repeated file integrity I/O, and the DPR-adjusted thumbnail size supplies the decode target
- **AND** staging, masking, validation and upload behavior remain unchanged
- **AND** file/owner/activation replacement or removal retires that resolution; explicit retry after resolution failure retains the original verification and masking boundaries and obsolete completion cannot expose another owner's media

#### Scenario: Finalized external update is reviewed
- **WHEN** an accepted or rejected external update has a missing start or comparison target
- **THEN** no instruction asks the administrator to correct its read-only fields; equivalent pending states retain their existing guidance and admission guards

### Requirement: Dashboard opens one local Editor

The app SHALL retain one active editing session. Dashboard alone SHALL admit one Editor selection at a time, including New, Edit, same-session reopening and interrupted recovery. Another Editor SHALL open only after the previous one departs. Create adoption SHALL keep the same durable session.

#### Scenario: Competing Dashboard selections
- **WHEN** two Editor openings compete before the first route is installed
- **THEN** only one selection owns opening, and refusal, failure, return or retirement releases its reservation as applicable

#### Scenario: A subsequent selection
- **WHEN** an Editor departs and Dashboard admits a different selection
- **THEN** it opens at most one Editor for that selection subject to the existing unsettled-work and dirty-field barriers. Uncheckpointed fields require an explicit successful exit decision before replacement
- **AND** local checkpointing still accepts incomplete fields

#### Scenario: Ordinary reopen and initialization retry
- **WHEN** an authorized selection reopens a compatible exact session or retries failed initialization
- **THEN** matching installed state is reused where eligible, and authoritative reopening respects the ordered local persistence and exact recovery contracts
- **AND** replacement does not implicitly discard, checkpoint or start remote work

### Requirement: Admin operation assumes sequential trusted-device use

Admin SHALL support sequential use on a small number of trusted devices. Local drafts belong to their device and account. Simultaneous multi-device administration, collaborative editing and cross-device draft synchronization are outside this contract.

#### Scenario: Server changed since an earlier device's edit
- **WHEN** a locally retained draft is later opened against incompatible fresh server fields, or its conditional Update encounters a version conflict
- **THEN** the Editor preserves local work and uses explicit review, conflict rejection and retry under existing result and settlement rules, without automatically merging fields or replaying the request
- **AND** the operating model grants no authorization exception, inter-device lock or session exclusivity. Exact account ownership and local asynchronous protections still apply

### Requirement: Editor readiness and operation evidence belong to one installed context

Editor readiness, private publication and work admission SHALL agree on the exact installed activation and its account, stable editing session and target. A failed, refused, superseded or retired attempt SHALL confer no readiness or operation authority. Reuse SHALL require a coherent installed context. Durable identity alone SHALL never revive obsolete runtime authority.

#### Scenario: An interrupted replacement is retried
- **GIVEN** A was installed and a selection for B started initialization
- **WHEN** B's source retires before installation and its physical initialization completes, even without a successor selection
- **THEN** that attempt cannot install or publish B or lend A's evidence to B
- **AND** reopening B must successfully establish its own context before exposing ready state, without consuming A's retained work or barriers on refusal or failure

#### Scenario: Evidence qualifies an operation
- **WHEN** rendering or admitting an operation depends on remote detail, status, exact version, contributor, metadata, assets or capacity, moderation selection, acknowledgment, preview, candidates, recovery observations or receipt qualification
- **THEN** the target and required evidence agree with the installed activation and draft identity, regardless of which presentation fields were reset
- **AND** delayed observations cannot affect a different activation and failed reads preserve eligible partial observations and previously accepted evidence under their existing rules
- **AND** a remote observation alone does not become an accepted remote baseline, and field-only local work or Create has no remote-detail prerequisite

#### Scenario: Create adopts its remote target during Save
- **WHEN** a confirmed Create adopts a remote target
- **THEN** the same account and durable editing session retain current fields, newer typing, checkpoints, staging and applicable durable settlement evidence
- **AND** old target-bound callbacks and incompatible evidence become obsolete. Only the legitimate admitted Save continuation and newly qualified context can act on the adopted target
- **AND** Progress retains the same admitted execution and a later Update obtains its own qualifying target evidence

### Requirement: One decision owns voluntary local Editor departure

Voluntary Editor departures SHALL share one current dirty decision. Only its originating route and exact reviewed activation may consume the result. The decision SHALL be revalidated after awaits and before removal. Cancellation or failure SHALL release only the originating decision.

#### Scenario: Competing Back or obsolete result
- **WHEN** another Back request overlaps a dirty decision or the source loses authority while the dialog or checkpoint is pending
- **THEN** at most one eligible request removes the originating Editor
- **AND** no obsolete completion can start another checkpoint, discard newer edits, show stale feedback or remove another presentation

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

### Requirement: Editor offers explicit choices for incompatible remote fields
Existing hydration protects local intent. The editor SHALL additionally present the current local fields alongside a fresh incompatible remote observation, identify differing editable groups and status, and offer explicit acceptance or local preservation. The Italian Accept action SHALL say that it saves to the local draft and replaces the previous saved copy. Neither choice SHALL execute remote Save or merge fields automatically.

#### Scenario: Incompatible checkpointed work is reviewed
- **GIVEN** local checkpoint L differs from its recorded remote baseline
- **WHEN** fresh pending remote B has incompatible editable fields
- **THEN** L remains current until a deliberate choice and the editor shows local versus B values for differing groups
- **AND** description and its rich content, schedule values, and city/coordinates are presented as coherent groups without automatic merging

#### Scenario: Accept observed remote fields and save the local draft
- **GIVEN** a selectable current observation and no unresolved write or settlement barrier
- **WHEN** the user chooses `Accetta e salva nella bozza locale`
- **THEN** the Editor reports success only after durable acceptance of the selected fields and comparison baseline under `admin-draft-persistence`
- **AND** the local copy is replaced under its exact owner. The Editor replaces current fields with the selected snapshot only if newer typing has not superseded the captured field revision
- **AND** failure leaves legitimate current fields and evidence available with explicit retry. Obsolete callbacks have no presentation effects

#### Scenario: Preserve local fields for later Save
- **GIVEN** a current authorized compatible pending observation and no unresolved write or settlement barrier
- **WHEN** the user chooses to keep local fields for a later Save
- **THEN** current/effective/physical fields remain unchanged while that observation becomes the remote comparison baseline and conditional authority
- **AND** only a separately admitted validated Save can send the preserved fields with the observed exact token under a new attempt identity
