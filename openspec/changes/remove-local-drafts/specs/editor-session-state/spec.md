## ADDED Requirements

### Requirement: Editor work lives only in memory

Editor fields, selection state, receipts and submission identities SHALL live in memory, except for Public Android state restoration. Picker-created cache files MAY be read by path while their editor is open or that Public selection is being restored. The app SHALL NOT copy them into durable staging. Admin remote Save SHALL remain the only persistence of Admin editing work.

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

On Android, when the system recreates the activity, or ends the process, while the Public picker is open, a valid, owned and size-bounded snapshot SHALL reopen the form with its fields and available images. Returned images SHALL pass the same intake rules as a live picker result.

#### Scenario: Activity recreated during public picking

- **WHEN** «Non conservare attività» is enabled, the user fills the public form, opens the picker and selects two images
- **THEN** the form reopens with the earlier fields and images plus the two new ones

#### Scenario: Process ended by the system during public picking

- **WHEN** the system ends the process while the picker launched by the public form is open and the user then selects an image
- **THEN** the form reopens with its unsaved fields and the selected image added

### Requirement: Returned images belong to the form that recorded the picker launch

The Public form SHALL restore fields and selection only from a snapshot with a pending picker marker. For a recoverable pick, record the marker and picker owner and hand the snapshot to the platform before launching. The form SHALL read lost data once and import it only with a valid marker and matching owner. Any other lost result SHALL be discarded.

#### Scenario: Images picked by the Admin editor

- **WHEN** the process ends while the Admin editor's picker is open, the operator selects an image, and the public form is opened later
- **THEN** the public form reads and discards the returned image and adds nothing

#### Scenario: Restoration state missing

- **WHEN** the public form returns after process death without its restoration state while the picker returned two images
- **THEN** the form opens empty, imports no image and shows a warning in the project's custom snack bar asking the user to pick the images again

### Requirement: Restored state belongs to its account

The Public form SHALL record the current account or an explicit signed-out owner at picker launch. After Auth initialization, restore only for that same owner and, if already bound, the same submission account. Missing ownership SHALL reject restoration. Picking and restoring SHALL NOT create a guest account or start upload or submit.

#### Scenario: First picker use while signed out

- **WHEN** a signed-out user opens the picker before their first submit and the form is restored still signed out
- **THEN** the form restores its selection without creating a guest or binding a submission account

#### Scenario: A session appeared after signed-out picking

- **WHEN** a form launched the picker while signed out and an account is current at restoration
- **THEN** the earlier fields and picker result are discarded without remote work

#### Scenario: Account changed before restoration

- **WHEN** the guest identity was replaced while the picker was open and the app restarts with another account
- **THEN** the restored state and the returned images are discarded and nothing is uploaded

### Requirement: Public restoration snapshots have a size bound

Before publishing the complete encoded snapshot, the Public form SHALL enforce a 64 KiB budget. An oversized snapshot SHALL clear the older snapshot and pending marker. It SHALL preserve live fields and warn before opening the picker that the selection cannot survive interruption.

#### Scenario: Oversized rich description

- **WHEN** the current state exceeds the encoded budget at picker launch
- **THEN** no large or stale snapshot is published, the live form is preserved and the warning is shown before the picker opens

### Requirement: Public image selection preserves capacity and deduplication

The Public form SHALL keep at most five selected images and reject duplicates using the existing SHA-1 content digest. Live and recovered results SHALL share the same size checks, ordered intake and capacity. Rejecting one candidate SHALL NOT discard other eligible images.

#### Scenario: Recovered images compete for the last slot

- **WHEN** four images were restored and lost data returns a duplicate and two distinct valid images
- **THEN** the duplicate is refused and only the first eligible image is added

### Requirement: The Admin editor is not restored after activity recreation

The Admin editor SHALL NOT be restored after the system recreates the activity or ends the process, and SHALL NOT read the picker's lost data. The app SHALL return to the Admin entry, verify authority again and show the Dashboard without any recovery offer. Unsaved Admin fields and picked images SHALL be lost.

