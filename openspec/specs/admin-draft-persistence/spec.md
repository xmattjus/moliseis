# admin-draft-persistence Specification

## Purpose

Provide account-isolated Admin draft persistence and local session semantics for the application-owned editor, including lossless checkpoints, confirmed identity adoption and durable unresolved Save intent.

## Requirements

### Requirement: Local persistence remains separate from editor integrations
The application layer owns authentication, HTTP, picker, navigation and remote Save. Local persistence arbitration SHALL order checkpoints, hydration, identity adoption and staged commits without holding remote or picker interactions. Local identifiers alone grant no backend idempotency. Replay and conditional Update are defined in `admin-submission-save-idempotency`.

#### Scenario: An editor operation reaches an external boundary
- **WHEN** an Admin editor operation needs authentication, navigation, a picker or remote Save
- **THEN** the application layer runs the integration outside local arbitration

#### Scenario: Save or asset cleanup settles
- **WHEN** Save or asset cleanup finishes for a durable owner
- **THEN** that owner remains retained without owner retirement or finalization

#### Scenario: The Admin editor resumes
- **WHEN** Admin resumes its exact-account editor
- **THEN** it restores editor state independently of interrupted media and does not read native lost data
- **AND** Android shared-cache attribution remains unresolved and Public recovery is unaffected

#### Scenario: The Admin editor reviews a field exit
- **WHEN** the Admin editor presents the field-exit decision defined in `admin-submission-editor`
- **THEN** the persistence boundary supplies reviewed checkpoint and effective-field discard authority without owning presentation or navigation

### Requirement: Local identity binds exact account session and target
A local draft SHALL have a stable secure local session identity and editing-account identity distinct from its technical storage key and optional remote submission ID. Durable lookup SHALL distinguish a new target from each existing remote target. Account/target changes SHALL NOT reassign an existing session's fields or assets.

#### Scenario: Untouched local context
- **WHEN** a caller prepares a fresh local context without requesting persistence
- **THEN** it receives a stable local identity without any disk write or remote ID

#### Scenario: Admin edits another contributor's submission
- **WHEN** account A prepares local work for a remote submission created by B
- **THEN** A owns the local session independently of the contributor
- **AND** mutable display name/email changes do not rotate ownership

#### Scenario: Inactive session is retained
- **WHEN** a caller activates another account or target
- **THEN** prior durable sessions and their files remain isolated and recoverable

### Requirement: Incomplete fields are immutable and losslessly checkpointed
A draft snapshot SHALL preserve nullable category, city, name, description, deeply immutable rich-text operations, complete event temporal state and exact coordinate text. Persistence SHALL not require valid remote input or include transient presentation, search, preview, acknowledgement or command state. Structural equality SHALL include every editable value and owner identity.

#### Scenario: Incomplete temporal and coordinate values round-trip
- **WHEN** an enabled event has an unresolved start, retained final civil day, all-day mode or invalid raw coordinate half-pair
- **THEN** checkpoint restoration retains those exact values without inventing a time or numeric pair

#### Scenario: Original description is mutated
- **WHEN** nested caller-owned rich-text data changes after snapshot capture
- **THEN** the snapshot, equality and hash remain unchanged

#### Scenario: Local text remains exact
- **WHEN** whitespace or decimal-comma coordinate text changes
- **THEN** structural local equality reflects the exact text change
- **AND** persistence does not coerce it through remote validation

### Requirement: Effective local baseline is separate from physical durability
Local user dirtiness SHALL compare current fields with their effective comparison baseline, separately from the last physically persisted checkpoint and confirmed remote baseline. Authoritative hydration SHALL NOT claim a local write or mark an unmodified editor locally dirty. Known owner existence SHALL NOT imply that current fields match disk.

#### Scenario: Clean A is authoritatively hydrated to B
- **WHEN** checkpoint A has no unconfirmed remote edits and verified remote B is accepted without user mutation
- **THEN** current/effective state becomes B and local dirtiness remains false
- **AND** physical checkpoint remains A without a write

#### Scenario: Switch immediately after hydration
- **WHEN** B was authoritatively hydrated over clean A and another target is requested without user edits
- **THEN** the local component permits switching without forcing a checkpoint of B

