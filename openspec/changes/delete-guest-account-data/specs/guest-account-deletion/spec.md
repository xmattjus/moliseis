# Guest Account Deletion

## Purpose

Let people delete the anonymous account Molise Is creates for them and its associated personal data, from the app or with assistance, while published places and events stay readable without identifying material.

## ADDED Requirements

### Requirement: Users can delete their anonymous account from the app

The privacy section of Settings on Android and iOS SHALL offer «Elimina i miei dati». It SHALL explain:
- the effects;
- that the account is deleted immediately;
- that image and published-content cleanup finishes within 30 days of the request.

It SHALL also link to web assistance and require explicit confirmation. The backend SHALL derive the target only from the verified session and accept only anonymous accounts.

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

In one transaction serialized with submission and promotion of the same account, the backend SHALL record review work for each published entry derived from the account's suggestions as they stand at commit, and image work for each image they reference. In the same transaction it SHALL delete those suggestions in every status, their asset rows and the account's quota record.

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

The data transaction SHALL durably record the pending Auth deletion, after which no new suggestion SHALL be accepted for that identity. The backend SHALL then hard-delete the Auth identity, revoking its sessions and refresh tokens. An interrupted deletion SHALL be completed by a retry or by an operator without the app. Suggestions SHALL keep blocking the deletion of an Auth user that still owns them.

#### Scenario: Submission after the data transaction

- **WHEN** the account submits after the data transaction committed but before the Auth deletion
- **THEN** the submission is refused and the Auth deletion is not blocked

#### Scenario: Process stops after the data commit

- **WHEN** the deletion function stops right after the data transaction commits and the app is never reopened
- **THEN** the operator completes the Auth deletion from the pending record and the identity can no longer submit in the meantime

#### Scenario: Direct deletion of a staff or importer account

- **WHEN** an operator deletes a permanent account that owns suggestions directly in Auth
- **THEN** the deletion fails and the suggestions remain intact

#### Scenario: Old token after deletion

- **WHEN** a request presents an access token issued to the deleted account
- **THEN** it cannot create suggestions or upload authorizations

### Requirement: A deletion record outlives pending work

A service-role-only deletion record without the plain account ID SHALL remain until all pending work of the request closes, so a retry can report the deadline, and SHALL then be removed.

#### Scenario: Pending work closes

- **WHEN** the last queued image or review entry of a deleted account closes
- **THEN** its deletion record is removed and a retry with the old credentials reports the account as deleted without pending work

### Requirement: Outcomes distinguish account deletion from pending cleanup

The app SHALL report that the account is deleted only after the backend confirms the Auth deletion. When image or review work remains, it SHALL report that cleanup is pending together with its deadline. It SHALL never present the whole request as completed while work is pending. Pending work SHALL stay traceable server-side by its request time, independently of the app or its credentials.

#### Scenario: Image destroy times out

- **WHEN** the account was deleted and image cleanup is still pending
- **THEN** the app shows the account as deleted and the cleanup as pending with its deadline

#### Scenario: Response lost after deletion

- **WHEN** the account was deleted but the response was lost
- **THEN** a retry with the original credentials reports the account as deleted with the pending-work deadline, and the work stays queued

#### Scenario: Outcome cannot be established

- **WHEN** the original credentials have expired and no confirmation was received
- **THEN** the app shows the outcome as unconfirmed with the web assistance link

### Requirement: Image destruction never breaks a live reference

App-uploaded images SHALL be destroyed only through one path. That path SHALL retire the image before rechecking references, keep any image that is still referenced, destroy the others with CDN invalidation and record the outcome. No new suggestion or association SHALL reference an upload made before its retirement.

#### Scenario: Writer starts before cleanup marks the image

- **WHEN** a public submission or Admin association has read no tombstone and has not committed when cleanup checks the image's references
- **THEN** cleanup waits for it and keeps the image once the reference commits

#### Scenario: Cleanup marks the image before the writer

- **WHEN** cleanup has committed the tombstone before a writer checks it
- **THEN** the writer refuses the reference and no stored row points to a destroyed upload

#### Scenario: Future version presented before destruction is confirmed

- **WHEN** a writer presents a URL of the retired image with a version later than the tombstone while its destruction is unconfirmed
- **THEN** the writer refuses the reference

#### Scenario: Destroy retried after a lost response

- **WHEN** a destroy succeeded but its response was lost, identical bytes were then uploaded again, and the destroy is retried
- **THEN** the retry targets only the originally selected asset and the new upload stays available

#### Scenario: Re-upload after destruction

- **WHEN** identical bytes are uploaded again after the destruction was confirmed, even within the second of the marking
- **THEN** the new upload can be referenced normally

