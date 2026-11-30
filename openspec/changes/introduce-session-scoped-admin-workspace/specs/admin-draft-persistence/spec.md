# Admin Draft Persistence Delta

## ADDED Requirements

### Requirement: Explicit local selections and resume identities agree

A local selection SHALL bind only a current account-owned session compatible with the selected target. Explicit checkpoint reopening SHALL resolve the exact session. Navigation recovery SHALL additionally validate the selected exact request under `editor-picker-restoration`. Both SHALL respect the compatible adopted target. An obsolete or mismatched activation SHALL install no state, preserve durable obligations and leave later authorized retry available.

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
- **AND** safe physical settlement and existing durable obligations remain with their original owners

### Requirement: Mandatory editing-context retirement attempts local preservation

The application owner SHALL attempt a best-effort local checkpoint when forced editing-context retirement leaves recoverable field changes or an explicit recovery-checkpoint obligation and exact ownership and durability are known. Withdrawal of private access and obsolete effects SHALL be immediate. Presentation-only retirement under continuing authority SHALL retain its existing rules.

#### Scenario: Mandatory editing-context retirement
- **WHEN** logout, observed authority loss, or application editing-owner disposal forces retirement of an installed editing context
- **THEN** the responsible application owner captures the eligible fields, applicable accepted remote comparison baseline and exact owner evidence, and qualifies and admits preservation before destroying that evidence
- **AND** access, ordinary admission and obsolete effects are withdrawn immediately, independently of resource availability and physical settlement
- **AND** the separately admitted preservation may enter its ordered local phase after retirement only while its ownership and required resources remain valid. Obsolete callbacks and ordinary work queued before entry gain no authority
- **AND** changed fields relative to E, or newer typing that an entered checkpoint would otherwise replace on reopen, qualify for preservation. Ordinary clean hydration, voluntary exit, Discard and presentation-only removal under the same authority do not trigger this checkpoint

#### Scenario: Retirement paths converge
- **WHEN** Auth withdrawal, Editor disposal or Draft Session disposal converge or repeat for the same installed context
- **THEN** eligible preservation is admitted once for that retirement. Repeated paths cannot admit it again, including while it waits behind already-entered persistence or after it settles
- **AND** no disposed owner publishes or starts another phase on its own behalf, and retirement authorizes no new privileged operation

#### Scenario: Latest durable state governs preservation
- **WHEN** preservation follows an already-entered write, Update settlement, Create adoption or navigation change
- **THEN** it qualifies against the latest durable record by original account and stable session and keeps existing field intent, navigation nonce, receipts, staged files and newer confirmed remote baseline information
- **AND** preservation retains the captured qualified comparison baseline when compatible with the ordered durable record. A superseding confirmed baseline takes precedence. If ordering or compatibility cannot be established, the attempt must leave affected durable evidence intact
- **AND** adoption retains one record under its adopted target. Preservation cannot revive a settled intent or create a record at the old target
- **AND** the durable write is ordered with legitimate settlement and any successor opening of the same durable session observes the ordered physical truth without accepting retired UI effects

#### Scenario: First physical checkpoint or unavailable owner
- **WHEN** the installed exact owner had known absence and preservation confirms it can create the first checkpoint without conflicting with another owner or resurrecting a removed one
- **THEN** preservation may create one checkpoint under the original identity
- **AND** a failed lookup, missing previously durable owner, incompatible target owner, ambiguous identity or unknown durability cannot authorize creation or replacement

#### Scenario: Ordinary edit returns to physical fields after hydration
- **GIVEN** P records fields A and remote baseline A, clean hydration establishes C = E = B and R = B without an acceptance obligation, and the user deliberately edits C back to A
- **WHEN** mandatory retirement preserves the edit and the original session reopens
- **THEN** A is durably represented as local work with the applicable comparison baseline B, even though C equalled the old physical fields
- **AND** subsequent incompatible hydration cannot silently overwrite the intentional local work

#### Scenario: Newer settlement supersedes the captured baseline
- **WHEN** ordered settlement establishes a newer confirmed baseline before preservation
- **THEN** preservation retains that durable truth and may checkpoint fields only when doing so preserves their local-edit semantics under the newer baseline and respects existing owner and settlement evidence
- **AND** a field-only merge cannot establish remote confirmation or prove an explicit acceptance durable

#### Scenario: Accepted remote work still needs a checkpoint
- **WHEN** a qualifying outstanding acceptance obligation exists, including when C equals E
- **THEN** preservation attempts to represent the captured fields and the applicable accepted R as a matching physical checkpoint
- **AND** if later durable truth or unresolved durable settlement conflicts with that R, preservation retains the newer evidence and may preserve the fields as local work where ownership, checkpoint ordering and local-edit semantics still qualify
- **AND** fields alone do not prove the acceptance was persisted, and reopening does not reconstruct the unrepresented runtime decision or grant authority from historical R

#### Scenario: Reopening successfully preserved fields
- **WHEN** emergency preservation commits and the original account later opens that session
- **THEN** the preserved fields restore as a local physical checkpoint and effective baseline for later Discard
- **AND** no remote Save, upload, association or moderation starts, and another account cannot access the work or its staged data through the application

