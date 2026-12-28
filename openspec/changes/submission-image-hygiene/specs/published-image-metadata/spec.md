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

#### Scenario: Animated image
- **WHEN** an animated GIF carrying personal metadata is submitted or imported
- **THEN** the referenced image has no personal metadata

#### Scenario: Format that was not verified
- **WHEN** an app upload, a copy or an import names a format outside the verified list
- **THEN** Cloudinary refuses it and nothing is referenced

### Requirement: An import is referenced only in a verified stored format
An imported image SHALL be associated only when Cloudinary answers that it stored a JPEG or a WebP, the formats verified without personal metadata after the import transformation. An accepted source format, or an accepted request, SHALL NOT be taken for this. With any other, unknown or missing stored format the importer SHALL associate nothing.

#### Scenario: Animated GIF stored as WebP
- **WHEN** the source image is a GIF and Cloudinary answers that it stored a WebP
- **THEN** the image is associated

#### Scenario: Animated GIF stored as it is
- **WHEN** Cloudinary answers that it stored a GIF, although WebP was requested
- **THEN** no association is requested

### Requirement: A refused import leaves no image behind
The importer SHALL destroy an upload that it refuses for its stored format, because no row can reference it. It SHALL report the failure with the MIME type or `unknown`, without provider text, and whether the upload was destroyed. It SHALL NOT destroy an upload whose association may have taken effect.

#### Scenario: Refused import
- **WHEN** an import is refused for its stored format
- **THEN** that upload is destroyed by its own `public_id`, and the event is reported with a failed image

#### Scenario: Refused import that cannot be destroyed
- **WHEN** the destroy of a refused import is not confirmed
- **THEN** the report says so with its `public_id`, and the image is still not associated

#### Scenario: Unknown outcome of an association
- **WHEN** the association of an accepted import was requested and its outcome is unknown
- **THEN** the image is not destroyed

### Requirement: Promotion does not publish unsanitized uploads
Promotion SHALL refuse a submission with any asset whose URL is an upload name under `content_submissions/`, with the outcome `asset_not_sanitized`, writing nothing, until that reference is replaced by a copy. A URL that seems to name such an upload, in a form that does not resolve, SHALL be refused in the same way.

#### Scenario: Pending submission from before the rollout
- **GIVEN** a submission created before this change holds a photo with GPS metadata under an upload name
- **WHEN** an Admin promotes it after the rollout
- **THEN** the promotion is refused with `asset_not_sanitized` and nothing is published

#### Scenario: Photo re-added by the Admin
- **WHEN** the Admin adds that photo again, creating a copy, deletes the old one and promotes the submission
- **THEN** the promotion publishes the copy, without personal metadata

### Requirement: Imports from before the rollout are audited before promotion
After the rollout, the operator SHALL audit the Cloudinary images of every pending submission, and no Cloudinary image imported before the rollout SHALL be promoted until it is audited clean or replaced by a copy. The hold on those promotions SHALL start with the rollout and end only when the audit and its repairs are finished. The audit SHALL start only after every import run started before the rollout has ended.

#### Scenario: Pending import with personal metadata
- **GIVEN** an event imported before the rollout holds an image with personal metadata
- **WHEN** the release audit reports it
- **THEN** an Admin replaces the photo with a copy before promoting the submission

#### Scenario: Import run in progress at the rollout
- **WHEN** an import run started before the rollout is still running
- **THEN** the audit waits for it to end, so no image it attaches escapes the audit

### Requirement: The release audit covers every pending image
The release audit SHALL be accepted only when every URL has one recorded status, their number equals the distinct URLs that the database counts for the pending submissions, whatever the form of the URL, and every image that is not out of scope is clean. When the database counts none, or every image is out of scope, that SHALL be the recorded evidence, and the audit SHALL still not verify.

#### Scenario: Incomplete export
- **GIVEN** the export holds fewer distinct URLs than the database counts
- **WHEN** every exported image is clean
- **THEN** the audit is not accepted, and the export and the audit are repeated

#### Scenario: No pending image
- **WHEN** the database counts no image in pending submissions and the export is empty
- **THEN** the zero count is recorded and the audit tool is not run

#### Scenario: Only images of other sites
- **WHEN** every pending image is hotlinked from another site and their number equals the database count
- **THEN** the release audit is accepted with no image in scope recorded, not as a clean audit