### Requirement: Image cleanup meets the declared deadlines

Images recorded by an account deletion and no longer referenced SHALL be destroyed within 30 days of the request. A recorded image still referenced by another suggestion or by published media SHALL be kept and leave the deletion scope, since the deleted account's association is already removed. App-uploaded images that no row references SHALL be destroyed no later than 30 days after upload. Overdue work SHALL be reported to the operator.

#### Scenario: Recently uploaded image of a deleted account

- **WHEN** an account is deleted one day after uploading an exclusive image
- **THEN** that image is destroyed within 30 days of the deletion request, independently of its age

#### Scenario: Recorded image shared with another account

- **WHEN** an image recorded by an account deletion is still referenced by another guest's suggestion
- **THEN** the image is kept and its queue entry closes without destruction

#### Scenario: Upload never submitted

- **WHEN** an image was uploaded but never referenced
- **THEN** it is destroyed no later than 30 days after upload

### Requirement: Published entries are kept and reviewed

Deletion SHALL NOT remove published places or events. Each queued entry SHALL be resolved within 30 days of the request. Resolution SHALL redact identifying title, descriptions, credits and metadata and replace or remove identifying photos. It SHALL keep factual content, the entry's identity, legitimate third-party credits and non-identifying contributed photos.

#### Scenario: Contributor named in title with a third-party photo credit

- **WHEN** a reviewed entry has the contributor's name in its title and a legitimate third-party photo credit
- **THEN** the name is removed from title, slug and social metadata while the third-party credit remains

### Requirement: Review context is minimal and temporary

Each queued entry SHALL keep a snapshot of the contributed material sufficient to identify what to review, accessible only to authorized operators. The snapshot SHALL be deleted when the entry is resolved or 30 days after the request, whichever comes first.

#### Scenario: Snapshot lifecycle

- **WHEN** a queued entry is resolved
- **THEN** its snapshot is deleted and no public or authenticated client role can ever read it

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

### Requirement: Anonymous identities exist only for contributions

The app SHALL NOT create an anonymous account at startup, after an Admin logout, after deletion or from the shared upload and submit transport. A public submit attempt SHALL create one at its entry when no session exists and SHALL otherwise reuse the existing session, including a permanent one. A creation failure SHALL reach the attempt as an expected, retryable failure that preserves the draft. Catalog browsing and sync SHALL work without a session.

#### Scenario: Browsing without contributing

- **WHEN** a fresh installation starts, syncs and browses the catalog without contributing
- **THEN** no anonymous account is created

#### Scenario: First contribution

- **WHEN** the user submits a first contribution without a session
- **THEN** an anonymous account is created before upload preparation and the submission proceeds with it

#### Scenario: Creation fails

- **WHEN** anonymous sign-in fails at the start of a public attempt
- **THEN** no upload or submit starts, a retryable failure is reported and the draft is kept

#### Scenario: Staff session submits publicly

- **WHEN** a staff member who left the Workspace without logging out submits a public suggestion
- **THEN** the submission proceeds under that permanent session, as before

#### Scenario: Admin upload without a session

- **WHEN** Admin authority or its session is lost while an Admin upload is in progress
- **THEN** the upload does not create an anonymous session

### Requirement: Anonymous and Admin sign-ins never overlap

Guest sign-in, the local session end after deletion and the Admin operations that can replace or end the session SHALL share one admission on the shared client, so only one runs at a time. An Admin login SHALL hold its single reservation until its rejected-login cleanup completes. A refused guest sign-in SHALL be reported as an expected, retryable failure.

#### Scenario: Overlapping sign-ins

- **WHEN** an Admin password sign-in is pending and the user starts a public submit from Explore, or the reverse
- **THEN** only one sign-in runs at a time, and no request of the public attempt is sent with an identity other than the one it started with

### Requirement: The device retires account-bound state

After the deletion is confirmed, the app SHALL durably record which draft identity to retire. It SHALL remove that draft and its staged files and end the requesting session only if it is still current. It SHALL consider retirement complete only after each step is confirmed, resuming at the next start otherwise. A successor session and its draft SHALL be preserved. Catalog, favourites and general settings SHALL remain available.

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

### Requirement: Email verification only locates contact data

Assistance SHALL act only after a challenge proves control of the requester's email address. It SHALL anonymize the contact details of suggestions that carry that address and stop their notifications. Deleting those suggestions or any account SHALL require further proof covering that scope. Assistance SHALL never delete on email match alone.

#### Scenario: Another account used the requester's address

- **WHEN** account A entered an address controlled by B and B completes the challenge
- **THEN** B's address is removed from A's suggestions while account A and its contributions remain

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
