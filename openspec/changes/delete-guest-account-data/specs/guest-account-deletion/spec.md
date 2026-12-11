# Guest Account Deletion

## Purpose

Let people delete the anonymous account Molise Is creates for them and its associated personal data, from the app or with assistance, while published places and events stay readable without identifying material.

## ADDED Requirements

### Requirement: Users can delete their anonymous account from the app

The privacy section of Settings on Android and iOS SHALL offer «Elimina i miei dati». Before confirmation it SHALL explain the effects and the deadlines that apply. It SHALL also link to web assistance and require explicit confirmation. The backend SHALL derive the target only from the verified session and accept only anonymous accounts.

#### Scenario: Confirmation explains the deadlines

- **WHEN** the user opens «Elimina i miei dati» with a guest session
- **THEN** the confirmation states that the account is deleted when the request is processed and in any case within 30 days, that the review of published entries finishes within 30 days of the request, and that images no longer referenced are removed within 30 days of upload or, if later, of the removal of their last reference, while images still referenced elsewhere are kept

#### Scenario: Cancelled confirmation

- **WHEN** the user dismisses the confirmation
- **THEN** no request is sent and no local or remote data changes

#### Scenario: Permanent session on the device

- **WHEN** a staff member with a permanent session opens «Elimina i miei dati»
- **THEN** the app explains that in-app deletion covers the guest account, links to web assistance and sends no deletion request

#### Scenario: Invalid target or authority

- **WHEN** a request carries another account identifier, comes from a permanent account or has no valid session
- **THEN** no account or data is deleted and no other account's state is disclosed

### Requirement: Account data removal records pending work atomically

In one transaction serialized with submission and promotion of the same account, the backend SHALL record review work for each published entry derived from the account's suggestions as they stand at commit. In the same transaction it SHALL delete those suggestions in every status, their asset rows and the account's quota record.

#### Scenario: Promotion completes just before deletion

- **WHEN** a staff promotion of one of the account's suggestions commits after deletion started but before its transaction takes the lock
- **THEN** the resulting published entry is in the review queue

#### Scenario: Promotion waits on deletion

- **WHEN** a staff promotion waits on the deletion transaction
- **THEN** it finds no suggestion after the commit and publishes nothing

### Requirement: Deletion serializes with a first submission

The data transaction SHALL serialize with a submission of the same identity even when the identity has no quota row yet.

#### Scenario: First submission races the deletion

- **WHEN** a guest with no quota row submits for the first time while its deletion runs
- **THEN** either the suggestion commits first and is deleted by the transaction, or the submission is refused

### Requirement: The Auth identity is deleted after its data

The data transaction SHALL durably record the deletion, after which no new suggestion or upload authorization SHALL be accepted for that identity. The backend SHALL then hard-delete the Auth identity, revoking its sessions and refresh tokens. An interrupted deletion SHALL be completed by a retry or by an operator without the app. Suggestions SHALL keep blocking the deletion of an Auth user that still owns them.

#### Scenario: Submission after the data transaction

- **WHEN** the account submits after the data transaction committed but before the Auth deletion
- **THEN** the submission is refused and the Auth deletion is not blocked

#### Scenario: Process stops after the data commit

- **WHEN** the deletion function stops right after the data transaction commits and the app is never reopened
- **THEN** the operator completes the Auth deletion from the record alone, without the app, the original access token or enumeration of Auth users, and the identity can no longer submit in the meantime

#### Scenario: Process stops after the Auth deletion but before recording it

- **WHEN** the Auth hard delete succeeded and the process stopped before recording it
- **THEN** a later attempt receives a definitive not-found for that user ID, records the Auth deletion as confirmed and clears the plain user ID

#### Scenario: Transient Auth failure

- **WHEN** the Auth hard delete or lookup fails with an error other than a definitive not-found
- **THEN** the record stays pending Auth deletion and the outcome is not reported as account deleted

#### Scenario: Direct deletion of a staff or importer account

- **WHEN** an operator deletes a permanent account that owns suggestions directly in Auth
- **THEN** the deletion fails and the suggestions remain intact

#### Scenario: Old token after deletion

- **WHEN** a request presents an access token issued to the deleted account
- **THEN** it cannot create suggestions or upload authorizations

### Requirement: Upload authorizations end with the deletion

