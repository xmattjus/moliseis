# Spec Delta

## MODIFIED Requirements

### Requirement: Submitters share the prepared Cloudinary upload contract

Both editors SHALL use the existing Cloudinary preparation and direct upload path. Preparation SHALL preserve caller authorization and content-addressed reuse, except for an image that is being destroyed or was destroyed, which it SHALL NOT return as reusable. Direct upload uses the prepared signed fields and retains existing bounded internal retries, progress and cancellation. Preparation, direct upload and backend association SHALL remain separate results.

#### Scenario: Preparation reuses a stored image
- **WHEN** preparation confirms that the image content already exists and no destruction is recorded for it
- **THEN** the editor uses the returned metadata without a direct upload, while requiring its own backend acknowledgement of the association

#### Scenario: Preparation finds a destroyed or destroying image
- **WHEN** a pending or completed destruction is recorded for the image content
- **THEN** preparation returns a signed upload contract instead of the existing metadata

#### Scenario: Preparation finds a quarantined image
- **WHEN** the image content is quarantined after a destroy with an unknown outcome
- **THEN** preparation refuses it with the recoverable `ASSET_UNAVAILABLE` (409) and signs nothing

#### Scenario: Preparation cannot confirm the image
- **WHEN** the lookup of the image content times out, is rate limited or fails
- **THEN** preparation returns a retryable error and signs nothing

#### Scenario: Preparation requires a direct upload
- **WHEN** preparation returns a valid signed upload contract
- **THEN** the uploader sends the file to Cloudinary under that contract and retains the existing progress, cancellation and bounded internal retry behavior

#### Scenario: Preparation or upload has no usable result
- **WHEN** preparation fails or the direct upload terminates without usable metadata
- **THEN** the editor reports failure at that boundary and does not attempt to persist that image using unconfirmed upload metadata

## ADDED Requirements

### Requirement: Upload preparation strips personal metadata server-side
Every signed upload contract SHALL include the server-chosen transformation that removes personal metadata from the stored original, and the content preset SHALL apply it too. A client request SHALL NOT be able to remove or replace it.

#### Scenario: Client asks for no transformation
- **WHEN** a preparation request omits or nulls its size limits
- **THEN** the signed contract still includes the metadata-stripping transformation

### Requirement: Unavailable images are refused recoverably
When a new association names an image that is being destroyed or is quarantined, or was destroyed without a matching receipt verified against the current generation, the server SHALL refuse it with the recoverable code `ASSET_UNAVAILABLE` (409) and write nothing for that request. If the verification lookup failed rather than finding the object absent, it SHALL use the retryable `ASSET_VERIFICATION_UNAVAILABLE` (503). A new upload or attempt SHALL be able to succeed.

#### Scenario: Verification lookup times out
- **WHEN** a new association names a destroyed image and the lookup of its current object times out or is rate limited
- **THEN** the server responds with `ASSET_VERIFICATION_UNAVAILABLE`, writes nothing, and does not treat the timeout as proof of absence or presence

#### Scenario: Public submission with an unavailable image
- **WHEN** a new Public submission includes an unavailable image
- **THEN** the server responds with `ASSET_UNAVAILABLE`, commits no submission, asset or quota change, and the installed app keeps the form for a retry that uploads the image again
