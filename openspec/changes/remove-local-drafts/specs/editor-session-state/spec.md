## Purpose

Define ownership and lifetime of unsaved Public and Admin editor state, including Android recovery after image picking or opening legal links and removal of legacy local drafts.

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

Each Public form instance SHALL own one in-memory ViewModel shared with its Progress child. Clean exit or confirmed discard SHALL retire the owner. Cancellation SHALL keep it. A newly opened form SHALL have a new identity unless it consumes an eligible Android form snapshot.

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

### Requirement: Android picker interruption can restore the Public form

A valid Android snapshot with a pending picker marker SHALL restore the Public form's identity, fields and available photos already selected when the picker opened. Preserve their order. Invite the user to select any new photos again. Results from the interrupted request SHALL never populate either editor. A result from a still-live picker request SHALL follow its original editor and form.

#### Scenario: Activity recreated during public picking

- **WHEN** Android recreates the Activity while the Public picker is open and restores a valid snapshot
- **THEN** the form returns with its previous fields and available photos and asks the user to choose any new photos again

#### Scenario: Process death followed by late picker data

- **WHEN** Android kills the process while the Public picker is open and the plugin subsequently caches a result
- **THEN** the qualified form retains only its previous available photos and the late result never appears in it or in a later form

#### Scenario: Public or Admin opens normally

- **WHEN** either editor opens normally after an interrupted picker, including opening Public after an Admin pick
- **THEN** the fresh editor starts without lost picker images or a restoration warning

#### Scenario: A previously selected photo is unavailable

- **WHEN** a valid Public snapshot contains a reference to a previously selected photo that is no longer available
- **THEN** the form retains the other fields and available photos and displays one warning in the existing snack bar
- **AND** the warning identifies the loss of previously selected photos and asks the user to select them again along with any new photos from the interrupted pick

#### Scenario: A restored Public form has unreadable state

- **WHEN** startup identifies a Public picker restoration but its form snapshot cannot be read
- **THEN** the form opens fresh and the existing warning snack bar asks the user to choose photos again

### Requirement: Android legal links preserve the Public form through interruption

Before opening Terms or Privacy from the Public form on Android, capture that form in the same bounded restoration scope as image picking, with a legal-link marker. A qualified restore SHALL preserve the form identity, fields and available selected photos without relaunching the link. Retire the marker and snapshot on live foreground return, failed launch, any form edit, superseding action, exit or owner loss.

#### Scenario: Android interrupts the form while a legal document is open

- **WHEN** Android recreates the Activity or ends the process after the form opens Terms or Privacy, and provides a valid snapshot
- **THEN** the qualified form restores its earlier state without reopening the document or warning about a new photo selection
- **AND** if an earlier photo is unavailable, the existing snack bar asks the user to select that photo again

#### Scenario: A legal launch completes before the reader returns

- **WHEN** the launcher accepts the handoff and the original form is still live
- **THEN** the snapshot remains eligible during the absence and is retired when that same form regains the foreground
- **AND** a failure clears the launch's snapshot and leaves the in-memory form usable with the existing error feedback

#### Scenario: The form is edited while the legal-link marker is live

- **WHEN** a field or the Terms checkbox changes after a legal launch without a background and foreground cycle
- **THEN** the same edit clears the pending marker and snapshot immediately, keeps the new live value, and prevents a later restart from restoring older values

### Requirement: Public form restoration survives the root Sync gate

The bounded snapshot SHALL survive the root Sync gate within its startup restoration. After Auth qualifies the owner, an already restored matching Public form SHALL adopt it once. If that startup's Sync replaced the form and returns through validated Home, the root SHALL reopen the matching form once on settled Home. Invalid returns, other destinations, superseding navigation or owner loss SHALL expire the snapshot.

#### Scenario: Cold form restoration while Sync is due

- **WHEN** Android restores a Public snapshot from image picking or a legal link and startup routing replaces the pushed form with `/sync?from=/home`
- **THEN** the qualified snapshot survives Sync, the root opens one Public form over Home after the gate releases, and only that form adopts the original identity, fields and available previous photos

#### Scenario: Sync needs a retry

- **WHEN** the gate from that startup restoration blocks on a failed Sync
- **THEN** the snapshot waits without opening the form until `Riprova` releases the gate
- **AND** repeated router notifications cannot reopen Public or consume the snapshot again

#### Scenario: Sync is fresh and the native stack restores Public directly

- **WHEN** the matching Public route is restored without a Sync replacement
- **THEN** it adopts the qualified snapshot without pushing a second form

#### Scenario: Startup routing settles somewhere else

- **WHEN** startup resolves to an unrelated destination or an invalid `from` falls back to Home
- **THEN** clear the snapshot and marker. Home remains free of any automatic form opening, and a later Public form has a fresh identity and state

#### Scenario: Navigation supersedes restoration while Auth is pending

- **WHEN** the matching restored form leaves or ordinary navigation supersedes the pending Home return before ownership is qualified
- **THEN** the snapshot and reopening authority expire, and later Auth completion cannot affect a new form

### Requirement: Restored state belongs to its account

Before opening the picker or a legal link on Android, the Public form SHALL record its pending marker, current account or explicit signed-out owner, and bounded snapshot in the application restoration scope. After Auth initialization, restore only for that same owner and, if already bound, the same submission account. Missing ownership SHALL reject restoration. Opening either external surface and restoring SHALL NOT create a guest account or start upload or submit.

#### Scenario: First picker use while signed out

- **WHEN** a signed-out user opens the picker before their first submit and the form is restored still signed out
- **THEN** the form restores its selection without creating a guest or binding a submission account

#### Scenario: A session appeared after signed-out picking

- **WHEN** a form launched the picker while signed out and an account is current at restoration
- **THEN** the earlier snapshot is discarded without remote work

#### Scenario: Account changed before restoration

- **WHEN** the guest identity was replaced while the picker was open and the app restarts with another account
- **THEN** the snapshot is discarded and nothing is uploaded

### Requirement: Public restoration snapshots have a size bound

Before publishing the complete encoded snapshot, the Public form SHALL enforce a 64 KiB budget. An oversized snapshot SHALL clear the older snapshot and pending marker. It SHALL preserve the live form and warn before opening the picker or legal link that an Android interruption can lose all unsaved work, including existing fields and selected images.

#### Scenario: Oversized rich description

- **WHEN** the current state exceeds the encoded budget at an eligible launch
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

The Public form SHALL keep one client submission identity while open and through permitted Android form restoration. Success SHALL reset the form with a new identity. Opening a fresh form after an ordinary app restart SHALL use a new identity. Replay guarantees apply only to the hardened server.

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