#### Scenario: User changes hydrated B to C
- **WHEN** the user changes accepted B into C
- **THEN** C differs from effective baseline B and is locally dirty
- **AND** the existing physical checkpoint A remains separately identifiable

#### Scenario: Restart before B is checkpointed
- **WHEN** the component restarts after hydration B with no later checkpoint
- **THEN** it restores physical A and its recorded remote baseline
- **AND** it does not report B as persisted or the saved remote context as freshly verified

### Requirement: Checkpoint completion confirms only its captured snapshot
Field mutations SHALL NOT autosave. A successful checkpoint SHALL confirm only the captured immutable snapshot. An equal known physical checkpoint, including its recorded remote baseline, SHALL skip rewriting. Failure SHALL preserve the previous checkpoint and effective baseline. An untouched absent ordinary checkpoint SHALL be a no-op, while required durable ownership SHALL force its first write.

#### Scenario: Checkpoint A finishes while current fields are B
- **WHEN** A is being persisted, fields change to B, and A succeeds
- **THEN** the physical checkpoint becomes A and, for the original live matching activation, E becomes A while current B remains locally dirty

#### Scenario: Failed checkpoint preserves all baselines
- **WHEN** captured C fails to persist
- **THEN** current C remains available and neither effective nor physical checkpoint advances

#### Scenario: Checkpoint after hydration
- **WHEN** B is effective/current, physical checkpoint is A, and an explicit checkpoint is requested
- **THEN** B is physically written despite local dirtiness being false
- **AND** success makes B the physical/effective checkpoint without confirming a remote Save

#### Scenario: Checkpoint edited C
- **WHEN** B was hydrated, user edits C, and C checkpoints successfully
- **THEN** physical/effective checkpoint becomes C and confirmed remote baseline remains B

#### Scenario: Known equal physical checkpoint
- **WHEN** current fields and recorded remote baseline equal the known physical checkpoint
- **THEN** the checkpoint succeeds without a redundant write and establishes its fields as the effective baseline only for its original live matching activation

#### Scenario: Returning to physical fields after hydration
- **WHEN** physical A records remote A, hydration accepts B, and the user returns the fields to A and checkpoints
- **THEN** the checkpoint persists A with remote baseline B and establishes effective A
- **AND** restart retains the unconfirmed revert instead of treating A as remotely confirmed

#### Scenario: Fresh ordinary versus required checkpoint
- **WHEN** a fresh untouched absent context requests an ordinary checkpoint and later requires a durable owner
- **THEN** the ordinary request makes no write and the ownership request performs the first real checkpoint before file acquisition

#### Scenario: Checkpoint settles after activation retirement
- **WHEN** an authorized checkpoint settles through physical equivalence or successful write after its activation retires
- **THEN** it settles for its captured owner without accessing or mutating retired or successor runtime state

### Requirement: Hydration preserves unconfirmed local intent
Remote hydration supplied by a caller SHALL be accepted only when it cannot overwrite uncheckpointed edits or a checkpoint containing incompatible unconfirmed remote edits. Rejected hydration SHALL preserve local content and durability. Local checkpoint success SHALL never imply remote Save success, fresh authorization or moderation readiness.

#### Scenario: Checkpointed dirty remote intent is protected
- **WHEN** a restored checkpoint equals its effective baseline but contains edits relative to its recorded remote baseline and new remote detail conflicts
- **THEN** hydration returns a preserved/blocked outcome without replacing its fields/checkpoint

#### Scenario: Uncheckpointed typing is protected
- **WHEN** current fields differ from effective baseline as a remote candidate arrives
- **THEN** that candidate cannot replace current fields by convenience

#### Scenario: Local checkpoint cannot confirm remote fields
- **WHEN** a remotely unconfirmed local snapshot checkpoints successfully
- **THEN** only local durability changes and its remote confirmation remains outstanding

### Requirement: Hydration publication follows latest request admission
Within an activation, each hydration request SHALL receive an increasing admission revision. Only the latest admitted token with matching owner/target/activation SHALL publish success or failure after rechecking inside local arbitration. Stale results SHALL change none of C/E/P/R, readiness or accepted context metadata and SHALL NOT checkpoint. Newer failure SHALL NOT revive older authority. The local component SHALL not fetch remote data.

