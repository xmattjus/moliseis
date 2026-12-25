# Spec Delta

## Purpose

Ensure that every image Molise Is references from now on exposes no personal metadata such as location, device, author or capture time, and that referenced images can be audited.

## ADDED Requirements

### Requirement: New references point at images without personal metadata
Every image that a new Public or Admin association references, and every image stored by external event import, SHALL be stored without personal metadata in EXIF, IPTC, XMP or format-specific fields, whatever its size or format. The guarantee SHALL be enforced server-side when the copy or the import upload is made, so neither a client nor an upload signature issued before the rollout can opt out. The visual orientation SHALL be preserved.

#### Scenario: Image uploaded with an old signature
- **WHEN** an app upload made with a signature issued before the rollout keeps personal metadata, and is then submitted
- **THEN** the referenced copy has no personal metadata

#### Scenario: Image above the size limit
- **WHEN** a JPEG larger than the resize limit with personal metadata is uploaded and submitted
- **THEN** the referenced copy has no personal metadata

#### Scenario: Orientation tag
- **WHEN** a JPEG whose orientation depends on its EXIF tag is uploaded and submitted
- **THEN** the referenced copy shows its content in the intended orientation, checked on its pixels

#### Scenario: Other accepted formats
- **WHEN** a PNG or another verified format carrying personal metadata is uploaded and submitted
- **THEN** the referenced copy has no personal metadata

#### Scenario: Format that was not verified
- **WHEN** an app upload, a copy or an import names a format outside the verified list
- **THEN** Cloudinary refuses it and nothing is referenced

### Requirement: Promotion does not publish unsanitized uploads
Promotion SHALL refuse a submission with any asset whose URL is an upload name under `content_submissions/`, with the outcome `asset_not_sanitized`, writing nothing, until that reference is replaced by a copy.

#### Scenario: Pending submission from before the rollout
- **GIVEN** a submission created before this change holds a photo with GPS metadata under an upload name
- **WHEN** an Admin promotes it after the rollout
- **THEN** the promotion is refused with `asset_not_sanitized` and nothing is published

#### Scenario: Photo re-added by the Admin
- **WHEN** the Admin adds that photo again, creating a copy, deletes the old one and promotes the submission
- **THEN** the promotion publishes the copy, without personal metadata

### Requirement: Imports from before the rollout are audited before promotion
After the rollout, the operator SHALL audit the Cloudinary images of every pending submission, and no image imported before the rollout SHALL be promoted until it is audited clean or replaced by a copy. The audit SHALL start only after every import run started before the rollout has ended.

#### Scenario: Pending import with personal metadata
- **GIVEN** an event imported before the rollout holds an image with personal metadata
- **WHEN** the release audit reports it
- **THEN** an Admin replaces the photo with a copy before promoting the submission

#### Scenario: Import run in progress at the rollout
- **WHEN** an import run started before the rollout is still running
- **THEN** the audit waits for it to end, so no image it attaches escapes the audit

### Requirement: An unfinished photo replacement cannot be lost
A photo SHALL stay on its submission until its replacement is confirmed there, unless the submission is at its photo limit.

At the limit, before deleting the photo, the operator SHALL save its original file and record the repair in a durable private record outside the repository, naming the submission and the original asset. The repair SHALL stay open until the replacement is confirmed on that submission. While it is open, the submission SHALL NOT be promoted and the audit SHALL NOT be complete, even if every current reference is clean.

#### Scenario: Replacement interrupted
- **GIVEN** a submission below its photo limit
- **WHEN** adding the replacement photo fails
- **THEN** the original photo is still on the submission, and the submission is not promoted

#### Scenario: Replacement interrupted at the photo limit
- **GIVEN** the original photo was deleted to make room and its replacement was not confirmed
- **WHEN** the audit is repeated and every current reference is clean
- **THEN** the open repair still identifies the submission and the saved file, the audit is not complete, and the submission is not promoted until the replacement is confirmed

### Requirement: Referenced images can be audited
A read-only audit tool SHALL classify the personal metadata of every image referenced by `media` or `submissions_assets`, on its stored original, and SHALL report as not verified any image it cannot check. It SHALL also check a list of retired URLs exactly as stored. Fixing historical references is outside this change, and invariant 19 SHALL NOT be declared satisfied for historical images until that separate change passes its audit.

#### Scenario: Audit of referenced images
- **WHEN** the operator runs the audit on the exported URLs
- **THEN** it prints counts only, writes the images that are not clean only to a private report outside the repository, and changes nothing on Cloudinary or in the database

#### Scenario: URL that cannot be checked
- **WHEN** the audit cannot download an image, ExifTool does not read it as an image or reports an error or warning, or the URL is invalid or transformed without a version
- **THEN** the audit is not verified

#### Scenario: Empty export
- **WHEN** the audit runs on an empty list
- **THEN** it is not verified

#### Scenario: Retired URL still served
- **WHEN** a retired URL, requested exactly as stored, does not answer 404
- **THEN** the retired-URL check is not verified

#### Scenario: Third-party image
- **WHEN** the audit reports personal metadata in an image hotlinked from another site
- **THEN** it does not block invariant 19, because Molise Is did not upload it

### Requirement: Metadata and backup guarantees are verified on the real account
Before release, the stripping behavior SHALL be verified with synthetic images on the real Cloudinary configuration, including the import path and the preset. The downloaded originals SHALL be inspected with a metadata tool. The operator SHALL record whether Cloudinary backup is enabled and which copies it retains. Retained copies that cannot be deleted, or have no expiry compatible with the deletion invariants, SHALL block the release.

#### Scenario: Release verification
- **WHEN** the change is prepared for release
- **THEN** the recorded evidence shows, for each tested case, that no personal metadata remains, and states the backup configuration and any retained copies with their expiry

#### Scenario: Backup keeps copies without a compatible expiry
- **WHEN** the backup check finds copies that cannot be deleted within the deletion deadlines
- **THEN** destruction is not enabled until the design is revised