#### Scenario: Process ended by the system during Admin picking

- **WHEN** the system ends the process while the picker launched by the Admin editor is open and the operator then selects an image
- **THEN** after authority is verified the Dashboard opens, no editor is reopened, no image is imported and nothing is uploaded

### Requirement: Public submit is single-flight

A validated Public submit SHALL reserve the form's transition before deferred execution. Competing taps or callbacks SHALL start neither another submit execution nor another progress route while that attempt owns the transition.

#### Scenario: Rapid submit taps

- **WHEN** multiple valid taps arrive before the first submit has handed off to Progress
- **THEN** one execution starts and one Progress route opens

### Requirement: Public Progress observes one live attempt

Progress SHALL show running as soon as submit is admitted and block departure while it runs. A valid acknowledgement SHALL reset the live form once before success navigation. Failure SHALL preserve the form and use Back, Home or `Torna al modulo` without immediate retry. Restored idle Progress SHALL offer return without sending anything.

#### Scenario: Ordinary or runtime failure

- **WHEN** Progress reports an application or handled runtime failure
- **THEN** returning to the form leaves its identity, fields and images available. Home applies the normal dirty-exit decision.

#### Scenario: Successful Progress actions

- **WHEN** the current submission was acknowledged and the form reset
- **THEN** Back or `Nuovo suggerimento` reveals the clean form and Home leaves it without another reset

### Requirement: Submission identity lasts for the open form

The Public form SHALL keep one client submission identity while open and through permitted picker restoration. Success SHALL reset the form with a new identity. Opening a fresh form after an ordinary app restart SHALL use a new identity. Replay guarantees apply only to the hardened server.

#### Scenario: Retry after a lost response

- **WHEN** the hardened server committed a submit whose response was lost and the user later explicitly submits a valid request from the same open form and account
- **THEN** the request reuses the same key and the hardened server returns the original submission

#### Scenario: Serving server generation is unknown

- **WHEN** the final request has an ambiguous outcome and the serving generation is unknown
- **THEN** Progress offers return to the same form and key without immediate retry, automatic replay or a guarantee of deduplication

#### Scenario: Restart after a lost response

- **WHEN** the app is closed after a lost response and the user submits the same content again
- **THEN** a new identity is used and a duplicate submission may be created

### Requirement: The submission identity is bound to one account in memory

Before upload preparation or final submit, the Public form SHALL bind its client submission identity in memory to the account resolved for the admitted attempt. Every authenticated request SHALL use that account. A different account SHALL block the affected request. Refreshing the same account keeps the binding, and success clears it.

#### Scenario: Image-free first submit

- **WHEN** a valid Public submission has no images
- **THEN** the account is resolved and bound before the final request

#### Scenario: Retry after a refresh of the same account

- **WHEN** a submit's response is lost, the same account refreshes its session and the user retries
- **THEN** a later explicit submission keeps the same account and key. Replay of a prior commit is guaranteed only by the hardened server

#### Scenario: Retry after an account change

- **WHEN** a submit's response is lost, the account changes and the user retries from the same open form
- **THEN** upload and submit are refused before any request and no submission is created under the new account

### Requirement: Admin Save retries skip confirmed work within the open editor

An Admin Save SHALL capture fields and selected images at admission. Uploads and associations confirmed earlier in the same open editor SHALL NOT be repeated by a retry. A definitive rejection identifying an unusable upload receipt SHALL invalidate that receipt in memory, so the next Save prepares the selected file again. Closing the editor SHALL discard unsaved images and receipts; images already uploaded but not associated SHALL be left to orphan image cleanup.

#### Scenario: Association response is lost

- **WHEN** the first image was associated and the second image's association response was lost
- **THEN** retry skips the first and replays the second association with its existing upload receipt

#### Scenario: Association rejects a withdrawn receipt

- **WHEN** an association is definitively rejected because its uploaded image was withdrawn
- **THEN** the receipt is dropped and the next Save in the same editor uploads the selected file again

