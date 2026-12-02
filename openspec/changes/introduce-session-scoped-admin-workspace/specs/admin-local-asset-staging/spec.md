# Admin Local Asset Staging Delta

## MODIFIED Requirements

### Requirement: Local lifecycle commits preserve retained owners
Checkpoint, staged commit, removal, local activation and baseline publication SHALL use one feature-local ordering boundary. It SHALL not hold remote or external-picker interactions. Revocation SHALL stop new owner-dependent work/publication, while already-started commits retain their original owner. Field snapshot success SHALL never clear staged ownership.

#### Scenario: Checkpoint and acquisition overlap
- **WHEN** checkpoint A and acquisition for the same owner request local ordering
- **THEN** a deterministic order preserves the owner and every committed descriptor

#### Scenario: Revocation during commit
- **WHEN** authority changes after a repository commit starts
- **THEN** the commit can finish under its captured durable owner but cannot publish into the replacement context

#### Scenario: Restart after field update and staging
- **WHEN** a field snapshot changes before or after a staged commit and the component restarts
- **THEN** the session and its valid staged file restore together regardless of field checkpoint timing

#### Scenario: An Auth retirement checkpoint already owns the lane
- **WHEN** the owner reserves a stable-context checkpoint during Auth retirement under `admin-draft-persistence`
- **THEN** that checkpoint alone may enter after revocation while its original ownership and required resources remain valid
- **AND** no new work is admitted and the reserved checkpoint grants no runtime publication or staged-asset ownership change


## ADDED Requirements

### Requirement: Staged reconciliation failure permits exact draft recovery
A current Editor whose installed durable draft loses readiness after staged intake SHALL offer an explicit local Retry when no reconciliation is running.

#### Scenario: Retry reconciles persisted descriptors
- **WHEN** the originating Editor retries under its exact account, owner, target and applicable navigation request
- **THEN** it reconciles existing staged descriptors without creating another draft, selecting the photo again or starting remote work
- **AND** failure leaves Retry available. Retirement suppresses publication and leaves committed work with its original owner
