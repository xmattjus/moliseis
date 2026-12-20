# Spec Delta

## ADDED Requirements

### Requirement: Upload preparation strips personal metadata server-side
Every signed upload contract SHALL include the server-chosen transformation that removes personal metadata from the stored upload, and the content preset SHALL apply it too. A client request SHALL NOT be able to remove or replace it.

#### Scenario: Client asks for no transformation
- **WHEN** a preparation request omits or nulls its size limits
- **THEN** the signed contract still includes the metadata-stripping transformation

### Requirement: Association copies the uploaded image server-side
When a new Public submission, Admin staged association or Admin addition to a saved submission names an uploaded image, the server SHALL copy it, from a source URL it builds from the validated upload `public_id` and its own cloud name, into a unique copy, and SHALL persist the copy's URL and dimensions instead of the client's. The server SHALL NOT fetch a URL chosen by the client.

#### Scenario: Admin adds a photo to a saved submission
- **WHEN** an Admin adds a photo to a submission that already exists
- **THEN** the stored row references a copy, and an upload destroyed meanwhile is refused with `ASSET_UNAVAILABLE`

#### Scenario: Client sends other dimensions
- **WHEN** a request reports dimensions that differ from the uploaded image
- **THEN** the stored row carries the copy's dimensions

#### Scenario: Receipt that is not an upload name
- **WHEN** a request names an image URL that is not an upload of this account under `content_submissions/`
- **THEN** it is refused as invalid and nothing is copied or written

### Requirement: Unavailable images are refused recoverably
When the uploaded image of a new association no longer exists, the server SHALL refuse the association with the recoverable code `ASSET_UNAVAILABLE` (409). When the copy fails for any other reason, including a lookup that cannot tell whether the upload exists, it SHALL use the retryable `ASSET_COPY_UNAVAILABLE` (503). Either way it SHALL write nothing for that request, and a new upload or attempt SHALL be able to succeed.

#### Scenario: Upload destroyed before submission
- **WHEN** a new Public submission names an upload that the cleanup already destroyed
- **THEN** the server responds with `ASSET_UNAVAILABLE`, commits no submission, asset or quota change, and the installed app keeps the form for a retry that uploads the image again

#### Scenario: Copy times out
- **WHEN** the copy of an image times out and the lookup of the upload also fails
- **THEN** the server responds with `ASSET_COPY_UNAVAILABLE`, writes nothing, and does not treat the timeout as proof of absence
