# Spec Delta

## Purpose

Ensure that images Molise Is publishes, and the originals reachable at their public URLs, expose no personal metadata such as location, device, author or capture time.

## ADDED Requirements

### Requirement: Stored originals of new uploads carry no personal metadata
Every image uploaded from the app or stored by external event import SHALL be stored without personal metadata in EXIF, IPTC, XMP or format-specific fields, whatever its size or format. The guarantee SHALL be enforced server-side, so a client cannot opt out, and SHALL also apply to app upload signatures issued before the rollout. The visual orientation SHALL be preserved.

#### Scenario: Image below the size limit
- **WHEN** a JPEG smaller than the resize limit with GPS coordinates is uploaded
- **THEN** downloading its delivery URL without transformation returns no GPS or other personal metadata

#### Scenario: Image above the size limit
- **WHEN** a JPEG larger than the resize limit with personal metadata is uploaded
- **THEN** the stored original has no personal metadata

#### Scenario: Orientation tag
- **WHEN** a JPEG whose orientation depends on its EXIF tag is uploaded
- **THEN** the stored image shows its content in the intended orientation, checked on its pixels

#### Scenario: Other accepted formats
- **WHEN** a PNG or another format the preset accepts carrying personal metadata is uploaded
- **THEN** the stored original has no personal metadata

#### Scenario: Signature issued before the rollout
- **WHEN** an app upload uses a signature issued before the stripping rule was deployed
- **THEN** either the stored original has no personal metadata, or the upload happens before the rollout barrier and the historical rewrite covers it

### Requirement: Every historical image that can be reused or published is rewritten
After the rollout barrier and before this capability is declared operational, every object under `content_submissions/`, referenced or not, and every image used by import SHALL be rewritten without personal metadata. This SHALL NOT depend on a classifier of which metadata is personal. A final audit SHALL confirm that every object created before the barrier was rewritten.

#### Scenario: Orphan reused as a duplicate
- **GIVEN** an unreferenced photo with GPS metadata was uploaded before this change
- **WHEN** a guest later uploads the same photo and preparation reuses the existing object
- **THEN** the reused object has no personal metadata

#### Scenario: Pending submission promoted after the change
- **GIVEN** a submission still pending holds a photo with GPS metadata uploaded before this change
- **WHEN** an Admin promotes it after the historical rewrite
- **THEN** the published photo has no personal metadata

### Requirement: Rewritten images keep every reference consistent
When a rewrite changes an object's URL version or dimensions, every `submissions_assets` and `media` row referencing it SHALL be updated to the new URL and dimensions, and devices SHALL receive the change through Sync. The rewrite SHALL run only after the owner confirms that no Admin Save is pending, and SHALL be resumable without leaving rows inconsistent.

#### Scenario: Orientation swaps the dimensions
- **WHEN** a historical image is rewritten and its width and height swap
- **THEN** every row referencing it carries the new URL and dimensions, and a later promotion copies them

#### Scenario: Public replay after the rewrite
- **WHEN** a Public submission committed before the rewrite is retried with its original client identity
- **THEN** the original identifier is returned

#### Scenario: Interrupted rewrite
- **WHEN** the rewrite stops partway and is run again
- **THEN** it converges to every object rewritten and every reference updated

### Requirement: Metadata and backup guarantees are verified on the real account
Before release, the stripping behavior SHALL be verified with synthetic images on the real Cloudinary configuration, including the import path and the preset. The downloaded originals SHALL be inspected with a metadata tool. The operator SHALL record whether Cloudinary backup is enabled and which copies it retains. Retained copies that cannot be deleted, or have no expiry compatible with the deletion invariants, SHALL block the release.

#### Scenario: Release verification
- **WHEN** the change is prepared for release
- **THEN** the recorded evidence shows, for each tested case, that no personal metadata remains, and states the backup configuration and any retained copies with their expiry

#### Scenario: Backup keeps copies without a compatible expiry
- **WHEN** the backup check finds copies that cannot be deleted within the deletion deadlines
- **THEN** destruction and the historical rewrite are not enabled until the design is revised