#### Scenario: Preservation fails or the process ends first
- **WHEN** preservation fails, its required storage is unavailable or closed, or the app ends before commit
- **THEN** the prior committed checkpoint remains authoritative, and unpersisted fields are not claimed to be durable
- **AND** a failure follows privacy-safe diagnostics, without delaying access withdrawal or publishing into a retired or successor presentation

## MODIFIED Requirements

### Requirement: Reconciliation durability follows ordinary checkpoint semantics
Runtime reconciliation SHALL leave P unchanged. Explicit Accept without physical proof of its fields and R SHALL create an activation-owned checkpoint obligation that refuses ordinary target replacement until matching checkpoint proof. Clean hydration SHALL create no obligation. Explicit checkpoints SHALL retain existing capture and ownership guarantees. Restart SHALL restore physical P and require fresh authority.

#### Scenario: Restart before persisting accepted remote fields
- **GIVEN** P stores local A with its original remote baseline and the user accepts remote B without checkpointing
- **WHEN** the real store reopens
- **THEN** A and its recorded baseline restore, not B, and no runtime acceptance or token authority is invented

#### Scenario: Explicit checkpoint after local preservation
- **GIVEN** current L is retained against observed remote B
- **WHEN** an explicit checkpoint succeeds and the real store reopens
- **THEN** exact L restores with recorded remote B and the same owner/receipts/files
- **AND** B remains historical evidence requiring a fresh read before remote authority

#### Scenario: Checkpoint fails after remote acceptance
- **WHEN** explicit persistence of accepted B fails
- **THEN** physical P and its metadata remain unchanged, B is not described as durable and explicit retry remains available
- **AND** checkpoint failure never triggers remote Save or cleanup

#### Scenario: Typing during explicit post-choice checkpoint
- **WHEN** chosen current A is checkpointed while typing creates B
- **THEN** successful physical/effective checkpoint is captured A with its captured remote baseline, current B remains uncheckpointed and no newer field intent or receipt is erased

#### Scenario: F1 Accepted remote state blocks ordinary target replacement
- **GIVEN** physical P=A and an authorized explicit Accept establishes C=E=B, R=B without persisting B
- **WHEN** another target or session activation is requested after other operations settle
- **THEN** replacement is refused and the exact active owner, C/E/P/R and acceptance obligation remain intact despite C=E
- **AND** same-session rebinding retains the obligation without a write or changed dirty-state definition

#### Scenario: F1 Successful explicit checkpoint makes accepted B resumable
- **GIVEN** an outstanding acceptance obligation for C=E=B, R=B over P=A
- **WHEN** an explicit checkpoint captures its revision and B/R, succeeds under the same activation, and no other admission barrier remains
- **THEN** P/E become captured B with recorded R=B and the matching obligation clears
- **AND** ordinary switch is permitted and real-store reopen restores B, not A
- **AND** the checkpoint phase of explicitly requested Save may satisfy the same proof without another write or unnecessary field Update

#### Scenario: F1 Failed checkpoint retains old durable data and refusal
- **GIVEN** accepted B has an outstanding checkpoint obligation over durable A
- **WHEN** its explicit checkpoint fails
- **THEN** P remains A with its recorded metadata, C=E=B and R=B remain available, and the obligation still refuses target replacement
- **AND** retry never reports B physically saved or starts automatic remote work

#### Scenario: F1 Ordinary clean hydration has no acceptance obligation
- **GIVEN** clean checkpoint A has no unconfirmed remote edits and no explicit-acceptance obligation
- **WHEN** ordinary authorized hydration establishes C=E=B and R=B while P=A
- **THEN** no new switch restriction exists solely because C differs from disk and ordinary replacement remains permitted after existing barriers settle

#### Scenario: F1 Later reconciliation protects its own obligation revision
- **GIVEN** a checkpoint captured acceptance revision one before a later authorized reconciliation
- **WHEN** another Accept establishes revision two or Keep changes R while retaining and advancing the outstanding obligation
- **THEN** completion or callback from revision one cannot clear revision two, even if field values happen to match
- **AND** stale or failed reconciliation changes no obligation; Keep with no prior obligation creates none
- **AND** a new current Accept already represented by actual P needs no obligation

#### Scenario: F1 Reads and typing cannot erase an outstanding acceptance
- **WHEN** hydration, a read error, typing or remote-intent metadata settlement occurs while explicit acceptance awaits checkpoint
- **THEN** none clears the obligation, and hydration cannot silently replace its accepted C/E/R
- **AND** a matching checkpoint that captures later current fields can satisfy its obligation, while typing after capture remains protected by existing C versus E dirtiness

#### Scenario: F1 Revocation remains stronger than transition refusal
- **GIVEN** A owns accepted but uncheckpointed B over physical A-data
- **WHEN** account authority is revoked or the application owner is disposed
- **THEN** access to runtime state and obligations is revoked immediately, and obsolete callbacks cannot delay private presentation retirement or initiate checkpointing
- **AND** original durable data remains private to A; an already-started checkpoint may finish only for its captured owner without releasing a replacement activation's obligation
- **AND** the application owner independently attempts qualified emergency preservation. If it does not physically represent B and the matching accepted R, the acceptance is not claimed durable
- **AND** process restart restores physical truth without reconstructing the runtime obligation

## REMOVED Requirements

### Requirement: Explicit remote routes and resume identities agree
**Reason**: Editor activation no longer accepts global route hints.

**Migration**: Use the account-qualified local target and session contract above; old addresses have no migration.
