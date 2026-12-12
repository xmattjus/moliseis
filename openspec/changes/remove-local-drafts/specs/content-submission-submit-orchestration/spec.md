## REMOVED Requirements

### Requirement: Durable submission attempt
**Reason**: A submission attempt no longer starts from a durable checkpoint and local finalization no longer clears persisted state, so it cannot fail and needs no retry.
**Migration**: Attempt capture and in-memory reset after success are defined in `editor-session-state`; captured remote work keeps the rules of `Remote work uses captured state`.

### Requirement: Submission attempt owns its session
**Reason**: A submission attempt no longer starts from a durable checkpoint and local finalization no longer clears persisted state, so it cannot fail and needs no retry.
**Migration**: Attempt capture and in-memory reset after success are defined in `editor-session-state`; captured remote work keeps the rules of `Remote work uses captured state`.

### Requirement: Finalization-only retry after success
**Reason**: A submission attempt no longer starts from a durable checkpoint and local finalization no longer clears persisted state, so it cannot fail and needs no retry.
**Migration**: Attempt capture and in-memory reset after success are defined in `editor-session-state`; captured remote work keeps the rules of `Remote work uses captured state`.

### Requirement: Immediate retry availability is derived from authoritative submission state
**Reason**: The old requirement includes durable finalization and a local-only retry that are removed.
**Migration**: The open form ends an acknowledged attempt with an in-memory reset. Progress observes the live attempt without owning form changes or offering an immediate retry, as defined in `editor-session-state`.

### Requirement: Retry and recovery preserve submission lifecycle invariants
**Reason**: The old requirement includes durable finalization and a local-only retry that are removed.
**Migration**: The open form ends an acknowledged attempt with an in-memory reset. Progress observes the live attempt without owning form changes or offering an immediate retry, as defined in `editor-session-state`.

## MODIFIED Requirements

### Requirement: Remote work uses captured state
At admission, capture immutable fields and the form identity, and reserve the image-list position in the existing arbitration. Include successful image mutations registered earlier and exclude later ones. Remote work SHALL use only the captured fields, binding and ordered images. Upload one image at a time in order; an upload error SHALL stop before final submit. Failure SHALL preserve the live form and perform no Cloudinary rollback.

#### Scenario: Draft changes while checkpoint is pending
- **WHEN** the form has A when submit is admitted, then changes to B before its image snapshot settles
- **THEN** remote work uses A and its captured identity. On failure B remains available in the live form without a checkpoint

#### Scenario: Earlier and later image intake straddle admission
- **WHEN** intake of X is registered before submit admission but finishes after it, and intake of Y is registered after admission
- **THEN** this attempt includes X if accepted and excludes Y. Rejected candidates do not enter the captured list

#### Scenario: Draft changes during Cloudinary upload
- **WHEN** an upload is pending and the live form is edited
- **THEN** the final request still uses the fields captured at admission

#### Scenario: Asset membership changes during remote work
- **WHEN** the live image list changes after the membership snapshot is sealed
- **THEN** the attempt keeps its captured list and order, and reports the normal upload error if a captured source becomes unavailable

#### Scenario: First asset failure stops final submission
- **WHEN** an upload fails
- **THEN** the attempt reports the error, sends no final request and preserves the live images and identity

#### Scenario: Final request failure preserves retryable session
- **WHEN** uploads succeed but the final request fails
- **THEN** the form keeps its live fields, images, bound account and key. Progress offers return without sending another request