#### Scenario: HYDRATION-01 Older request completes last
- **WHEN** B1 is admitted, B2 supersedes it, B2 is accepted and B1 completes afterward
- **THEN** B1 changes no state or readiness and cannot replace accepted B2

#### Scenario: HYDRATION-02 Older request completes first
- **WHEN** B1 is admitted, B2 supersedes it and B1 completes before B2
- **THEN** B1 is already stale and cannot publish
- **AND** only B2 may publish if its token remains authoritative and local-intent checks permit it

#### Scenario: HYDRATION-03 Newer request fails
- **WHEN** B2 supersedes B1, B2 fails and B1 later completes
- **THEN** B1 remains stale and cannot replace B2's failure/readiness outcome or change any baseline
- **AND** another attempt requires a new admission token, without a local checkpoint caused by stale rejection

#### Scenario: HYDRATION-04 Checkpoint overlaps hydration
- **WHEN** checkpoint A starts and a newer hydration is admitted while results become available in either order
- **THEN** the actual checkpoint write and baseline settlement finish inside local arbitration before a waiting hydration can publish
- **AND** physical P reports only successful writes, while hydration rechecks latest-request authority after waiting
- **AND** a checkpoint entering after accepted hydration captures current state rather than replaying an older snapshot

#### Scenario: HYDRATION-05 Activation replacement
- **WHEN** an A1 hydration completes after B then A2 has started, even with an equal request revision
- **THEN** its old activation token prevents all publication independently of same-activation ordering

### Requirement: Initialization preserves absent valid and unknown ownership
Concurrent local initialization callers for one activation SHALL share completion. Valid restoration SHALL expose the exact checkpoint and fully reconciled assets. Authoritative absence SHALL be scoped to its account/target. Loading or decoding failure SHALL preserve unknown ownership and block identity-dependent writes/cleanup instead of overwriting it with a fresh session.

#### Scenario: Concurrent callers wait for one complete restoration
- **WHEN** activation and checkpoint requests await initialization
- **THEN** the draft loads once and readiness waits for reconciliation
- **AND** provisional constructor identity does not overwrite restored identity

#### Scenario: Store or decoding failure
- **WHEN** draft loading fails or an unsupported/conflicting row is encountered
- **THEN** no fresh checkpoint or destructive absence cleanup is authorized
- **AND** durable rows/files remain preserved for explicit retry

#### Scenario: Restored and fresh baselines are distinct
- **WHEN** lookup returns a valid checkpoint, authoritative absence or a read failure
- **THEN** a valid restoration sets C = E = P = restoredSnapshot with historical R
- **AND** absence sets C = E = freshSnapshot and P = null, with a stable unpersisted identity and clean local state
- **AND** read failure instead leaves P/ownership unknown and owner-dependent writes/acquisition unavailable

#### Scenario: One target is absent
- **WHEN** target X is authoritatively absent and Y remains stored
- **THEN** X does not adopt Y's assets and Y is not orphaned

#### Scenario: Reconciliation fails before readiness
- **WHEN** full asset restoration fails
- **THEN** initialization settles as unavailable without partial publication or indefinite loading
- **AND** an explicit retry shares a new attempt

### Requirement: Local actions retain activation authority
Local initialization, synchronous field mutation, checkpoint, acquisition, removal and hydration SHALL bind account, session, target and activation generation. Replacement or explicit revocation SHALL suppress late runtime publication into a new context. Already-started durable work SHALL remain with its captured owner. Normal switches SHALL refuse uncheckpointed work or unsettled local mutation without autosaving it.

#### Scenario: Delayed setter retains its original editing context
- **WHEN** a setter callback captures authority when its editing context is established and runs after target/account replacement or revocation, including A1 to B to A2
- **THEN** the setter requires that captured authority and rejects it as stale without looking up replacement authority
- **AND** rejection preserves current/effective/physical/remote state, dirty state and assets without writing a checkpoint

#### Scenario: A to B to A rejects old completion
- **WHEN** activation A1 work settles after B then A2 becomes current
- **THEN** the old completion cannot publish into A2 solely because the target matches

#### Scenario: Account revocation
- **WHEN** a caller revokes A and activates B while local work is pending
- **THEN** A's private runtime state is not exposed to B
- **AND** already-started commits remain recoverable only under A's owner

