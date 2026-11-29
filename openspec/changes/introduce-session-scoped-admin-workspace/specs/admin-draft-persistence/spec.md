# Admin Draft Persistence Delta

## ADDED Requirements

### Requirement: Explicit local selections and resume identities agree

A local selection SHALL bind only a current account-owned session compatible with the selected target. Explicit recovery SHALL resolve the exact durable session and adopted target. An obsolete or mismatched activation SHALL install no state, preserve durable obligations and leave later authorized retry available.

#### Scenario: Target and session disagree
- **WHEN** an explicit remote target names an incompatible same-account session or lookup cannot establish the exact owner
- **THEN** activation fails without installing a substitute or altering retained work

#### Scenario: Adopted session is recovered
- **WHEN** the authorized Dashboard selects recovery for an already adopted session
- **THEN** the exact session, adopted target and committed staged data open without another Create

#### Scenario: Pending activation loses its originating owner
- **WHEN** a pending lookup or initialization completes after originating owner retirement, even with continuous authority
- **THEN** it installs or publishes no ready state, including when the successor selects nothing
- **AND** same-target retry can reuse valid completed state but cannot inherit obsolete pending success
- **AND** safe physical settlement and existing durable obligations remain with their original owners

## MODIFIED Requirements

### Requirement: Reconciliation durability follows ordinary checkpoint semantics
Runtime reconciliation SHALL not rewrite P. Explicit Accept whose chosen fields/R are not physically represented SHALL establish an activation-owned checkpoint obligation that refuses ordinary target replacement. Only matching successful checkpoint proof SHALL release it. Ordinary hydration SHALL establish no obligation. Explicit checkpoints SHALL retain existing capture/ownership guarantees; restart SHALL restore P and require fresh authority.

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
- **AND** process restart restores physical truth without reconstructing the runtime obligation or claiming B survived

## REMOVED Requirements

### Requirement: Explicit remote routes and resume identities agree
**Reason**: Editor activation no longer accepts global route hints.

**Migration**: Use the account-qualified local target and session contract above; old addresses have no migration.