### Requirement: An unfinished photo replacement cannot be lost
A photo SHALL stay on its submission until its replacement is confirmed there. Only at the photo limit MAY it be deleted first, after its original file and an open repair naming the submission and the asset are saved privately outside the repository. Until the replacement is confirmed there, the repair SHALL stay open, the submission SHALL NOT be promoted and the audit SHALL NOT be complete.

#### Scenario: Replacement interrupted
- **GIVEN** a submission below its photo limit
- **WHEN** adding the replacement photo fails
- **THEN** the original photo is still on the submission, and the submission is not promoted

#### Scenario: Replacement interrupted at the photo limit
- **GIVEN** the original photo was deleted to make room and its replacement was not confirmed
- **WHEN** the audit is repeated and every current reference is clean
- **THEN** the open repair still identifies the submission and the saved file, the audit is not complete, and the submission is not promoted until the replacement is confirmed

### Requirement: Batch repairs are explicit and recoverable
The tool that replaces the photos of pending submissions in batches SHALL change nothing unless execution is requested for a named project. It SHALL work on photo associations, from a complete and recent export. It SHALL read the server state before every change, and SHALL close a repair only when the server shows the replacement, audited clean on its stored original, and no longer the original photo. It SHALL print no URL, identity or secret.

#### Scenario: Execution not requested
- **WHEN** the operator runs a planned batch without requesting its execution
- **THEN** it reports what it would do, and uploads, copies, adds, deletes and records nothing

#### Scenario: Short export
- **WHEN** the export holds fewer associations than the total that its rows declare
- **THEN** no plan is made

#### Scenario: Lost answer
- **GIVEN** the server added a replacement or deleted an original, and the answer was lost
- **WHEN** the batch is resumed
- **THEN** it finds what happened, and the photo is on the submission once

#### Scenario: Replacement that is not clean
- **WHEN** the stored original of a replacement does not pass the audit
- **THEN** the original photo is not deleted because of it, the batch stops and the repair stays open

#### Scenario: Stored replacement that passes a later audit
- **GIVEN** a repair is open because its stored replacement did not pass the audit, and both photos are on the submission
- **WHEN** the operator requests its execution again and the same replacement passes
- **THEN** the original photo is deleted only after that audit, nothing is uploaded or added, and the submission stays pending with the replacement to be compared by a person

#### Scenario: Saved original lost before the deletion
- **GIVEN** a replacement is confirmed and clean, and the original photo is still on the submission
- **WHEN** the original file saved privately is missing or is not the one that was saved
- **THEN** the original photo is not deleted, the batch stops and the repair stays open

#### Scenario: Photo lost after its repair
- **GIVEN** every repair is recorded as closed
- **WHEN** a replacement is no longer on its submission
- **THEN** the final check is not accepted, although every current reference is clean

#### Scenario: Order announced by the dry run
- **WHEN** the dry run says in which order a photo will be added and deleted, and the submission does not change
- **THEN** the execution follows that order, and an order that depends on a lost answer is reported as undetermined

### Requirement: A repair is not proof of the same picture
A repair SHALL be accepted only after a person compared the replacement with the saved original. An answer of the server with a photo that is not new SHALL NOT close a repair or justify a deletion. A person SHALL be able to contest a closed repair, which reopens it until another copy is confirmed or the photo is left out by a recorded decision. A photo left out SHALL be reported apart from the replaced ones.

#### Scenario: Another photo returned
- **GIVEN** a submission holds two different photos
- **WHEN** the server answers the addition of one with the other
- **THEN** the repair stays open and neither photo is deleted

#### Scenario: Clean copy of the wrong picture
- **GIVEN** a replacement is clean and of the right size but shows something else
- **WHEN** a person contests it
- **THEN** the final check is not accepted until that copy is gone and another one is confirmed and compared, and the other repairs stay accepted

#### Scenario: Photo left out on purpose
- **WHEN** a photo is deleted without a replacement and the reason is recorded
- **THEN** the final check counts it as removed, not as replaced

### Requirement: The original of every repair is kept for review
Every repair, automatic or by hand, SHALL be closed only with its original file saved privately, for the review of its usage conditions before promotion. If it cannot be saved, the owner SHALL decide whether the content may be published, recorded and counted apart. That decision closes only a photo left out: a replacement without an original to compare SHALL NOT be closed or accepted. A missing original, or one without metadata, SHALL NOT be taken for a permission to publish.