#### Scenario: Dirty switch is refused
- **WHEN** a normal target switch would abandon current uncheckpointed fields
- **THEN** the local component refuses it without saving or deleting those fields

#### Scenario: Hydration and checkpoint are ordered
- **WHEN** checkpoint completion and authoritative hydration both request the local boundary
- **THEN** their baseline effects have a deterministic order and an earlier checkpoint cannot reset a later accepted hydration

### Requirement: Field persistence never retires recoverable ownership
Replacing a checkpoint or accepting remote baseline data SHALL preserve the durable session owner and every valid asset belonging to it. This delivery SHALL expose no owner-retirement or remote-success-finalization path. Removing the last staged item SHALL retain its owner. Future retirement SHALL require absence of all staged, inbox and in-flight recovery obligations, not merely a superseded field checkpoint.

#### Scenario: Snapshot changes while files remain
- **WHEN** a session with valid staged bytes checkpoints new fields or accepts authoritative baseline data
- **THEN** the same durable owner remains and restart can still restore those bytes

#### Scenario: Last staged asset is removed
- **WHEN** exact-owner local removal deletes the final staged item
- **THEN** the durable draft owner is not implicitly retired

#### Scenario: No remote-success deletion path
- **WHEN** callers use the local foundation API
- **THEN** no field-only success or remote confirmation can invoke owner deletion or a temporary Create/Update finalization workflow

### Requirement: Confirmed identity adoption is atomic locally
A confirmed new-to-persisted identity transition SHALL retain account/local UUID, draft technical identity, latest checkpoint fields, staged order and private files. Lookup and every same-session descriptor target SHALL change atomically. Destination conflicts SHALL preserve both owners without merge or overwrite.

#### Scenario: Create succeeds but adoption is interrupted
- **GIVEN** the original account/new owner has a durable pending Create intent
- **WHEN** remote Create commits and the process dies before adoption commits
- **THEN** reopening retains the original UUID and files, and explicit same-key replay recovers the remote ID

#### Scenario: Death during adoption transaction
- **WHEN** the process interrupts lookup and descriptor rebinding
- **THEN** reopen sees either the complete old identity or complete adopted identity, never mixed ownership or duplicate owner records

#### Scenario: Destination already belongs to another local session
- **WHEN** adoption encounters a different account/remote-target owner
- **THEN** no row or file is deleted/reassigned and local adoption returns a settled unavailable conflict

#### Scenario: Adopted session is reopened through an old new-editor intent
- **WHEN** navigation resumes the exact original account/session UUID
- **THEN** lookup resolves its adopted remote target without allocating a new owner

### Requirement: Unresolved field-write intent survives later local checkpoints
Each Create or Update SHALL durably retain its captured valid input, kind, target, expected field-version token for Update and stable session identity before HTTP. Later checkpoints SHALL preserve the unresolved intent. Confirmed adoption or durable Update baseline settlement SHALL clear only the matching intent. Restored Update intent SHALL require read-back before any explicit original A/V continuation, without ordinary resend; initialization SHALL not replay remotely.

#### Scenario: Local B is incomplete after ambiguous Create A
- **WHEN** checkpoint B replaces editable fields after Create A lost its response
- **THEN** explicit retry can replay original valid A under the same UUID while preserving B as current/local work

#### Scenario: Process dies with server Update still pending
- **GIVEN** unresolved Update A is durable and a later checkpoint contains B
- **WHEN** the process restarts before the server operation settles
- **THEN** read-back compares captured A and normal Save cannot resend A or B while outcome remains unknown
- **AND** old baseline equality, restart or elapsed time cannot prove cancellation

### Requirement: Remote confirmation preserves newer local work
Confirmation SHALL record only the captured remote projection and SHALL not overwrite newer current fields, effective baseline or physical checkpoint fields. Required local metadata failure SHALL preserve disk truth and return partial/local repair rather than claim physical success.

#### Scenario: Update A versus checkpoint B
- **WHEN** B checkpoints before remote confirmation of A
- **THEN** B remains the physical field snapshot and is not declared remotely saved

