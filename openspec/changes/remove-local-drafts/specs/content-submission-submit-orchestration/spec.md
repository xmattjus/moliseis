## REMOVED Requirements

### Requirement: Remote work uses captured state
**Reason**: Editor state now follows the live session. Replace the legacy scenario titles alongside the updated behavior.
**Migration**: See `Remote work uses the admitted snapshot` in this capability.

### Requirement: Durable submission attempt
**Reason**: A submission attempt no longer starts from a durable checkpoint and local finalization no longer clears persisted state, so it cannot fail and needs no retry.
**Migration**: Attempt capture and in-memory reset after success are defined in `editor-session-state`; captured remote work keeps the rules of `Remote work uses the admitted snapshot`.

### Requirement: Submission attempt owns its session
**Reason**: A submission attempt no longer starts from a durable checkpoint and local finalization no longer clears persisted state, so it cannot fail and needs no retry.
**Migration**: Attempt capture and in-memory reset after success are defined in `editor-session-state`; captured remote work keeps the rules of `Remote work uses the admitted snapshot`.

### Requirement: Finalization-only retry after success
**Reason**: A submission attempt no longer starts from a durable checkpoint and local finalization no longer clears persisted state, so it cannot fail and needs no retry.
**Migration**: Attempt capture and in-memory reset after success are defined in `editor-session-state`; captured remote work keeps the rules of `Remote work uses the admitted snapshot`.

### Requirement: Immediate retry availability is derived from authoritative submission state
**Reason**: The old requirement includes durable finalization and a local-only retry that are removed.
**Migration**: The open form ends an acknowledged attempt with an in-memory reset. Progress observes the live attempt without owning form changes or offering an immediate retry, as defined in `editor-session-state`.

### Requirement: Retry and recovery preserve submission lifecycle invariants
**Reason**: The old requirement includes durable finalization and a local-only retry that are removed.
**Migration**: The open form ends an acknowledged attempt with an in-memory reset. Progress observes the live attempt without owning form changes or offering an immediate retry, as defined in `editor-session-state`.

## MODIFIED Requirements

## ADDED Requirements

### Requirement: Remote work uses the admitted snapshot
At admission, capture immutable fields and the form identity, and reserve the image-list position in the existing arbitration. Include successful image mutations registered earlier and exclude later ones. Remote work SHALL use only the captured fields, binding and ordered images. Upload one image at a time and retain successful asset metadata in that order. An upload error SHALL stop before final submit. Failure SHALL preserve the live form and perform no Cloudinary rollback.

#### Scenario: Fields change after admission
- **WHEN** the form has A when submit is admitted, then changes to B before its image snapshot settles
- **THEN** remote work uses A and its captured identity. On failure B remains available in the live form without a checkpoint

#### Scenario: Earlier and later image intake straddle admission
- **WHEN** intake of X is registered before submit admission but finishes after it, and intake of Y is registered after admission
- **THEN** this attempt includes X if accepted and excludes Y. Rejected candidates do not enter the captured list

#### Scenario: Fields change during Cloudinary upload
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

## MODIFIED Requirements

### Requirement: Preparation and upload failures remain boundary-specific and fail closed
Cloudinary preparation, direct binary upload, and final `submit-content` transport SHALL remain separate failure boundaries. The client SHALL NOT infer one boundary's retry policy from another boundary's exception classes.

Every current `prepare-cloudinary-upload` failure SHALL be non-retryable for the immediate submission action. This includes validation, authentication, method, request-size, configuration, unknown/mismatched failures, and `CLOUDINARY_PREPARATION_ERROR`/502. The 502 pair SHALL NOT be treated as transient evidence because the current server maps both operational failures and deterministic invalid prepared fields to it.

The shared uploader SHALL follow `submission-image-upload`. A terminal direct-upload failure SHALL fail closed for the progress-screen retry decision because the public task result does not expose a simple Content Submission-owned discriminator proving safe immediate replay. This change SHALL NOT make shared Cloudinary exceptions implement a Content Submission-specific contract and SHALL NOT wrap or refactor `ImageUploadTask` solely to classify a terminal failure.

#### Scenario: Preparation contract failures are not immediately retried
- **WHEN** preparation returns `VALIDATION_ERROR`/400, `UNAUTHORIZED`/401, `METHOD_NOT_ALLOWED`/405, `REQUEST_TOO_LARGE`/413, or `CLOUDINARY_CONFIGURATION_ERROR`/500
- **THEN** the submission operation reports an ordinary non-retryable failure

#### Scenario: Ambiguous preparation 502 fails closed
- **WHEN** preparation returns `CLOUDINARY_PREPARATION_ERROR` with HTTP 502
- **THEN** immediate manual retry is unavailable because the observable pair does not distinguish an operational failure from deterministic invalid prepared fields

#### Scenario: Unknown preparation outcome fails closed
- **WHEN** preparation returns a missing, unknown, mismatched, malformed, or transport failure
- **THEN** immediate manual retry is unavailable without message or exception-string parsing

#### Scenario: Existing direct-upload handling remains internal
- **WHEN** the shared Cloudinary client encounters a direct-upload HTTP 5xx or streaming/body timeout
- **THEN** the shared upload policy applies without a Public Progress retry classification or task wrapper

#### Scenario: Terminal direct-upload failure is not elevated
- **WHEN** direct upload still returns an error after its existing internal handling, or terminates with another upload, socket, filesystem, format, validation, or cancellation error
- **THEN** the Content Submission progress flow fails closed without coupling shared Cloudinary infrastructure to feature-specific retry semantics