Upload preparation SHALL refuse an identity whose deletion is recorded. An authorization signed before the record became visible SHALL leave at most an unreferenced upload, removed by the orphan cleanup within its deadline.

#### Scenario: Preparation races the data commit

- **WHEN** a preparation passes the identity check just before the deletion commits and its upload completes up to one hour later
- **THEN** the deleted identity cannot reference that upload, and unless another account legitimately references the same image it is destroyed within 30 days of its upload

### Requirement: The deletion record survives until the request completes

A service-role-only deletion record SHALL exist from the data commit. It SHALL hold the plain account ID only while the Auth deletion is pending, so that an operator can complete it, and SHALL clear it when the Auth deletion is confirmed. It SHALL be completed only when the Auth deletion is confirmed and every review entry is closed. A completed record SHALL keep only what confirms the outcome and SHALL be removed 30 days after completion. No record SHALL be removed before completion.

#### Scenario: Review closes before the Auth deletion

- **WHEN** every review entry is closed while the Auth deletion is still unconfirmed
- **THEN** the record stays, the identity remains refused and the operator can still complete the Auth deletion

#### Scenario: Receipt after completion

- **WHEN** a request completed less than 30 days ago
- **THEN** its recovery token still reports it as completed, meaning that the Auth deletion is confirmed and the review of published entries is closed

### Requirement: The outcome is recoverable without the access token

The app SHALL generate a random recovery token, persist it before sending the request and send it only in the request body. The backend SHALL store only its digest. A status request with the token SHALL return the Auth deletion state, whether review is open and the review deadline, and nothing that identifies the account. The token SHALL authorize no other operation.

#### Scenario: Response lost after deletion

- **WHEN** the account was deleted, the response was lost and the access token has expired
- **THEN** a status request with the recovery token reports the account as deleted with the review deadline

#### Scenario: Request never arrived

- **WHEN** the status request finds no record and the requesting session is still usable
- **THEN** the app repeats the authenticated request with the same token

### Requirement: Status never overstates the outcome

A missing record SHALL never be reported as a completed deletion. A record still pending Auth deletion SHALL be reported as in progress.

#### Scenario: Auth deletion still pending

- **WHEN** a status request finds a record whose Auth deletion is not yet confirmed
- **THEN** the app shows the deletion as in progress and keeps its marker, session and draft

#### Scenario: Outcome cannot be established

- **WHEN** the status request finds no record and the requesting session is no longer usable
- **THEN** the app shows the outcome as unconfirmed with the web assistance link and keeps the local session and draft

### Requirement: Status requests and deletion requests have separate authority

A status request without a valid access token SHALL reach the backend through the deployed gateway. The deletion request SHALL be refused, before any data change, without a verified anonymous session.

#### Scenario: Status request through the gateway

- **WHEN** a status request with only a recovery token and no access token is sent to the deployed function
- **THEN** it reaches the handler and returns the state, while a deletion request without a verified session is refused before any data changes

### Requirement: Repeated deletion requests are idempotent

An authenticated repeat for an account that already has a record SHALL delete nothing more and return that record. If it carries a different recovery token, that token SHALL replace the stored one.

#### Scenario: Repeat after local state loss

- **WHEN** the device lost its marker and the still-valid session repeats the deletion with a new token
- **THEN** no further data is deleted, the existing record's state is returned and the new token reads the status from then on

### Requirement: Outcomes state only what the backend knows

The app SHALL report that the account is deleted only after the backend confirms the Auth deletion. While review of published entries is open, it SHALL state the review deadline, 30 days after the request. For images it SHALL explain the general removal rule and SHALL NOT state a date or that the request's images are already destroyed, because image cleanup is not tracked per request.

#### Scenario: Account deleted, images not yet swept

- **WHEN** the account was deleted and its former images have not yet been destroyed
- **THEN** the app shows the account as deleted, the review deadline if review is open, and the general image rule, without claiming the images are already removed

### Requirement: Image destruction never breaks a live reference

App-uploaded images SHALL be destroyed only through one path, which acts only on app-upload IDs of the project's cloud. That path SHALL retire the image before rechecking references, keep any image that is still referenced, destroy the others with CDN invalidation and record the outcome. No new suggestion or association SHALL reference an upload made before its retirement, and upload preparation SHALL NOT return an image being retired.

#### Scenario: Writer starts before cleanup marks the image

