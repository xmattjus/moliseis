# Admin Draft Persistence Delta

## ADDED Requirements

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
- **AND** same-target retry can reuse valid completed state but cannot inherit obsolete pending success
- **AND** safe physical settlement and existing durable recovery evidence remain with their original owners

### Requirement: Observed Auth retirement attempts a qualified local checkpoint

When logout, observed loss of qualifying Admin authority or observed Auth session or account replacement retires an installed editing context, the application owner SHALL attempt one best-effort checkpoint for eligible fields with known ownership and durability. It SHALL withdraw private access immediately. Application-owner disposal and presentation-only departure under continuous authority SHALL start no preservation.

#### Scenario: Auth withdrawal captures eligible work once
- **WHEN** qualifying Auth withdrawal retires the installed context
- **THEN** the retirement captures the original account, stable editing session, target, eligible current fields, known durability, applicable accepted comparison baseline and last known physical checkpoint and durable evidence
- **AND** withdrawal waits for neither consent nor storage. The retired context retains no private access, ordinary admission or publication authority
- **AND** repeated observations of that retirement start no additional preservation
- **AND** fields changed relative to E qualify, as does newer typing that returns to the previous E while an entered checkpoint would otherwise replace that work on reopen. Clean hydration alone does not qualify

#### Scenario: Disposal after admission or during an entered write
- **WHEN** the application Editor ViewModel or Draft Session is disposed
- **THEN** it invalidates runtime access and settles cleanup safely without admitting preservation
- **AND** preservation previously admitted during qualifying Auth withdrawal may still enter if its ownership and resources remain valid. Previously entered writes retain original-owner settlement
- **AND** obsolete ordinary phases that have yet to enter are refused. No retired work publishes into a presentation or starts privileged work

#### Scenario: Ordered preservation uses the latest durable evidence
- **WHEN** preservation reaches the existing serialized Draft Session boundary after intervening local commits
- **THEN** it resolves the latest physical record for the original account and stable session and qualifies owner, target and field semantics
- **AND** it uses the latest applicable navigation nonce, staged descriptors, receipts and field-intent settlement, without copying a captured row or restoring a settled intent
- **AND** understood checkpoint settlement and compatible Create adoption may be followed only when stable ownership and field semantics are established. Adoption retains the existing adopted row and creates no record at the old target
- **AND** a provably newer incompatible checkpoint, newer confirmed baseline or intent settlement is never regressed. Insufficient evidence to qualify the captured fields against the ordered record leaves the record intact

#### Scenario: First physical checkpoint or unavailable owner
- **WHEN** the installed exact owner had known absence and preservation confirms it can create the first checkpoint without conflicting with another owner or resurrecting a removed one
- **THEN** preservation may create one checkpoint under the original identity
- **AND** a failed lookup, missing previously durable owner, incompatible target owner, ambiguous identity or unknown durability cannot authorize creation or replacement

#### Scenario: Ordinary edit returns to physical fields after hydration
- **GIVEN** P records fields A and remote baseline A, clean hydration establishes C = E = B and R = B, and the user deliberately edits C back to A
- **WHEN** Auth retirement preserves the edit against an unchanged or compatible physical record
- **THEN** it represents A with qualified R = B, even though A equals the old physical fields and B differs from the old recorded baseline
- **AND** reopening recognizes the intentional local work, and incompatible hydration cannot overwrite it

#### Scenario: Reopening successfully preserved fields
- **WHEN** emergency preservation commits and the original account later opens that session
- **THEN** the preserved fields restore as a local physical checkpoint and effective baseline for later Discard
- **AND** no remote Save, upload, association or moderation starts, and another account cannot access the work or its staged data through the application

#### Scenario: Preservation refuses or fails
- **WHEN** compatibility cannot be established, lookup or persistence fails, storage is unavailable or closed, or the app ends before commit
- **THEN** the last committed checkpoint remains authoritative and unpersisted fields may be lost, without a successful preservation claim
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
- **AND** a still-current Editor offers explicit retry under current choice qualification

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

## MODIFIED Requirements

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

## REMOVED Requirements

### Requirement: Reconciliation durability follows ordinary checkpoint semantics

**Reason**: Durable Accept replaces the runtime-only acceptance and later checkpoint contract.
**Migration**: Apply Explicit Accept confirms a durable local checkpoint.

### Requirement: Field discard restores only the effective baseline

**Reason**: Discard restores the ordinary effective baseline after reopening successfully saved local fields.
**Migration**: Apply Field discard restores the current effective baseline.

### Requirement: Explicit remote routes and resume identities agree
**Reason**: Editor activation no longer accepts global route hints.

**Migration**: Use the account-qualified local target and session contract above; old addresses have no migration.
