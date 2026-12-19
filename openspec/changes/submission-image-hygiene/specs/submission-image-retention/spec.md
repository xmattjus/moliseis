# Spec Delta

## Purpose

Bound the lifetime of app-uploaded Cloudinary images that no row references, without ever destroying an image that a committed or concurrently committing reference still needs.

## ADDED Requirements

### Requirement: References are counted by asset identity
An app-uploaded image SHALL be identified by its Cloudinary `public_id` under `content_submissions/`. Any row in `submissions_assets` or `media` whose URL resolves to that `public_id`, whatever its version, extension, transformation or status, SHALL count as a reference. This includes soft-deleted media and assets of rejected submissions. A URL that cannot be resolved SHALL NOT make another image unreferenced.

#### Scenario: Different URLs of the same image
- **GIVEN** two rows reference the same `public_id` with different versions or extensions
- **WHEN** the cleanup evaluates that image
- **THEN** it treats the image as referenced

#### Scenario: Only a soft-deleted media row remains
- **GIVEN** the only reference is a `media` row with `deleted_at` set
- **WHEN** the cleanup evaluates that image
- **THEN** the image is kept

#### Scenario: Image shared by two guests
- **GIVEN** two submissions from different guests reference the same image and one of them is deleted
- **WHEN** the cleanup evaluates that image
- **THEN** the image is kept because one reference remains

### Requirement: Unreferenced images are destroyed within a month
An app-uploaded image that has no references and was uploaded more than 48 hours ago SHALL be destroyed, together with its CDN copy, by a daily cleanup. In normal operation this destroys an image within a month of its upload or of the removal of its last reference, whichever is later. The 48-hour grace period is a cleanup policy, not a concurrency guarantee.

#### Scenario: Recent orphan
- **WHEN** an unreferenced image was uploaded less than 48 hours ago
- **THEN** the cleanup keeps it

#### Scenario: Old orphan
- **WHEN** an unreferenced image was uploaded more than 48 hours ago
- **THEN** the cleanup destroys it and invalidates its CDN copy

#### Scenario: Reference check fails
- **WHEN** the cleanup cannot establish the reference state of an image
- **THEN** it does not destroy that image

### Requirement: Destruction does not race new references
The system SHALL record a destruction before calling Cloudinary, after confirming under a per-image lock that no reference exists. While the destruction is recorded, no new reference to that image SHALL be committed. Images outside `content_submissions/` SHALL be neither destroyed nor refused by this capability.

#### Scenario: Duplicate lookup followed by cleanup
- **GIVEN** preparation returned an existing orphan older than the grace period to a guest
- **WHEN** the cleanup records its destruction before the guest's submission commits
- **THEN** the submission is refused as unavailable and no row references a destroyed image

#### Scenario: Association commits first
- **WHEN** a Public or Admin association of an image commits before the cleanup takes the image's lock
- **THEN** the cleanup sees the reference and does not record a destruction

### Requirement: Destruction targets the examined object
A recorded destruction SHALL target the Cloudinary `asset_id` of the object the cleanup examined, never only the `public_id`. A later upload with the same `public_id` creates a different object that SHALL NOT be destroyed by an earlier destruction or its retry.

#### Scenario: Stale retry after a re-upload
- **GIVEN** object A was destroyed and the same image was uploaded again as object B
- **WHEN** a retry of the destruction of A runs
- **THEN** B remains available

### Requirement: Uncertain destructions are reconciled
A destruction whose outcome is unknown, because of a timeout, a crash or a lost response, SHALL stay recorded and SHALL be reconciled by a later run. It SHALL be marked destroyed only when Cloudinary confirms that the examined object is absent. Overlapping runs SHALL NOT cause an improper destruction.

#### Scenario: Timeout after a successful destroy
- **WHEN** Cloudinary destroyed the object but the response was lost
- **THEN** a later run finds the object absent and marks the destruction complete

#### Scenario: Certain failure
- **WHEN** Cloudinary reports that the destroy failed
- **THEN** the destruction stays pending, new references stay refused, and a later run retries it

#### Scenario: Overlapping runs
- **WHEN** two cleanup runs process the same image
- **THEN** at most the examined object is destroyed and the recorded state stays consistent

### Requirement: Destroyed images are not referenced again without a new upload
After a destruction is recorded, a new reference to that `public_id` SHALL be accepted only when the current Cloudinary object is verified as a different object from the one destroyed. A URL version alone SHALL NOT prove that a new upload exists.

#### Scenario: Stale URL with an edited version
- **GIVEN** an image was destroyed
- **WHEN** a request associates its URL with a different version number and no new object exists
- **THEN** the association is refused as unavailable

#### Scenario: Valid re-upload
- **GIVEN** an image was destroyed and later uploaded again
- **WHEN** a request associates it and the current object differs from the destroyed one
- **THEN** the association is accepted

### Requirement: The cleanup supports a dry run and reports its state
The cleanup SHALL offer a dry run that makes no change to Cloudinary or to recorded destructions and reports what it would do. Every run SHALL report how many images it examined, kept, destroyed and failed, and how many destructions remain to reconcile. The time of the last complete scan SHALL be visible to the operator, and repeated failures SHALL produce an operational signal. Pagination and rate limits SHALL NOT systematically skip any image.

#### Scenario: Dry run
- **WHEN** the operator runs the cleanup in dry-run mode
- **THEN** no image is destroyed, no destruction is recorded, and the counts are reported

#### Scenario: Scan interrupted by a limit
- **WHEN** a run stops before scanning every image
- **THEN** it is not recorded as a complete scan, and a later run reaches the images that were not scanned