- **WHEN** a public submission or Admin association has read no tombstone and has not committed when cleanup checks the image's references
- **THEN** cleanup waits for it and keeps the image once the reference commits

#### Scenario: Cleanup marks the image before the writer

- **WHEN** cleanup has committed the tombstone before a writer checks it
- **THEN** the writer refuses the reference and no stored row points to a destroyed upload

#### Scenario: Future version presented before destruction is confirmed

- **WHEN** a writer presents a URL of the retired image with a version later than the tombstone while its destruction is unconfirmed
- **THEN** the writer refuses the reference

#### Scenario: Preparation during an unconfirmed destruction

- **WHEN** upload preparation finds an existing image whose destruction is unconfirmed
- **THEN** it returns a distinct retryable error and no URL of that image

#### Scenario: Destroy retried after a lost response

- **WHEN** a destroy succeeded but its response was lost, identical bytes were then uploaded again, and the destroy is retried
- **THEN** the retry targets only the originally selected asset and the new upload stays available

#### Scenario: Re-upload after destruction

- **WHEN** identical bytes are uploaded again after the destruction was confirmed, even within the second of the marking
- **THEN** the new upload can be referenced normally

### Requirement: Image cleanup meets the declared deadlines

One cleanup job SHALL destroy unreferenced app uploads within 30 days of upload or, if later, 30 days after their last reference is removed, including references removed by an account deletion. Images still referenced elsewhere SHALL be kept. An account deletion SHALL NOT need a per-request image queue. The job SHALL report failed destroys and incomplete scans.

#### Scenario: Recently uploaded image of a deleted account

- **WHEN** an account is deleted one day after uploading an exclusive image
- **THEN** that image is destroyed within 30 days of the deletion request, independently of its age

#### Scenario: Image shared with another account

- **WHEN** an image of a deleted account is still referenced by another guest's suggestion
- **THEN** the image is kept

#### Scenario: Upload never submitted

- **WHEN** an image was uploaded but never referenced
- **THEN** it is destroyed no later than 30 days after upload

#### Scenario: Reference removed after a long time

- **WHEN** staff removes the only reference to an image uploaded 40 days earlier
- **THEN** the image is destroyed within 30 days of the removal, normally at the next weekly run

### Requirement: Image cleanup leaves margin for a skipped run

The weekly job SHALL take unreferenced uploads older than 7 days, so that with one skipped run the first attempt still leaves at least 9 days before each declared deadline. Every run SHALL resolve all unconfirmed tombstones before taking new candidates.

#### Scenario: One weekly run is skipped

- **WHEN** an orphan becomes a candidate and the next weekly run does not happen
- **THEN** the operator is alerted, and the recovery run or the following run still destroys it within 30 days of its upload

### Requirement: Missed or incomplete cleanup runs are detected and recovered

Every run SHALL record a summary outcome, and a report-only run SHALL NOT count as a successful cleanup. A Sentry cron monitor, independent of the job's schedule, SHALL alert the owner within 24 hours of the scheduled time when a run does not start, reports a failure or exceeds its maximum duration. Check-ins SHALL carry no user data or asset URLs. A manual recovery run SHALL follow without waiting for the next scheduled run.

#### Scenario: Scan incomplete with a provider error

- **WHEN** a run's Cloudinary listing stops early or a destroy fails, in the same cycle as a skipped run
- **THEN** the run is recorded as incomplete, the operator is alerted, and a recovery run within the margin completes the scan and retries the destroy

#### Scenario: Process stops between destroy and confirmation

- **WHEN** the tool destroyed an orphan and stopped before confirming its tombstone
- **THEN** the next run resolves the unconfirmed tombstone from its recorded `asset_id`, and identical bytes can be uploaded and referenced again

### Requirement: Published entries are kept and reviewed

Deletion SHALL NOT remove published places or events. Each review entry SHALL be resolved within 30 days of the request. Resolution SHALL remove the contributor's personal data still carried by the entry, in title, descriptions, credits, metadata and photos. It SHALL keep objective information, the entry's identity, legitimate third-party credits and contributed photos without personal data.

#### Scenario: Contributor named in title with a third-party photo credit

- **WHEN** a reviewed entry has the contributor's name in its title and a legitimate third-party photo credit
- **THEN** the name is removed from title, slug and social metadata while the third-party credit remains

### Requirement: Review entries hold minimal evidence and no content copy