### Requirement: Save and staging retain owners
Successful remote Save, baseline replacement, association cleanup and last-asset removal SHALL retain the exact durable owner. Already-admitted local commits SHALL remain bound to their captured owner and serialize with adoption and checkpointing. No owner-retirement obligation registry SHALL be introduced.

#### Scenario: Staged commit overlaps Update completion
- **WHEN** a local acquisition commits before or after remote Update confirmation
- **THEN** its parent remains durable and valid staged bytes restore on reopen

#### Scenario: Revocation or failed cleanup
- **WHEN** authorization changes during a local commit or file cleanup fails after descriptor deletion
- **THEN** committed work stays private to its original owner and failed cleanup cannot authorize owner deletion or media resurrection

### Requirement: Exact field-intent settlement preserves local work
A proven first-attempt refusal, definitive rejection or observed field-version fence SHALL settle only the matching intent under exact account, session, activation, attempt and kind. Preserve newest C/E/P, historical remote evidence, staging receipts and files, and navigation. Settlement grants no remote success or mutation authority. An empty intent is an idempotent local no-op. A mismatched intent or obsolete activation SHALL fail closed.

#### Scenario: Rejected A with newer checkpoint B
- **GIVEN** the current live Save first captured A and a typed response proves its only dispatch did not write
- **WHEN** A is durably settled after B checkpoints
- **THEN** B and all retained local assets remain unchanged, and reopen does not restore A’s intent
- **AND** an Update requires compatible fresh remote authority before another field mutation

#### Scenario: First Update is refused before endpoint invocation
- **GIVEN** this live Save is the first caller to capture the matching Update intent
- **WHEN** the repository proves it refused the request before endpoint invocation and the exact settlement owner remains current
- **THEN** local settlement may remove the intent with no remote success or version-conflict claim
- **AND** a later explicit Save uses current field intent after fresh compatible remote evidence

#### Scenario: Settlement persistence fails
- **WHEN** removing the matching rejected intent fails locally
- **THEN** the durable intent remains and normal remote Save is not admitted
- **AND** an explicit request-bound local-only settlement retry is available while its proof survives

#### Scenario: A later rejection does not settle an earlier ambiguous request
- **GIVEN** an intent was restored or retried and an earlier request might still have committed
- **WHEN** the current HTTP request is rejected before dispatch or by its conditional predicate
- **THEN** that response alone SHALL NOT declare the entire intent unapplied
- **AND** Update uses observed projection/version recovery; Create retains the original server UUID

### Requirement: Explicit corrected Create retains uncertain server identity
After a verified pre-dispatch rejection of a restored/ambiguous Create, an authorized, explicitly admitted Save of corrected valid fields SHALL replace the captured Create request with a new local attempt identity under the original session UUID. It SHALL preserve newer C/P, staged work and prior-outcome uncertainty. Replay SHALL adopt the authoritative existing/created record and stop on differing or moderated fields without overwriting it.

#### Scenario: Earlier Create A may have committed while corrected B is submitted
- **WHEN** the user explicitly saves valid B after the current request for A was rejected before dispatch
- **THEN** the request still uses A’s original client submission UUID
- **AND** an earlier committed A is discovered rather than duplicated, while B remains local and later phases stop on conflict
- **AND** replacement requires exact account/session/activation authority and successful local persistence; failure SHALL NOT claim success or authorize an unsafe remote request

### Requirement: Explicit reconciliation preserves baseline distinctions
Explicit choices SHALL use the qualified current observation. Accept SHALL establish its accepted fields and comparison evidence under Explicit Accept confirms a durable local checkpoint. Keep Local SHALL leave C, E and P unchanged and set R to the qualified observation without persistence. Neither choice SHALL retire an owner or confirm remote Save.

#### Scenario: Accept remote while a different local checkpoint exists
- **GIVEN** current C, effective E and physical checkpoint P preserve local work
- **WHEN** an authorized explicit choice durably accepts remote B
- **THEN** P and E represent B and its qualified comparison baseline. A still-current context updates R and applies B to C only if no newer local field edits supersede it
- **AND** staged identities, receipts, bytes, navigation metadata and owner remain unchanged

#### Scenario: Keep checkpoint-clean but remotely unconfirmed local fields
- **GIVEN** C equals E and physical local L but differs from observed pending remote B
- **WHEN** an authorized explicit choice preserves local fields
- **THEN** C, E and P remain L while remote baseline becomes B
- **AND** local field dirtiness remains false but remote field confirmation remains outstanding

