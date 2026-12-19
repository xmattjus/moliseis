# Spec Delta

## MODIFIED Requirements

### Requirement: Authenticated client identity is the idempotency key
Every Public submission request SHALL carry a canonical lowercase UUID-v4-compatible `client_submission_id`. The boundary SHALL authenticate and validate all supported fields on first attempts and replays before privileged database work, persist the identity with the resulting submission, and scope uniqueness to the authenticated user identity established from the bearer token. An existing key SHALL NOT bypass request validation, and a request SHALL NOT supply or override its database `user_id`. Legacy rows and non-public/Admin insertion paths MAY retain a null client identity, but the hardened public path SHALL NOT create a new row without one.

#### Scenario: Valid identity is persisted for the authenticated user
- **WHEN** an authenticated public request carries a canonical UUID-v4-compatible client identity and creates a submission
- **THEN** the resulting row stores that identity together with the server-derived authenticated user ID

#### Scenario: Missing or malformed identity fails before a write
- **WHEN** a public request omits the client identity or supplies a non-canonical, non-v4, uppercase, or otherwise malformed value
- **THEN** validation fails before quota, submission, or asset state is written

#### Scenario: Existing identity does not bypass request validation
- **WHEN** a request carries an already committed client identity but another supported submission field is invalid
- **THEN** the boundary rejects the malformed request before invoking privileged persistence or returning the replay acknowledgement
- **AND** legacy contact keys remain ignored as defined in `submission-contact-data`

#### Scenario: Same identity is independent across users
- **WHEN** two different authenticated users submit the same client identity
- **THEN** each user may create one independently owned submission without learning or replaying the other user's result

### Requirement: Submission persistence is one atomic operation
Quota accounting, submission creation, and attachment association for a new idempotency key SHALL commit as one database transaction. Any database error or rejected persistence invariant SHALL leave all three areas unchanged. The normalized `all_day` value SHALL be part of the same first submission commit as its dates. Omission of the optional RPC mode argument SHALL mean false. The operation SHALL reuse the existing authoritative maximum-five asset invariant, preserve the established public-field mapping including storing `unknown` when the validated category is null, and SHALL not expose a partial submission as a successful acknowledgement.

#### Scenario: Asset persistence failure rolls back the submission
- **WHEN** attachment persistence fails after submission creation has begun
- **THEN** no submission row, asset row, or quota increment from that attempt is committed

#### Scenario: Submission persistence failure does not consume quota
- **WHEN** a new logical submission cannot be committed
- **THEN** the user's quota state remains as it was before the attempt

#### Scenario: Successful no-asset submission commits atomically
- **WHEN** a valid new request contains no assets
- **THEN** its submission and one quota consumption commit together and a positive identifier is returned

#### Scenario: Null category preserves the existing database default
- **WHEN** a valid new public request carries a null category
- **THEN** the committed submission stores `unknown` exactly as the existing public submission path does

#### Scenario: Omitted RPC mode defaults to false
- **WHEN** the service-role RPC is invoked through the actual PostgREST boundary without the optional mode argument or retired contact parameters
- **THEN** it resolves successfully and commits false under the existing atomic quota/submission/asset guarantees

#### Scenario: All-day commit is atomic
- **WHEN** a new request carries true and normalized valid dates
- **THEN** mode, dates, submission, assets, and quota commit together or all roll back on failure