A review entry SHALL hold the published entry's reference, the request time, its status and the outcome with a short reason. Until resolution it SHALL also hold the contributor's declared contact name and email and the asset IDs of the deleted submission, and nothing else from it. Resolution SHALL clear that evidence. Entries SHALL be readable only by authorized operators, who review the current published entry against the evidence.

#### Scenario: Several people named in the published entry

- **WHEN** a published entry names an organizer, a photographer and a contact address, and its submission was deleted
- **THEN** an operator without prior knowledge identifies from the evidence which name, address and photos belong to the contributor and removes only those

#### Scenario: Entry resolved

- **WHEN** an operator resolves a review entry
- **THEN** the entry records the outcome and reason, the contributor evidence is cleared and no copy of the contributed content exists in the queue

### Requirement: Reading does not depend on the deleted account

App and website SHALL render catalog entries and media without an author value and without any account record.

#### Scenario: Missing author

- **WHEN** a catalog entry or media item has no author value or originated from a deleted account
- **THEN** app and website render it without failure

### Requirement: Corrections reach distributed copies

A review correction SHALL reach existing app installations through sync and the website through a corrective deploy. An identifying old URL SHALL no longer be served.

#### Scenario: Distributed copies converge

- **WHEN** a reviewed entry has been corrected
- **THEN** an installation that cached it shows the corrected entry after its next successful sync, and the website serves the corrected entry and no longer serves an identifying old URL after the deploy

### Requirement: The device retires account-bound state

After the deletion is confirmed, the app SHALL durably record which draft identity to retire, remove that draft and its staged files, and end the requesting session under the shared Auth admission only if it is still current. It SHALL consider retirement complete only after each step is confirmed, resuming at the next start otherwise. A successor session and its draft SHALL be preserved. Favourites and settings SHALL remain available.

#### Scenario: Staged file removal fails after the draft was cleared

- **WHEN** the persisted draft was cleared but removing its staged files failed, and the app restarts with a successor session that has its own draft
- **THEN** the retry removes the original staged files, and the successor session and its draft remain intact

#### Scenario: Successor session before the local end

- **WHEN** another session was installed on the device after the deletion request was sent
- **THEN** the local end leaves that session untouched and only the requesting session's local state is retired

#### Scenario: Restart after deletion

- **WHEN** the app restarts after a confirmed deletion and before any new contribution
- **THEN** no anonymous account is created, unfinished local cleanup completes and the catalog still syncs

### Requirement: Web assistance works without the app

The public website SHALL provide a route, reachable signed out and linked from the legal pages and store listings, explaining how to make a request without the app or credentials and stating the 30-day handling time.

#### Scenario: Signed-out visitor

- **WHEN** a person without the app opens the route from the Privacy Policy or a store listing
- **THEN** they can read how to send a request and the handling time without signing in

### Requirement: Assisted actions are proportional to verifiable evidence

Submitting a request through assistance SHALL NOT by itself identify the account to act on. Proof of control of an email address, by challenge, SHALL allow only anonymizing the contact details of suggestions that carry that address and stopping their notifications. Verifiable evidence about one suggestion SHALL allow only a manual evaluation limited to that suggestion and the data the evidence covers. Deleting an account SHALL require verifiable proof tied to that guest identity.

#### Scenario: Another account used the requester's address

- **WHEN** account A entered an address controlled by B and B completes the challenge
- **THEN** B's address is removed from A's suggestions while account A and its contributions remain

### Requirement: Assistance neither over-identifies nor over-discloses

Assistance SHALL never delete on email match alone and SHALL NOT require an identity document routinely. When a request cannot be linked to an account, the reply SHALL say so. No reply SHALL reveal other people's data.

#### Scenario: Request that cannot be linked to an account

- **WHEN** a person who lost the app session asks to delete their account and provides no proof tied to that guest identity
- **THEN** the operator states that the request could not be linked to an account and applies only the actions the verified evidence supports

### Requirement: Disclosures match the released behaviour

Before release, the Privacy Policy, Terms and store declarations SHALL describe:
- the released paths;
- the 30-day deadlines;
- the scope of email-based assistance;
- residual provider retention.

The Terms SHALL state that the licence on submitted content survives deletion of the technical identity.

#### Scenario: Release check

- **WHEN** the app version with «Elimina i miei dati» is submitted to the stores
- **THEN** the signed-out legal pages, the assistance route and the store declarations describe the same paths, deadlines and limits