#### Scenario: Keep uncheckpointed incomplete local fields
- **GIVEN** C contains invalid raw coordinate text, unresolved event dates or incomplete fields and C differs from E
- **WHEN** the user explicitly preserves C against compatible pending observation B
- **THEN** C and its dirtiness remain exact and the later Save still requires ordinary validation
- **AND** no normalization, implicit checkpoint or synthetic remote field confirmation occurs

### Requirement: Reconciliation requires exact serialized local authority
The local reconciliation boundary SHALL validate captured account/session/target/activation, latest observation and local field revision within existing local ordering. Pending field intent or settlement and conflicting work SHALL block reconciliation. Failed choices and choices obsolete before entry SHALL leave existing state and persistence intact. Entered Accept writes SHALL settle under original durable ownership, with runtime publication limited to the original live matching activation.

#### Scenario: An unresolved field intent exists
- **WHEN** a field choice attempts to use another token while an original intent remains durable
- **THEN** it is refused and the original intent plus all local snapshots and receipts remain unchanged

#### Scenario: Local edit arrives before queued choice publication
- **WHEN** a captured choice waits behind checkpoint work and C changes before that choice enters its local phase
- **THEN** the choice is obsolete and cannot replace the newer fields or reset the successful physical checkpoint

#### Scenario: Revocation during an already-started durable write
- **WHEN** a checkpoint starts for A and authorization changes before it completes
- **THEN** it can commit only to A's captured owner and cannot authorize or publish a recovery choice into B or A2
- **AND** its physical settlement does not release another operation's reservation

### Requirement: Discard cannot overwrite superseding field intent
Discard SHALL validate captured account/session/target/activation and the reviewed field/baseline revision within existing local arbitration. Stale authority, unsettled conflicting local work or a superseded revision SHALL return refusal without field effects. Expected failure SHALL preserve all local work; unexpected failures SHALL retain existing reporting behavior.

#### Scenario: Edit or checkpoint supersedes reviewed discard
- **WHEN** a field edit, checkpoint or baseline reconciliation changes the reviewed state before queued discard can act
- **THEN** discard is refused without replacing newer current/effective fields or changing physical evidence
- **AND** removal remains unauthorized until a fresh decision

#### Scenario: Account or activation changes while waiting
- **WHEN** A1 discard waits behind local work and A1 is revoked or replaced by B then A2
- **THEN** A1 changes no A2 fields, errors, route effects or persistence even when identifiers match

#### Scenario: Discard refusal leaves work available
- **WHEN** discard cannot establish current authority or safely enter local arbitration
- **THEN** it returns failure and leaves C/E/P/R, staged work and write intent intact
- **AND** the current editor remains usable for retry or cancellation

### Requirement: Explicit local selections and resume identities agree

A local selection SHALL bind only a current account-owned session compatible with the selected target. Explicit checkpoint reopening SHALL resolve the exact session. Navigation recovery SHALL additionally validate the selected exact request under `editor-picker-restoration`. Both SHALL respect the compatible adopted target. An obsolete or mismatched activation SHALL install no state, preserve durable recovery evidence and leave later authorized retry available.

#### Scenario: Target and session disagree
- **WHEN** an explicit remote target names an incompatible same-account session or lookup cannot establish the exact owner
- **THEN** activation fails without installing a substitute or altering retained work

#### Scenario: Adopted session is recovered
- **WHEN** the authorized Dashboard selects recovery for an already adopted session
- **THEN** the exact session, adopted target and committed staged data open without another Create

#### Scenario: Pending activation loses its originating owner
- **WHEN** a pending lookup or initialization completes after originating owner retirement, even with continuous authority
- **THEN** it installs or publishes no provisional context as ready state, including when the successor selects nothing
- **AND** same-target retry can reuse valid completed state but cannot inherit obsolete pending success. A still-current caller joined to an initialization that stops solely because its source retired may initialize under its own qualification in the serialized lane
- **AND** safe physical settlement and existing durable recovery evidence remain with their original owners

### Requirement: Auth retirement checkpoints only stable editing contexts

