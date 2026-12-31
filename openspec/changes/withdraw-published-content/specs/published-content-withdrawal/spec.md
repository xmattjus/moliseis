# Spec Delta

## Purpose

Lets Molise Is withdraw or replace the original text and photos of a contributor in the public catalog, keep what can legitimately stay, and prove the destruction of images that have no legitimate use left.

## ADDED Requirements

### Requirement: Published contributions are found without relying on status
For a submission, the operator SHALL get every catalog entry linked to it by promotion or by association, every entry named in its private notes, and every catalog row that shares its text or one of its images. This SHALL NOT depend on its status, and SHALL change nothing. A match by text, URL or credit alone SHALL be reported as uncertain, and SHALL NOT count as proof of origin or of a right to use the material.

#### Scenario: Pending submission with a published photo
- **WHEN** a pending submission has an image that the catalog also uses
- **THEN** that catalog row is reported as an uncertain match

#### Scenario: Submission without attachments
- **GIVEN** an accepted submission without images gave the whole text of an entry through promotion
- **WHEN** the operator inspects it
- **THEN** the entry is reported, with its text to be decided

#### Scenario: Submission associated with an existing event
- **WHEN** a guest submission was associated with an event that already existed
- **THEN** the event is reported, and the association alone does not prove that it holds guest material

#### Scenario: Nothing found
- **WHEN** no link, note or match exists
- **THEN** the report says that nothing was found, not that nothing was contributed

### Requirement: Direct use of guest material is recorded
When an editor uses guest text or a guest photo in the catalog other than through promotion, the private notes of the submission SHALL record the entry and the parts used, in the same transaction, without losing earlier notes. That record SHALL NOT be removed while the published material remains.

#### Scenario: Pending submission used by hand
- **WHEN** an editor copies the description of a pending submission into an existing place
- **THEN** the submission names that place and the description, and inspecting it reports the place as recorded

### Requirement: A person decides each part
Name, description and each photo SHALL be decided one by one, as kept, withdrawn or replaced. A part SHALL be kept only for a verified fact, or for material with its own provenance and right of use. The attestation of 30 December 2026 SHALL count only for content that has not been added or changed since. An undecided part SHALL be reported as unresolved, and the submission SHALL NOT be reported as complete.

#### Scenario: Description edited after the attestation
- **WHEN** a description was changed after 30 December 2026
- **THEN** the attestation alone does not allow it to be kept

#### Scenario: Entry that stands on its own
- **WHEN** an entry has verified facts and an independent name, and its guest description is withdrawn
- **THEN** the entry stays visible without that description

#### Scenario: Entry without a basis
- **WHEN** nothing in an entry can legitimately be published
- **THEN** the entry is hidden, its original text is withdrawn, and each of its photos is decided

### Requirement: Withdrawn material leaves the public rows
After a withdrawal, no public row SHALL hold the withdrawn text, image URL, or description, author and license of the photo, whether or not the row is visible. The plain and the formatted description SHALL change together. The identity and parents of the rows SHALL NOT change.

#### Scenario: Anonymous reader of the API
- **WHEN** an anonymous client reads the rows of a withdrawn photo and of a hidden entry
- **THEN** it finds neither the original URL nor the original text

#### Scenario: Photos of a hidden entry
- **WHEN** an entry is hidden while one of its photos has no decision
- **THEN** nothing is written

#### Scenario: Formatted description
- **WHEN** a description is withdrawn or replaced
- **THEN** the app shows no part of the original, including the addresses of its links

### Requirement: Withdrawn material does not come back through supported operations
Clearing the deletion of an entry or of a photo, a promotion, an association, an import or a repeated request SHALL NOT publish withdrawn material again. Photos in a submission that can still be promoted SHALL be withdrawn with their published use. A withdrawal SHALL stay open while a pending submission still holds withdrawn text.

#### Scenario: Entry restored
- **WHEN** a hidden entry whose text and photo were withdrawn is made visible again
- **THEN** neither the original text nor the original photo is published

#### Scenario: Promotion during the withdrawal
- **WHEN** a promotion that uses the photo overlaps its withdrawal
- **THEN** either the promotion commits first and the withdrawal covers or refuses the new row, or the promotion no longer finds the photo

#### Scenario: Photo of a pending submission
- **WHEN** a photo is withdrawn from a pending submission, and the submission is then promoted
- **THEN** no row is published for that photo, not even a placeholder

### Requirement: A withdrawal is atomic and applies to the state that was reviewed
Everything decided in one withdrawal SHALL be written together or not at all. If a row or its linkage differs from what the person reviewed, nothing SHALL be written. Running it again after a lost answer SHALL recognise a completed withdrawal and SHALL NOT change it.

