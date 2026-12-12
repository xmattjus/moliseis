## Purpose

Define ownership and lifetime of unsaved Public and Admin editor state, including picker-only Android recovery and removal of legacy local drafts.

## ADDED Requirements

### Requirement: Editor work lives only in memory

Editor fields, selection state, receipts and submission identities SHALL live in memory, except for Public Android state restoration. Picker-created cache files MAY be read by path while their editor is open or that Public selection is being restored. The app SHALL NOT copy them into durable staging. Admin remote Save SHALL remain the only persistence of Admin editing work.

#### Scenario: App closed with unsaved work

- **WHEN** a user edits the public form, then closes the app from the recent apps list and opens it again
- **THEN** the form opens empty and no earlier field or image is restored

#### Scenario: Admin edits after Save

- **WHEN** an operator saves an Admin submission, edits a field and leaves through «Esci senza salvare»
- **THEN** reopening the submission shows the saved remote values only

### Requirement: The Public editing session belongs to its form route

Each Public form instance SHALL own one in-memory ViewModel shared with its Progress child. Clean exit or confirmed discard SHALL retire the owner. Cancellation SHALL keep it. A newly opened form SHALL have a new identity unless it consumes eligible picker restoration.

#### Scenario: Clean or confirmed exit followed by reopen

- **WHEN** a clean form leaves, or a dirty form confirms discard, and the user opens a new form
- **THEN** it has a new owner and identity, with no fields or files from the previous form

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

### Requirement: Public picker restoration survives the root Sync gate

The pending snapshot SHALL survive the root Sync gate for one startup restoration. Retain it only if the first settled destination outside Sync is the matching restored Public form. Otherwise discard the snapshot and lost picker result. Only that form SHALL consume them once after Auth qualifies the owner. If it leaves before adoption, discard both. Lost data may arrive early but SHALL NOT initialize an editor while Sync is active.

#### Scenario: Cold picker restoration while Sync is due

- **WHEN** Android restores a Public picker launch and the root router first directs the app to Sync
- **THEN** the snapshot survives Sync and the qualified form opens with its original identity, fields and eligible picker result exactly once

#### Scenario: Sync needs a retry

- **WHEN** startup Sync blocks the restored form until a retry succeeds
- **THEN** the early lost-data response remains in memory without initializing or mutating an editor, and the matching form can consume it with the pending snapshot after Sync releases

#### Scenario: Startup routing settles somewhere else

- **WHEN** the first settled startup destination is not the matching restored Public form, for example Sync falls back to Home after an invalid `from`
- **THEN** clear the snapshot and marker, discard any lost picker data including a late result, and open any later Public form with a new identity and no restored fields or files

#### Scenario: The restored form leaves while Auth is pending

- **WHEN** startup first settles on the matching restored form but it leaves before Auth qualifies ownership and restoration is consumed
- **THEN** discard the snapshot and the associated picker result. Later Auth or picker completions cannot restore them into a newly opened form

### Requirement: Returned images belong to the form that recorded the picker launch

The Public form SHALL restore fields and selection only from a snapshot with a pending picker marker. For a recoverable pick, record the marker and picker owner and hand the snapshot to the platform before launching. Acquire Android lost data once at startup, before another pick. The matching Public form SHALL import it only with a valid marker and matching owner. Any other lost result SHALL be discarded.

#### Scenario: Images picked by the Admin editor

- **WHEN** the process ends while the Admin editor's picker is open, the operator selects an image, and the public form is opened later
- **THEN** startup discards the returned file and a subsequently opened Public form adds nothing

#### Scenario: Startup lost-data read fails

- **WHEN** Android reports an error reading the picker result
- **THEN** recovery retains any authorized fields and available images from the snapshot, logs a best-effort diagnostic and admits no additional images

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

Before publishing the complete encoded snapshot, the Public form SHALL enforce a 64 KiB budget. An oversized snapshot SHALL clear the older snapshot and pending marker. It SHALL preserve the live form and warn before opening the picker that an Android interruption can lose all unsaved work, including existing fields and selected images.

#### Scenario: Oversized rich description

- **WHEN** the current state exceeds the encoded budget at picker launch
- **THEN** no large or stale snapshot is published, the live form is preserved and the pre-launch warning names all unsaved work, including fields and previously selected images

### Requirement: Public image removal retains its exact target

A rendered remove callback SHALL validate its mounted consumer, captured ViewModel, form identity, original index and digest before admission. Deferred removal SHALL act only on the captured digest in the captured live form. A target that disappears or retires after valid admission SHALL be a no-op. An invalid index at admission SHALL remain a failure.