On logout, observed loss of qualifying Admin authority or observed Auth session or account replacement, the application owner SHALL synchronously qualify and admit at most one best-effort local checkpoint before retiring the exact installed editing context. Only an initialized, coherently installed dirty context with known ownership and durability and no pending work is eligible. An open voluntary-exit decision alone SHALL NOT prevent admission.

#### Scenario: Eligibility uses existing stability evidence
- **WHEN** qualifying Auth withdrawal retires an editing context
- **THEN** admission requires exact ownership with known durability or qualified known absence and C differing from E
- **AND** admission requires no pending checkpoint request, queued or entered lane work, pending hydration, admitted, running or settling Editor operation, pending detail load or pending native picker request

#### Scenario: Stable dirty context retires
- **WHEN** qualifying Auth withdrawal retires a stable dirty context
- **THEN** the owner captures the ordinary checkpoint inputs, including the exact owner and qualified comparison baseline R, and reserves the idle serialized Draft Session lane in the same synchronous turn before clearing the context
- **AND** private access and obsolete effect authority end immediately, without awaiting consent or persistence. Repeated retirement observations cannot admit another checkpoint
- **AND** the reserved work uses ordinary local checkpoint semantics without remote work, a preservation-specific row reread or reconciliation with other settlements

#### Scenario: Editing context fails a stability condition
- **WHEN** any admission condition fails, including a clean or provisional context or a reservation for detail read, preview, candidate lookup, mutation or Accept
- **THEN** no emergency checkpoint is admitted, private access is withdrawn immediately and uncheckpointed fields may be lost
- **AND** previously entered work retains its original settlement contract and ordinary unentered work remains subject to revocation

#### Scenario: Disposal after admission or during an entered write
- **WHEN** the application Editor ViewModel or Draft Session is disposed
- **THEN** disposal invalidates runtime access without admitting preservation
- **AND** a checkpoint already reserved on Auth withdrawal may enter while original ownership and required resources remain valid. Previously entered writes retain original-owner settlement

#### Scenario: First physical checkpoint and exact ownership
- **WHEN** a checkpoint uses the reserved lane under the exact original account, stable session and target
- **THEN** ordinary durable-owner protection applies and qualified known absence may create the first checkpoint
- **AND** the known durable state and lane ordering prevent intervening replacement or removal and the checkpoint cannot overwrite another session, duplicate an owner or resurrect a removed row

#### Scenario: Ordinary edit returns to physical fields after hydration
- **GIVEN** P records fields A and comparison baseline A, clean hydration establishes C = E = R = B, and the user deliberately edits C back to A
- **WHEN** the stable context retires and the checkpoint succeeds
- **THEN** it records A with qualified R = B because equivalent fields alone do not prove an equivalent checkpoint
- **AND** reopening recognizes the intentional local work, and incompatible hydration cannot overwrite it

#### Scenario: Reopening successfully preserved fields
- **WHEN** preservation succeeds and the original account later opens that session
- **THEN** the preserved fields restore as a local physical checkpoint and effective baseline for later Discard
- **AND** no remote Save, upload, association or moderation starts, and another account cannot access the work or its staged data through the application

#### Scenario: Preservation fails
- **WHEN** the checkpoint fails, storage is unavailable or closed, or the app ends before commit
- **THEN** the last committed checkpoint remains authoritative and unpersisted fields may be lost
- **AND** detected failures follow bounded privacy-safe diagnostics, without delaying access withdrawal or publishing into a retired or successor presentation

### Requirement: Authoritative session reopen follows local persistence ordering

Admin draft-row writes and authoritative session resolution SHALL share the existing serialized Draft Session boundary. Authoritative reopening SHALL observe previously admitted local work in that order. Dashboard discovery is a read-only offer and does not resolve activation authority.

#### Scenario: Exact recovery waits for earlier settlement
- **WHEN** an exact-session activation or selected navigation recovery follows queued preservation, Accept or Create adoption
- **THEN** activation validates and initializes from the ordered durable evidence for the original account, stable session and compatible target
- **AND** a selected navigation recovery validates its exact nonce once at the authoritative boundary, without a second selection read or nested wait on that lane

### Requirement: Explicit Accept confirms a durable local checkpoint

