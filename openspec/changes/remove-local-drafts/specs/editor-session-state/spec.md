## ADDED Requirements

### Requirement: Editor work lives only in memory

The public form and the Admin editor SHALL NOT write field edits, picked images, upload receipts or submission identities to local storage. Their work SHALL last only while the editor is open, apart from Android state restoration. Admin remote Save SHALL remain the only persistence of Admin work.

#### Scenario: App closed with unsaved work

- **WHEN** a user edits the public form, then closes the app from the recent apps list and opens it again
- **THEN** the form opens empty and no earlier field or image is restored

#### Scenario: Admin edits after Save

- **WHEN** an operator saves an Admin submission, edits a field and leaves through «Esci senza salvare»
- **THEN** reopening the submission shows the saved remote values only

### Requirement: Unsaved work requires an exit decision

Removing an editor route with unsaved work SHALL present exactly «Esci senza salvare» and «Annulla». Unsaved work SHALL include changed fields and selected images not yet submitted or saved. A clean editor SHALL exit without confirmation. The same rule SHALL apply to AppBar back, system back, supported back gestures and programmatic removal, with one decision at a time.

#### Scenario: Back with a selected image only

- **WHEN** the user selected an image in an otherwise unchanged public form and presses back
- **THEN** the exit decision is shown, and «Esci senza salvare» discards the form and its image

#### Scenario: Clean editor

- **WHEN** nothing changed since the editor opened or since the last successful Save
- **THEN** back exits without a dialog

### Requirement: Android activity recreation while picking images preserves the editor

On Android, when the system recreates the activity, or ends the process, while the image picker launched by the public form or the Admin editor is open, the app SHALL reopen that editor with its fields and selected images, and SHALL add the images the picker returned. This SHALL hold for both editors.

#### Scenario: Activity recreated during public picking

- **WHEN** «Non conservare attività» is enabled, the user fills the public form, opens the picker and selects two images
- **THEN** the form reopens with the earlier fields and images plus the two new ones

#### Scenario: Process ended by the system during Admin picking

- **WHEN** the system ends the process while the picker launched by the Admin editor is open and the operator then selects an image
- **THEN** the Admin editor reopens on the same submission with its unsaved fields and the selected image added

### Requirement: Restored state belongs to its account and session

Restored editor state and returned images SHALL be applied only when the account and session current at restoration are those that opened the editor. Otherwise they SHALL be discarded without any remote effect. Restoration SHALL never start a submit, upload or Save.

#### Scenario: Session changed before restoration

- **WHEN** the Admin session expired while the picker was open and the app restarts without it
- **THEN** the restored Admin state and the returned images are discarded and nothing is uploaded

### Requirement: Restoration failures are explicit

When saved editor state cannot be restored, for example because it exceeded the platform limit, the editor SHALL open without it and tell the user that unsaved changes were lost. Images returned by the picker SHALL then be offered as a fresh selection.

#### Scenario: Oversized rich description

- **WHEN** the saved state exceeds the platform limit and is not restored
- **THEN** the editor opens with a notice and the returned images are added to an empty form

### Requirement: Submission identity lasts for the open form

The public form SHALL keep one client submission identity while it stays open, so that a retry after a lost response is deduplicated by the server. A successful submit SHALL reset the form in memory with a new identity. After the app restarts, a retry SHALL use a new identity.

#### Scenario: Retry after a lost response

- **WHEN** a submit's response is lost and the user retries from the same open form
- **THEN** the server returns the original submission and creates no duplicate

#### Scenario: Restart after a lost response

- **WHEN** the app is closed after a lost response and the user submits the same content again
- **THEN** a new identity is used and a duplicate submission may be created

### Requirement: Admin Save retries skip confirmed work within the session

An Admin Save SHALL capture fields and selected images at admission. Uploads and associations confirmed earlier in the same open editor SHALL NOT be repeated by a retry. Closing the editor SHALL discard unsaved images and receipts; images already uploaded but not associated SHALL be left to orphan image cleanup.

#### Scenario: Retry after a failed association

- **WHEN** the first of two images was associated and the second failed
- **THEN** a retry in the same editor uploads and associates only the second image

### Requirement: Authority loss closes editors without local preservation

When Admin authority is lost, the Admin editor and its private surfaces SHALL close at once, discarding unsaved work. No local copy SHALL be kept for later recovery.

#### Scenario: Logout with unsaved edits

- **WHEN** the operator is logged out while the Admin editor holds unsaved fields
- **THEN** the editor closes, the unsaved fields are discarded and the Dashboard offers no recovery

### Requirement: Legacy local drafts are deleted at upgrade

At the first start of the version that removes local drafts, the app SHALL delete the public and Admin drafts and staged files left by earlier versions, without uploading or submitting them.

#### Scenario: Public draft from an earlier version

- **WHEN** a user upgrades with an unsent public draft and two staged images
- **THEN** the draft and its files are deleted, nothing is submitted, and the form opens empty
