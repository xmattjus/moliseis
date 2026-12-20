# Spec Delta

## Purpose

Ensure that images Molise Is stores from now on expose no personal metadata such as location, device, author or capture time, and that historical images can be found and fixed.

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

#### Scenario: Format that was not verified
- **WHEN** an app upload or an import names a format outside the verified list
- **THEN** Cloudinary refuses the upload and nothing is stored

#### Scenario: Signature issued before the rollout
- **WHEN** an app upload uses a signature issued before the stripping rule was deployed
- **THEN** either the stored original has no personal metadata, or the upload counts as historical and the manual procedure, which starts after a complete scan begun more than 49 hours after the deploy, finds it

### Requirement: Historical images are audited and fixed by hand
A read-only audit tool SHALL classify the personal metadata of every image referenced by `media` or `submissions_assets`. A documented manual procedure SHALL let an Admin replace each Cloudinary image with personal metadata, keeping every reference consistent; running it is outside this change. Invariant 19 SHALL NOT be declared satisfied before the final audit described below passes.

#### Scenario: Audit of referenced images
- **WHEN** the operator runs the audit on the exported URLs
- **THEN** it prints counts only, writes the images that are not clean only to a private report outside the repository, and changes nothing on Cloudinary or in the database

#### Scenario: Pending submission with a historical image
- **GIVEN** a pending submission holds an image with personal metadata
- **WHEN** an Admin removes it in the editor after the deploy and adds a clean copy, whose different bytes give it a new identity
- **THEN** the new image has no personal metadata, and the cleanup later destroys the old object once it is unreferenced

#### Scenario: Published image outside the cleanup prefix
- **GIVEN** a published Cloudinary image outside `content_submissions/` carries personal metadata
- **WHEN** an Admin replaces its references with a clean copy
- **THEN** the old object is deleted by hand once unreferenced, because the cleanup never sees it

#### Scenario: Third-party image
- **WHEN** the audit reports personal metadata in an image hotlinked from another site
- **THEN** it does not block invariant 19, because Molise Is did not upload it

#### Scenario: Final audit
- **GIVEN** a complete cleanup scan started more than 49 hours after the deploy, and the replacements are done
- **WHEN** the audit runs on the referenced Cloudinary URLs and on every object created before the end of the legacy upload window, referenced or not, and requests every retired URL exactly as stored
- **THEN** invariant 19 is declared satisfied only if the first two are all clean and every retired URL answers 404

#### Scenario: URL that cannot be checked
- **WHEN** the final audit cannot download or inspect a referenced Cloudinary image, or the URL is invalid
- **THEN** the audit is not verified, and invariant 19 is not declared satisfied

#### Scenario: Audit still finds personal metadata
- **WHEN** a later audit still reports an image with personal metadata
- **THEN** invariant 19 is not declared satisfied and the procedure is repeated for that image

### Requirement: Metadata and backup guarantees are verified on the real account
Before release, the stripping behavior SHALL be verified with synthetic images on the real Cloudinary configuration, including the import path and the preset. The downloaded originals SHALL be inspected with a metadata tool. The operator SHALL record whether Cloudinary backup is enabled and which copies it retains. Retained copies that cannot be deleted, or have no expiry compatible with the deletion invariants, SHALL block the release.

#### Scenario: Release verification
- **WHEN** the change is prepared for release
- **THEN** the recorded evidence shows, for each tested case, that no personal metadata remains, and states the backup configuration and any retained copies with their expiry

#### Scenario: Backup keeps copies without a compatible expiry
- **WHEN** the backup check finds copies that cannot be deleted within the deletion deadlines
- **THEN** destruction is not enabled until the design is revised
