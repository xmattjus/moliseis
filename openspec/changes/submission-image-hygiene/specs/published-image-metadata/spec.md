# Spec Delta

## Purpose

Ensure that images Molise Is publishes, and the originals reachable at their public URLs, expose no personal metadata such as location, device, author or capture time.

## ADDED Requirements

### Requirement: Stored originals of new uploads carry no personal metadata
Every image uploaded from the app SHALL be stored without personal metadata in EXIF, IPTC, XMP or format-specific fields, whatever its size or format. The guarantee SHALL be enforced server-side, so a client cannot opt out. The visual orientation SHALL be preserved.

#### Scenario: Image below the size limit
- **WHEN** a JPEG smaller than the resize limit with GPS coordinates is uploaded
- **THEN** downloading its delivery URL without transformation returns no GPS or other personal metadata

#### Scenario: Image above the size limit
- **WHEN** a JPEG larger than the resize limit with personal metadata is uploaded
- **THEN** the stored original has no personal metadata

#### Scenario: Orientation tag
- **WHEN** a JPEG whose orientation depends on its EXIF tag is uploaded
- **THEN** the stored image keeps its intended visual orientation

#### Scenario: Other accepted formats
- **WHEN** a PNG or another accepted format carrying personal metadata is uploaded
- **THEN** the stored original has no personal metadata

### Requirement: Historical images that can be published are sanitized
Before this capability is declared operational, every app-uploaded image still referenced by a submission or by `media`, and every image stored by external event import, SHALL be checked. Each one that exposes personal metadata SHALL be replaced by a sanitized object, and every reference to it SHALL be updated consistently and propagated through Sync. Unreferenced images that the cleanup will destroy need no reprocessing.

#### Scenario: Pending submission promoted after the change
- **GIVEN** a submission still pending holds a photo with GPS metadata uploaded before this change
- **WHEN** an Admin promotes it after the historical sanitization
- **THEN** the published photo has no personal metadata

#### Scenario: Duplicate lookup of a historical image
- **WHEN** preparation reuses an image uploaded before this change
- **THEN** the reused object has no personal metadata

#### Scenario: Reprocessing changes the URL
- **WHEN** a historical image is replaced and its URL or dimensions change
- **THEN** every `submissions_assets` and `media` row referencing it is updated, and devices receive the change through Sync

### Requirement: Metadata guarantees are verified on the real account
The behavior of metadata stripping SHALL be verified with synthetic images on the real Cloudinary configuration before release, by inspecting the downloaded originals with a metadata tool. The operator SHALL record whether Cloudinary backup is enabled and whether backups retain historical or replaced copies.

#### Scenario: Release verification
- **WHEN** the change is prepared for release
- **THEN** the recorded evidence shows, for each tested case, that no personal metadata remains, and states the backup configuration and any retained copies with their expiry
