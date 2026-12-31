# Spec Delta

## ADDED Requirements

### Requirement: Historical images are inventoried completely before any change
Before it changes anything, the replacement of historical images SHALL read every `media` and `submissions_assets` row in one snapshot, whatever its status, visibility or deletion, and every image of the account. It SHALL resolve each Cloudinary URL to one stored image and version, and reconcile the counts of rows, URLs and images. If the reading is incomplete, a count differs, or an identity or version is not certain, it SHALL plan nothing.

#### Scenario: Hidden, deleted and rejected references
- **WHEN** images are referenced only by a hidden parent, by a deleted `media` row or by a rejected submission
- **THEN** each of them is in the inventory and is judged like any other

#### Scenario: Several URLs of one image
- **GIVEN** rows hold URLs of one stored image with different extensions or transformations
- **WHEN** the operator plans the replacement
- **THEN** they count as several references to one original

#### Scenario: Incomplete or ambiguous inventory
- **WHEN** a page of the account listing fails, a Cloudinary URL does not resolve for certain, or a URL has another version than the stored image
- **THEN** the plan stops, and no image or row is changed

### Requirement: Every unproven historical image is replaced
The replacement SHALL cover every referenced image under a reusable upload name, clean or not, and every other referenced Cloudinary image whose stored original the audit does not find clean. A clean image that is not under an upload name SHALL stay as it is. How an image was first uploaded SHALL NOT be assumed from its name.

#### Scenario: Clean photo under an upload name
- **WHEN** a referenced image under `content_submissions/` is clean
- **THEN** it is replaced, because a later upload can use its name again

#### Scenario: File that cannot be inspected
- **WHEN** the audit of a referenced original ends with a warning
- **THEN** it is replaced like a flagged one

#### Scenario: Image also used in other text
- **WHEN** the text of a place, an event, a city or a submission holds the URL of a planned original
- **THEN** its references are not replaced, so that the scheduled cleanup keeps it, and it stays open as an exception

#### Scenario: Original used only by a rejected submission
- **WHEN** a flagged original is referenced only by a rejected submission
- **THEN** its reference is replaced and its original is retired, and the submission stays rejected

### Requirement: A historical copy is proven before it is referenced
A replacement SHALL be made only from a saved file proven to be the stored original, never from an address found in a row. Its stored original SHALL be clean, with the same oriented size, frames and picture, allowing for conversion to sRGB and lossy compression. A person SHALL accept the pair first if it has a camera or unrecognized colour profile, is animated or HEIC, or if its automatic comparison fails, finds a difference in transparency, or exceeds the colour limit.

#### Scenario: Copy without its transparency
- **WHEN** a clean copy lost any transparent area of its original, however small
- **THEN** no reference changes unless a person accepts the pair

#### Scenario: Camera colour profile
- **WHEN** the original has a camera colour profile and the automatic comparison is within the limit
- **THEN** the replacement still waits for a person

#### Scenario: Saved file that is not the stored original
- **WHEN** the digest of the saved file is not the one that Cloudinary reports for the stored original
- **THEN** no copy is made from it

### Requirement: Historical references are replaced atomically
The rows of one submission that use an original, with the media it was promoted to, SHALL be replaced in one transaction under the lock that promotion takes. It SHALL write only if every current row, URL and parent is as planned. Only the image URL, dimensions, type, a missing receipt and the `modified_at` of `media`, which Sync needs, SHALL change. Media that no submission explains SHALL be replaced in the same way under their own locks.

#### Scenario: Published photo replaced
- **WHEN** the references of an accepted submission and its published media are replaced
- **THEN** their identity, parents, order, status, credits, description and deletion state are unchanged

#### Scenario: Promotion commits first
- **WHEN** a pending submission is promoted between the plan and the replacement
- **THEN** the replacement writes nothing, and the new media are planned before another attempt

#### Scenario: Promotion waits for the replacement
- **GIVEN** every photo of a pending submission is replaced and none is under an upload name
- **WHEN** a promotion that was waiting for the lock proceeds
- **THEN** it publishes the copies and is no longer refused as unsanitized

#### Scenario: Photo or parent changed
- **WHEN** an Admin removed the photo, or a media row has another parent than planned
- **THEN** the replacement writes nothing, and that original is planned again

#### Scenario: Lost answer
- **WHEN** the answer to the commit is lost
- **THEN** the rows are read again, and the replacement is repeated only if they all still hold the old URL