#### Scenario: Entry edited after the review
- **WHEN** an editor changes the description between the review and the execution
- **THEN** nothing is written, and the entry must be reviewed again

#### Scenario: Lost answer
- **WHEN** the connection is lost after the commit, and the command runs again
- **THEN** it reports the withdrawal as done, and no row changes

### Requirement: Withdrawals reach installed apps through Sync
A withdrawal SHALL reach installed apps through the existing Sync, without an app release. A device that already holds the old content SHALL no longer show it after a successful Sync, also in saved items. Molise Is SHALL NOT promise immediate removal from a device that has not synchronized, from an open screen or from the image cache.

#### Scenario: Device with the old content
- **WHEN** a device that holds the old text and photo completes a Sync
- **THEN** a newly opened entry shows neither

#### Scenario: Saved entry that is hidden
- **WHEN** a saved entry is hidden, and the device completes a Sync
- **THEN** the entry is no longer listed, and other saved entries stay

#### Scenario: Sync delivered twice
- **WHEN** the same changes are delivered again
- **THEN** the result does not change

### Requirement: An image in use elsewhere is not destroyed
An image SHALL NOT be destroyed while any row or text of the catalog, of the submissions or of the imports refers to it, whatever its status. A person SHALL confirm that each remaining use is legitimate. If that is not established, the image SHALL stay unresolved.

#### Scenario: Photo shared with a legitimate use
- **WHEN** one use of a photo is withdrawn, and another one is confirmed as legitimate
- **THEN** the image keeps working, and the result says that it is retained

#### Scenario: Image named in a text
- **WHEN** the last photo row of an image is withdrawn, but a description links to it
- **THEN** the withdrawal is refused, so that no process destroys an image that a text still names

#### Scenario: Import not settled
- **WHEN** an unmanaged image belongs to an import that is unfinished or refused
- **THEN** it is not destroyed here, and stays with the recovery of the importer

### Requirement: Destruction is authorized separately and aimed at one image
Withdrawing a reference SHALL NOT by itself request a destruction. Images with managed names SHALL be destroyed only by the scheduled cleanup, and the operator SHALL know it before withdrawing their last reference. Any other image SHALL be destroyed only on a separate authorization, after a fresh check of its references and of its stored identity. A destruction whose answer was lost SHALL NOT be sent again before its state is known.

#### Scenario: Another image under the same name
- **WHEN** the name now belongs to an image with another stored identity
- **THEN** no destruction is sent

#### Scenario: Lost answer to a destruction
- **WHEN** the answer to a destruction is lost
- **THEN** the image is looked up first, and the result stays unknown until the lookup settles it

#### Scenario: Photo on another site
- **WHEN** a withdrawn photo is only linked from another site
- **THEN** its reference is withdrawn, and the image of that site is neither copied nor requested for destruction

### Requirement: Destruction is proved, not assumed
A destruction SHALL be reported as verified only when the image is absent from storage and every delivery URL recorded before it answers 404 on every delivery network in use. Withdrawn, retained, waiting for destruction, verified and unresolved SHALL be separate results. An image without a legitimate use SHALL be destroyed within one month of the withdrawal, or of the deletion request that caused it.

#### Scenario: One network still serves the photo
- **WHEN** the image is absent from storage and one delivery network still answers with it
- **THEN** the destruction is not reported as verified

#### Scenario: Cleanup run that reports success
- **WHEN** the scheduled cleanup reports a complete run
- **THEN** the image of the withdrawal is still checked on its own

#### Scenario: Cleanup that does not run
- **WHEN** a managed image is still stored after two scheduled runs in which it was old enough
- **THEN** it is reported as an open incident, not as completed

### Requirement: A restored database does not undo withdrawals
Until every backup from before a withdrawal has expired, Molise Is SHALL keep a private record that is enough to apply it again. The record SHALL NOT hold the withdrawn text, image or credit. A database restored from such a backup SHALL have the later withdrawals applied before clients read it, as far as Molise Is controls that access.

#### Scenario: Backup from before a withdrawal
- **WHEN** a backup older than a withdrawal is restored
- **THEN** the withdrawal is applied again from its record, including where the image was retained and still works

### Requirement: Withdrawal is a private operation
Only an operator with direct database and image account credentials SHALL withdraw or destroy published content. No command SHALL change anything unless its execution is requested for a named project. Its output SHALL hold only counts and codes. Text, URLs, credits and row identities SHALL stay in private files, deleted once they are no longer needed.

#### Scenario: Command without execution
- **WHEN** a withdrawal runs without a request to execute
- **THEN** it reports what it would do, and changes neither the database nor the image account

#### Scenario: Guest or Admin session
- **WHEN** a session of the public app or of the in-app Admin is used
- **THEN** it offers no way to withdraw or destroy published content
