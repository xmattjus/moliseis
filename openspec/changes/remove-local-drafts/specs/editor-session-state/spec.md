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

### Requirement: Android activity recreation while picking images preserves the public form

On Android, when the system recreates the activity, or ends the process, while the image picker launched by the public form is open, the app SHALL reopen the public form with its fields and selected images, and SHALL add the images the picker returned.

#### Scenario: Activity recreated during public picking

- **WHEN** «Non conservare attività» is enabled, the user fills the public form, opens the picker and selects two images
- **THEN** the form reopens with the earlier fields and images plus the two new ones

#### Scenario: Process ended by the system during public picking

- **WHEN** the system ends the process while the picker launched by the public form is open and the user then selects an image
- **THEN** the form reopens with its unsaved fields and the selected image added

### Requirement: Returned images belong to the form that recorded the picker launch

Before launching the picker, the public form SHALL record a picker-pending marker in its restoration state and SHALL launch the picker only after that state has been handed to the platform. After restoration the form SHALL read the picker's lost data once and SHALL add the returned images only when its restored state carries the marker. In every other case, including missing or unreadable restoration state, the returned images SHALL be discarded and never offered in a form.

#### Scenario: Images picked by the Admin editor

- **WHEN** the process ends while the Admin editor's picker is open, the operator selects an image, and the public form is opened later
- **THEN** the public form reads and discards the returned image and adds nothing

#### Scenario: Restoration state missing

- **WHEN** the public form returns after process death without its restoration state while the picker returned two images
- **THEN** the form opens empty, imports no image and tells the user that unsaved changes were lost and the images must be picked again

### Requirement: Restored state belongs to its account

Restored public form state and returned images SHALL be applied only when the account current at restoration is the one bound to the form. Otherwise they SHALL be discarded without any remote effect. Restoration SHALL never start an upload or submit.

#### Scenario: Account changed before restoration

- **WHEN** the guest identity was replaced while the picker was open and the app restarts with another account
- **THEN** the restored state and the returned images are discarded and nothing is uploaded

### Requirement: The Admin editor is not restored after activity recreation

The Admin editor SHALL NOT be restored after the system recreates the activity or ends the process, and SHALL NOT read the picker's lost data. The app SHALL return to the Admin entry, verify authority again and show the Dashboard without any recovery offer. Unsaved Admin fields and picked images SHALL be lost.

#### Scenario: Process ended by the system during Admin picking

- **WHEN** the system ends the process while the picker launched by the Admin editor is open and the operator then selects an image
- **THEN** after authority is verified the Dashboard opens, no editor is reopened, no image is imported and nothing is uploaded

### Requirement: Submission identity lasts for the open form

The public form SHALL keep one client submission identity while it stays open, so that a retry after a lost response is deduplicated by the server. A successful submit SHALL reset the form in memory with a new identity. After the app restarts, a retry SHALL use a new identity.

#### Scenario: Retry after a lost response

- **WHEN** a submit's response is lost and the user retries from the same open form with the same account
- **THEN** the server returns the original submission and creates no duplicate

#### Scenario: Restart after a lost response

- **WHEN** the app is closed after a lost response and the user submits the same content again
- **THEN** a new identity is used and a duplicate submission may be created

### Requirement: The submission identity is bound to one account in memory

Before the first upload the public form SHALL bind its client submission identity in memory to the current account, because the server deduplicates per account. Upload and submit SHALL be refused while the current account differs from the bound one. A refresh of the same account SHALL keep the binding, and a successful submit SHALL clear it.

#### Scenario: Retry after a refresh of the same account

- **WHEN** a submit's response is lost, the same account refreshes its session and the user retries
- **THEN** the retry is sent with the same identity and the server returns the original submission

#### Scenario: Retry after an account change

- **WHEN** a submit's response is lost, the account changes and the user retries from the same open form
- **THEN** upload and submit are refused before any request and no submission is created under the new account

### Requirement: Admin Save retries skip confirmed work within the open editor

An Admin Save SHALL capture fields and selected images at admission. Uploads and associations confirmed earlier in the same open editor SHALL NOT be repeated by a retry. A definitive rejection of an association SHALL invalidate that receipt in memory, so that the next Save uploads the selected file again. Closing the editor SHALL discard unsaved images and receipts; images already uploaded but not associated SHALL be left to orphan image cleanup.

#### Scenario: Retry after a failed association

- **WHEN** the first of two images was associated and the second failed
- **THEN** a retry in the same editor uploads and associates only the second image

#### Scenario: Association rejects a withdrawn receipt

- **WHEN** an association is definitively rejected because its uploaded image was withdrawn
- **THEN** the receipt is dropped and the next Save in the same editor uploads the selected file again

### Requirement: Admin Save outcomes are resolved within the open editor

For the life of the open editor, the Admin editor SHALL keep in memory the Create UUID, the captured Save intent and, for an Update, its field version token. A Create retry SHALL reuse the same UUID and adopt the existing record. An Update with an unknown outcome SHALL be resolved by read-back before any new field write. Closing the editor SHALL drop these values; reopening starts from the server's row.

#### Scenario: Create committed with a lost response, then edited

- **WHEN** a Create commits but its response is lost, the operator changes a field and saves again
- **THEN** the Create is replayed with the same UUID, the existing record is adopted and the change is sent as an Update, without a second record

#### Scenario: Ambiguous Update read back at the captured version

- **WHEN** an Update's response is lost and read-back finds the row still at the captured version
- **THEN** fields equal to the intent confirm it, otherwise the operator may explicitly retry the same intent with the same version

#### Scenario: Ambiguous Update followed by a different version

- **WHEN** an Update's response is lost and read-back finds the row at another version with different fields
- **THEN** local fields are kept, no Save is sent automatically, the editor reports neither success nor failure, and a new Save is admitted only after the operator explicitly chooses to save against the observed version

### Requirement: Authority loss closes editors without local preservation

When Admin authority is lost, the Admin editor and its private surfaces SHALL close at once, discarding unsaved work. No local copy SHALL be kept for later recovery.

#### Scenario: Logout with unsaved edits

- **WHEN** the operator is logged out while the Admin editor holds unsaved fields
- **THEN** the editor closes, the unsaved fields are discarded and the Dashboard offers no recovery

### Requirement: Legacy local drafts are deleted at upgrade

The version that removes local drafts SHALL drop the four draft and staged-asset entities from its local store model, and at its first start SHALL delete the public and Admin staging directories left by earlier versions, without uploading or submitting anything. Other local data SHALL remain usable.

#### Scenario: Store from an earlier version

- **WHEN** a user upgrades with an unsent public draft, an Admin draft and staged images
- **THEN** the drafts and their files are gone, nothing is submitted, the form opens empty, and favourites, settings and the local catalogue remain available