#### Scenario: Wrong copy corrected after the retirement
- **GIVEN** an original was destroyed, and its copy, later published by a promotion, turns out to be wrong
- **WHEN** the operator replaces it again from the saved file
- **THEN** the asset and the published media both hold the new copy

#### Scenario: Hidden media synchronized and restored
- **GIVEN** a deleted media row was replaced
- **WHEN** a client that holds the old row synchronizes, and the media is later restored
- **THEN** it stays hidden until then, and it returns with the copy and never with the retired URL

### Requirement: The operator destroys a historical original only behind its own gate
The operator's tool SHALL destroy an original only when, in a fresh check, all its planned references hold accepted clean copies, no row or stored text names it, its saved file is intact, its retired URLs are recorded, and its name still holds the planned image. It SHALL ask for CDN invalidation, and prove the removal by a lookup and by every recorded URL. An original that fails SHALL stay open without holding back the others. The cleanup keeps its own rules.

#### Scenario: Remaining reference
- **WHEN** any row, hidden or not, still names an original
- **THEN** that original is not destroyed

#### Scenario: One image shared by two submissions
- **GIVEN** two submissions use one original and only one of them is replaced
- **WHEN** the operator retires originals
- **THEN** that original is kept, and both submissions show a working image

#### Scenario: Lost answer to a destroy
- **WHEN** the answer to a destroy is lost
- **THEN** no destroy is repeated before lookups over a bounded time still find the planned image and the whole gate passes again

#### Scenario: Name in use by another image
- **WHEN** the name of an original holds an image that is not the planned one
- **THEN** no destroy is sent for that name

#### Scenario: First originals
- **WHEN** the operator starts to retire originals
- **THEN** one original at the root of the account and one upload are proved removed at every recorded URL before the tool destroys any other

#### Scenario: Old image left on one delivery network
- **GIVEN** the CDN answers through more than one network, and not all of them serve the country of the operator
- **WHEN** a retired URL answers 404 on one of them, and another still serves the image or has not answered
- **THEN** that URL is not closed

#### Scenario: Unknown delivery network
- **WHEN** DNS or an answer names a delivery network that the tool cannot ask directly
- **THEN** no retired URL is closed until it can

#### Scenario: Private record lost
- **WHEN** the record of an original, its saved file or its list of retired URLs is missing after a restart
- **THEN** that original is not destroyed

#### Scenario: Copy superseded by a correction
- **GIVEN** a copy that rows already held is replaced by a corrected one
- **WHEN** its URL is still served
- **THEN** the change stays open until that copy is retired behind the same gate and its URLs answer 404, also after a restart

### Requirement: A reused upload name can close a retired URL
A retired URL of an upload name that answers 200 SHALL be accepted only on proof that the name was used again after its original lost its last reference: another `asset_id`, a clean stored original of the new image, and, at the retired URL, exactly the bytes of the equivalent rendition, requested in a way that no earlier cached answer can satisfy. If any proof is missing or cannot be exact, the URL SHALL stay unresolved. No other name SHALL have this exception.

#### Scenario: Same photo uploaded again
- **GIVEN** an upload was destroyed and the same file was uploaded again through the current preset
- **WHEN** its retired original URL returns exactly the bytes of the new clean stored original
- **THEN** that URL is closed as reused

#### Scenario: Old bytes
- **WHEN** the name was used again, but the retired URL still returns the old bytes and not those of the new image
- **THEN** the URL is unresolved

#### Scenario: Name used again during the proof
- **GIVEN** the new image was audited
- **WHEN** another upload takes its name before the last comparison
- **THEN** the URL is unresolved, even if the compared bytes are equal

#### Scenario: Rendition that does not match
- **WHEN** a retired transformed URL returns other bytes than the same transformation of the new image, or its format depends on the request
- **THEN** the URL is unresolved

#### Scenario: Incomplete evidence
- **WHEN** there is only a 200, a new version, a timeout, a redirect, a new image that is not clean, or a match with an answer that can be older than the new image
- **THEN** the URL is unresolved

#### Scenario: Root image still served
- **WHEN** a retired URL of an image outside `content_submissions/` answers 200
- **THEN** the URL is unresolved, whatever its bytes are