#### Scenario: Manual repair below the limit
- **WHEN** an operator replaced a photo by hand and its original is not saved
- **THEN** the repair cannot be closed until it is saved, or the photo is left out and the owner decides to go without its original

#### Scenario: Replacement without an original to compare
- **GIVEN** the original of a replacement cannot be saved and the owner decided that the content may be published
- **WHEN** the operator tries to close or accept the replacement
- **THEN** it is refused, the final check is not accepted, and the photo can still be left out with that decision

#### Scenario: Original lost later
- **WHEN** the saved original of a closed repair is missing or damaged
- **THEN** the final check is not accepted

### Requirement: Referenced images can be audited
A read-only audit tool SHALL classify the personal metadata of every Cloudinary image referenced by `media` or `submissions_assets` on its stored original, never on a derived or converted one. It SHALL report as not verified any image it cannot check, and as out of scope the images of other sites. It SHALL also check a list of retired URLs exactly as stored. Invariant 19 SHALL NOT be declared satisfied for historical images, whose fix is a separate change, until that change passes its audit.

#### Scenario: Audit of referenced images
- **WHEN** the operator runs the audit on the exported URLs
- **THEN** it prints counts only, writes the images that are not clean only to a private report outside the repository, and changes nothing on Cloudinary or in the database

#### Scenario: URL that cannot be checked
- **WHEN** the audit cannot download an image, ExifTool does not read it as an image or reports an error or warning, the URL is invalid, or it names Cloudinary in a form that does not tell the stored original for certain
- **THEN** the audit is not verified

#### Scenario: Text of a verified colour profile
- **GIVEN** the only text of a stored image is in the description, the copyright or the header signatures of its only ICC profile, whose complete bytes are those of a verified profile, reproduced from a public source or a synthetic image and never known only from a stored photo
- **WHEN** the operator runs the audit
- **THEN** the image is clean

#### Scenario: Text of any other colour profile
- **WHEN** an image holds the same texts in a profile with other bytes, a profile that cannot be extracted, or more than one profile
- **THEN** the image is not clean

#### Scenario: Verified colour profile with other metadata
- **WHEN** an image with the verified profile also holds personal or unknown metadata
- **THEN** that metadata is reported as without the profile

#### Scenario: Verified packet with a digital source code
- **GIVEN** all the XMP of a stored image is one packet with a code of the IPTC digital source vocabulary, whose complete bytes are those of a synthetic reference except for the version number of the program that wrote it
- **WHEN** the operator runs the audit
- **THEN** the image is clean, and any other metadata in it is reported as without the packet

#### Scenario: Any other packet with a digital source code
- **WHEN** the same code is in a packet with any other byte, in more than one packet, or in one that cannot be extracted whole
- **THEN** the image is not clean

#### Scenario: Clean conversion of an image with metadata
- **GIVEN** a stored JPEG holds GPS metadata, and its URL has a transformation or the extension of another format
- **WHEN** the operator runs the audit
- **THEN** the stored JPEG is inspected and reported as personal

#### Scenario: Empty export
- **WHEN** the audit runs on an empty list
- **THEN** it is not verified

#### Scenario: Retired URL still served
- **WHEN** a retired URL, requested exactly as stored, does not answer 404
- **THEN** the retired-URL check is not verified

#### Scenario: Third-party image
- **WHEN** a row references an image hotlinked from another site
- **THEN** the audit reports it as out of scope without downloading it, and it does not block invariant 19, because Molise Is did not upload it

### Requirement: Metadata and backup guarantees are verified on the real account
Before release, the stripping behavior SHALL be verified with synthetic images on the real Cloudinary configuration, including the import path and the preset. The downloaded originals SHALL be inspected with a metadata tool. The operator SHALL record whether Cloudinary backup is enabled and which copies it retains. Retained copies that cannot be deleted, or have no expiry compatible with the deletion invariants, SHALL block the release.

#### Scenario: Release verification
- **WHEN** the change is prepared for release
- **THEN** the recorded evidence shows, for each tested case, that no personal metadata remains, and states the backup configuration and any retained copies with their expiry

#### Scenario: Changed preset
- **WHEN** the transformation of the content preset changes
- **THEN** the release is not complete until the stored originals of a JPEG and of an animated GIF, uploaded with that preset and the present signature, are inspected, since a check made with another preset does not cover it

#### Scenario: Backup keeps copies without a compatible expiry
- **WHEN** the backup check finds copies that cannot be deleted within the deletion deadlines
- **THEN** destruction is not enabled until the design is revised