### Requirement: Admin Save outcomes are resolved within the open editor

For the life of the open editor, the Admin editor SHALL keep in memory the Create UUID, the captured Save intent and, for an Update, its field version token. A Create retry SHALL reuse the same UUID and adopt the existing record. An Update with an unknown outcome SHALL require read-back before any new field write. Equality confirms only the observed fields and token. Closing the editor SHALL drop these values; reopening starts from the server's row.

#### Scenario: Create committed with a lost response, then edited

- **WHEN** a Create commits but its response is lost, the operator changes a field and saves again
- **THEN** the Create is replayed with the same UUID, the existing record is adopted and the change is sent as an Update, without a second record

#### Scenario: Ambiguous Update read back at the captured version

- **WHEN** an Update's response is lost and read-back finds the row still at the captured version
- **THEN** the read confirms only the observed row and token, even if its fields equal the intent. The outcome stays unknown and only an explicit retry of the original intent at the captured version is eligible for a write

#### Scenario: Ambiguous Update followed by a different version

- **WHEN** an Update's response is lost and read-back finds the row at another version with different fields
- **THEN** local fields are kept, no Save is sent automatically, the editor reports neither success nor failure, and a new Save is admitted only after the operator explicitly chooses to save against the observed version

### Requirement: Admin hydration preserves newer live edits

A successful Admin read SHALL update the qualifying observation while preserving all unconfirmed live edits, including edits made before the read and through failure or retry. Existing failed-read and Create-adoption guarantees remain in force.

#### Scenario: Typing outlives a read started in the same editor

- **WHEN** the operator edits a field after a remote read begins and that read succeeds under the same activation
- **THEN** the newer field remains in the editor and is not reported as saved by the response

#### Scenario: A successful retry follows an earlier unsaved edit

- **WHEN** the operator edits a field, the next read fails and a retry subsequently succeeds
- **THEN** the unsaved value remains in the same editor and is not reported as saved

#### Scenario: Fresh detail conflicts with unsaved edits

- **WHEN** a fresh detail read finds remote editable fields incompatible with the accepted baseline while local edits remain
- **THEN** the editor keeps local fields and images, reports the conflict and blocks ordinary Save against that observation
- **AND** deliberate recheck and normal exit remain available. No side-by-side comparison, accept-remote or keep-local choice is shown. The existing recovery choice for a previously admitted ambiguous Update remains separate.

### Requirement: Admin recovery choices retain their observation authority

Each Admin recovery choice SHALL bind the live account, session, target, activation, remote observation and local field revision. New edits, reads, mutations or revocation SHALL invalidate it. Recheck before changing fields, the accepted baseline or write authority.

#### Scenario: Edit or refresh supersedes a recovery choice

- **WHEN** an edit or newer read supersedes a rendered choice in the same activation
- **THEN** the older choice has no effect, even when the newer read fails

#### Scenario: Repeated or retired recovery callback

- **WHEN** a choice has already been consumed or its originating activation has retired
- **THEN** the callback has no effect, including when the same account and target are open again

### Requirement: Authority loss closes editors without local preservation

When Admin authority is lost, the Admin editor and its private surfaces SHALL close at once, discarding unsaved work. No local copy SHALL be kept for later recovery.

#### Scenario: Logout with unsaved edits

- **WHEN** the operator is logged out while the Admin editor holds unsaved fields
- **THEN** the editor closes, the unsaved fields are discarded and the Dashboard offers no recovery

### Requirement: Legacy local drafts are abandoned at upgrade

The version that removes local drafts SHALL drop the four draft and staged-asset entities from its local store model. It SHALL NOT read, upload, submit or delete the public and Admin staging directories left by earlier versions; operators clear the app's data by hand after updating.

#### Scenario: Store from an earlier version

- **WHEN** a user upgrades with an unsent public draft and staged images
- **THEN** the form opens empty, nothing is submitted and the old staged files are not read