### Requirement: The historical replacement closes on a fresh audit
The replacement SHALL be complete only when every planned reference, original and retired URL is accounted for, a new complete inventory finds no reference to an upload name, and a new audit of every referenced image is verified with a total equal to the count of the database. Any exception SHALL be recorded with its reason and SHALL keep the change open. A merged plan or tool SHALL NOT count as completion.

#### Scenario: Everything reconciled
- **WHEN** each planned row holds its copy or was removed, each original is gone, each retired URL is closed, and the new inventory and audit pass
- **THEN** invariant 19 is satisfied for historical images

#### Scenario: Private record lost after the replacements
- **GIVEN** every reference holds its copy, an original is not retired, and the whole private record is lost
- **WHEN** the operator plans again and checks the closure
- **THEN** the clean inventory does not close the change, which stays open until the lost entries are rebuilt from another source and verified

#### Scenario: One URL still served
- **WHEN** one retired URL is unresolved and everything else passes
- **THEN** the change stays open for that URL only, and nothing else is repeated

### Requirement: Private evidence of historical images has an end
Before it changes the references of an original, the replacement SHALL save privately the file and the evidence of its author, credit and conditions of use, which SHALL NOT be read as a permission. Files and manifest SHALL be deleted when the closure is accepted. Only that evidence MAY remain, with the new URL of each row, while change 3 or a restore of the database needs it, and until 31 March 2027 at most unless a recorded review sets a new date.

#### Scenario: Rights field in a stripped photo
- **GIVEN** an original has a rights field that its copy loses
- **WHEN** its references are replaced
- **THEN** the field is already in the private extract, tied to the affected rows, and no right is recorded as granted

#### Scenario: Closure accepted
- **WHEN** the closure is accepted
- **THEN** the saved originals, copies and manifest are deleted, and only the extract remains, without picture, position, device or capture time

#### Scenario: Database restored from an old backup
- **GIVEN** the database returns to a backup from before the replacement, with its cleanup schedule, and the originals no longer exist
- **WHEN** the operator follows the recovery step
- **THEN** no copy is destroyed in the meantime, every row that still names its old image and whose copy exists holds it again with its receipt, and unrelated rows do not change

#### Scenario: Restore before the closure
- **GIVEN** an original was destroyed, one of its URLs is still open, and a restore brings its old URL back
- **WHEN** the operator follows the recovery step
- **THEN** its rows are repaired like those of a closed original, and only an original that still exists and was never sent a destroy keeps its rows

#### Scenario: Copy missing after a restore
- **GIVEN** a photo was removed after its replacement, the cleanup destroyed its copy, and a restore brings its old row back
- **WHEN** the operator follows the recovery step
- **THEN** the photo is reported privately as not recovered, and no live row holds its old URL before clients can read the database
- **AND** a pending submission can be promoted only without that photo

#### Scenario: Old name used again before the restore
- **GIVEN** such a photo had an upload name, and another person has uploaded an image under it
- **WHEN** a client reads the media, or its deletion is cleared later
- **THEN** neither the retired URL nor the other image is delivered, and the name does not count as a reference for the cleanup

#### Scenario: Incomplete mapping after a restore
- **WHEN** a restored row names a retired original, under an upload name or at the root, that the private mapping does not hold
- **THEN** its URL is taken out of the live rows, the recovery is reported as incomplete, and the cleanup does not resume until the owner has decided on that photo

#### Scenario: Outcome published
- **WHEN** an outcome is written to the repository, an issue or a pull request
- **THEN** it holds only counts, codes and times

#### Scenario: Deletion request in the meantime
- **WHEN** a person asks for deletion while the extract exists
- **THEN** their entries are deleted from it too

## MODIFIED Requirements

### Requirement: Referenced images can be audited
A read-only audit tool SHALL classify the personal metadata of every Cloudinary image referenced by `media` or `submissions_assets` on its stored original, never on a derived or converted one. It SHALL report as not verified any image it cannot check, and as out of scope the images of other sites. It SHALL also check a list of retired URLs exactly as stored. Invariant 19 SHALL NOT be declared satisfied for historical images until their replacement closes.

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
- **WHEN** a retired URL, requested exactly as stored, does not answer 404 and its upload name is not proven to be reused
- **THEN** the retired-URL check is not verified

#### Scenario: Third-party image
- **WHEN** a row references an image hotlinked from another site
- **THEN** the audit reports it as out of scope without downloading it, and it does not block invariant 19, because Molise Is did not upload it