Explicit Accept SHALL checkpoint the selected fields and their qualified remote comparison baseline in the existing serialized boundary. Success requires matching physical persistence or authoritative proof of equivalent durable representation. Keep Local and ordinary safe hydration SHALL leave the physical checkpoint unchanged.

#### Scenario: Exact accepted snapshot becomes durable
- **WHEN** an eligible Accept enters with its exact qualified owner and no unresolved intent or settlement barrier
- **THEN** success represents its selected fields and comparison baseline together under that owner, creating its first checkpoint only on qualified absence and without rewriting an already equivalent checkpoint
- **AND** staged files, applicable receipts and navigation metadata remain correct. No remote mutation or automatic replay occurs
- **AND** the persisted fields establish P and E. Same-session reopen and restart restore the committed fields and comparison baseline, with fresh authority required for remote work
- **AND** later ordinary replacement is subject to existing dirty-work and settlement barriers

#### Scenario: Newer fields arrive after write entry
- **WHEN** the captured acceptance writes B and newer typing occurs after write entry
- **THEN** the committed checkpoint and effective baseline represent B and its qualified comparison baseline, while newer fields remain current, without being overwritten or reported as durably accepted
- **AND** settlement does not replace superseding observation eligibility or release another operation's reservation

#### Scenario: Obsolete or repeated choice
- **WHEN** a queued choice loses qualification through a newer edit, superseding observation, conflicting operation or source or activation retirement
- **THEN** it starts no write and changes no accepted fields or evidence
- **AND** callbacks repeated for an in-flight or consumed choice cannot start a second write

#### Scenario: Entered acceptance fails
- **WHEN** an Accept write fails
- **THEN** the previous checkpoint and legitimate current fields and evidence remain intact, and no selected fields or baseline are published as successfully accepted
- **AND** the originating current Editor receives one terminal error and offers explicit retry under current choice qualification. Retired presentations receive no feedback

#### Scenario: Retirement after Accept enters persistence
- **WHEN** presentation or authority retires after Accept enters physical persistence
- **THEN** the write may settle only for its originally captured durable owner, without rolling back a committed checkpoint or reviving presentation or operation authority
- **AND** an original-account reopen observes the ordered physical truth and no successor inherits callback effects

#### Scenario: Explicit checkpoint after Keep Local
- **GIVEN** current L is retained against observed remote B without persistence
- **WHEN** a separate explicit checkpoint succeeds and the real store reopens
- **THEN** exact L restores with recorded remote B and the same owner, receipts and files
- **AND** B remains comparison evidence requiring a fresh read before remote authority

#### Scenario: Ordinary clean hydration advances the effective baseline
- **GIVEN** clean checkpoint A has no unconfirmed remote edits
- **WHEN** ordinary authorized hydration establishes C = E = B and R = B while P remains A
- **THEN** ordinary replacement remains permitted after existing barriers settle

### Requirement: Field discard restores the current effective baseline
Explicit local discard SHALL restore current editable fields C to the effective field baseline E under exact activation authority. It SHALL NOT load or overwrite physical checkpoint P, change accepted remote baseline R, delete an owner, or change staged descriptors, bytes, receipts, navigation metadata, or unresolved write intent. It SHALL NOT perform persistence or remote work.

#### Scenario: Hydration makes effective fields newer than disk
- **GIVEN** physical P=A and accepted hydration establishes C=E=B without writing disk
- **WHEN** the user edits C and explicitly discards those uncheckpointed edits
- **THEN** current fields become B, E stays B, physical P stays A and R stays unchanged
- **AND** no disk write occurs and A is not incorrectly restored as the effective baseline

#### Scenario: Reopen restores the saved local copy as effective baseline
- **GIVEN** durable Accept or emergency preservation saved B and the original session reopened
- **WHEN** an authorized field discard follows newer local typing
- **THEN** current fields return to B and the checkpoint and its recorded evidence stay intact

#### Scenario: Remotely unsaved checkpoint and staged receipts are retained
- **GIVEN** E contains checkpointed remotely unconfirmed work, durable staged assets with upload receipts and an unresolved field-write intent
- **WHEN** newer local fields are discarded
- **THEN** only current fields return to E, with exact incomplete input preserved
- **AND** P including its recorded metadata, R, intent identity/input/token, staged order, receipts, files and owner remain unchanged