#### Scenario: An old remove button is invoked after a list or owner change

- **WHEN** a callback rendered for image A is invoked after B occupies its slot or the original owner or form is obsolete
- **THEN** no removal is admitted and the callback publishes no feedback

#### Scenario: Images shift after removal is admitted

- **WHEN** a valid removal of A is deferred and the selection order changes before execution
- **THEN** the execution removes A only if it still belongs to the captured live form and leaves the new occupant of the original index intact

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

Progress SHALL show running as soon as submit is admitted and block departure while it runs. A valid acknowledgement SHALL reset the live form once before success navigation. Failure SHALL preserve the form and use Back, Home or `Torna al modulo` without immediate retry. Restored idle Progress SHALL warn that the previous send may have arrived and another send may duplicate it, then offer return without sending anything.

#### Scenario: Ordinary or runtime failure

- **WHEN** Progress reports an application or handled runtime failure
- **THEN** returning to the form leaves its identity, fields and images available. Home applies the normal dirty-exit decision.

#### Scenario: Successful Progress actions

- **WHEN** the current submission was acknowledged and the form reset
- **THEN** Back or `Nuovo suggerimento` reveals the clean form and Home leaves it without another reset

#### Scenario: Progress restores after an interrupted send

- **WHEN** Progress is restored without a live attempt after process death
- **THEN** it reports that the earlier outcome is unknown, warns against a duplicate and can return to a fresh form without replay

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

### Requirement: Admin image intake uses current capacity

Admin SHALL apply the shared intake rules in `submission-image-upload` using the combined count of local selections and already-associated images. Count an associated image once. A genuine new target starts with zero remote associations. An existing target requires a complete current count qualified by account, activation, target and observation. Unknown capacity blocks intake without removing accepted work.

#### Scenario: Capacity follows the current Admin target

- **WHEN** a new editor opens after an existing target that was already full
- **THEN** the new target starts at zero associations and only its own selections count
- **AND** an existing target with four confirmed associations can admit just one more image under the shared intake rules

#### Scenario: Existing association count is unknown or stale

- **WHEN** there is no complete count from the current target's qualifying observation
- **THEN** intake is unavailable and existing selections and receipts remain available

### Requirement: Admin Save retries skip confirmed work within the open editor

An Admin Save SHALL capture fields and ordered image identities. Settle the field phase and adopt the Create target before attaching captured images in order. Skip a no-op field Update and confirmed uploads or associations. On definitive rejection identifying an unusable receipt, drop it so the next Save prepares the file again. Closing the editor discards unsaved files and receipts. Uploaded, unassociated images remain subject to orphan cleanup.

#### Scenario: Save completes after the editor changes

- **WHEN** a Save of fields A and its selected images completes while the live editor contains newer work B
- **THEN** only captured, confirmed work becomes saved and B stays live and unsaved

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

#### Scenario: Original retry meets a concurrent write

- **WHEN** the operator explicitly retries the captured Update and the server rejects its exact version
- **THEN** no newer version is substituted and no success is inferred. A new qualifying read is required

#### Scenario: Ambiguous Update followed by a different version

- **WHEN** an Update's response is lost and read-back finds the row at another version with different fields
- **THEN** local fields are kept, no Save is sent automatically, the editor reports an unconfirmed outcome, and a new Save uses the exact observed version only after the operator explicitly accepts that baseline and separately invokes Save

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
- **THEN** local fields and images remain in the editor and ordinary Save stays blocked until a valid comparison choice or a new compatible observation
- **AND** comparison and Keep Local are defined in the Admin editor capability. An already admitted ambiguous Update keeps its own recovery rules.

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

### Requirement: Legacy drafts and staged files are removed at upgrade

The upgrade SHALL open the existing store with the four draft and staging entities removed from the model. Startup SHALL remove only the two legacy staging trees without following links outside them. Missing trees count as clean. An interrupted or failed cleanup SHALL be retried on a later startup without blocking normal use.

#### Scenario: Store from an earlier version

- **WHEN** a user upgrades with earlier Public and Admin drafts, staged files, favourites and settings
- **THEN** the four retired entities and the two staging trees are removed, surviving data remain usable, editors open fresh and nothing is uploaded or submitted

#### Scenario: Startup cleanup encounters a failure or link

- **WHEN** a staging tree remains after an interrupted cleanup or a path segment is linked outside its owned root
- **THEN** the app remains usable, never traverses the link and retries remaining eligible cleanup on a later startup
