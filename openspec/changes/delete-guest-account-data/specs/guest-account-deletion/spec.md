# Guest Account Deletion

## Purpose

Let people delete the anonymous account Molise Is creates for them and its submission data from the app, while published places and events stay readable.

## ADDED Requirements

### Requirement: Users can delete their anonymous account from the app

The privacy section of Settings on Android and iOS SHALL offer «Elimina i miei dati». Before confirmation it SHALL explain the effects and that the account is deleted when the request is processed, and in any case within 30 days. It SHALL also link to the web help page and require explicit confirmation. The backend SHALL derive the target only from the verified session and accept only anonymous accounts.

#### Scenario: Cancelled confirmation

- **WHEN** the user dismisses the confirmation
- **THEN** no request is sent and no local or remote data changes

#### Scenario: Permanent session on the device

- **WHEN** a staff member with a permanent session opens «Elimina i miei dati»
- **THEN** the app explains that in-app deletion covers the guest account, links to the web help page and sends no deletion request

#### Scenario: Invalid target or authority

- **WHEN** a request carries another account identifier, comes from a permanent account or has no valid session
- **THEN** no account or data is deleted and no other account's state is disclosed

### Requirement: The deletion request runs under the confirmed identity

The app SHALL capture the identity current when the user confirms, and SHALL send every authenticated deletion request only with that identity's session. A token refresh of that identity SHALL be accepted.

#### Scenario: Session changes before sending

- **WHEN** guest A confirms, and guest B becomes current while the marker is being persisted
- **THEN** no deletion request is sent under B, and A's request is sent only while A's session is current

### Requirement: Account data removal is atomic

In one transaction serialized with submission and promotion of the same account, the backend SHALL delete the account's suggestions in every status, their asset rows and the account's quota row, and SHALL record a review entry for each published entry derived from those suggestions as they stand at commit. The operation SHALL be enabled only after a check has resolved every accepted suggestion without a promotion link, so that a missing link always means the suggestion was not published.

#### Scenario: Promotion completes just before deletion

- **WHEN** a staff promotion of one of the account's suggestions commits before the deletion takes its locks
- **THEN** the resulting published entry has a review entry

#### Scenario: Historical publication without a link

- **WHEN** an accepted suggestion was published before promotion links existed and has neither a place nor an event link
- **THEN** the operation is not enabled until that suggestion is linked through verified evidence or placed under manual review with its evidence, and acceptance alone never produces a link

#### Scenario: Accepted suggestion never published

- **WHEN** an accepted suggestion has no link and the pre-activation check confirmed it was never published
- **THEN** it is deleted without a review entry

#### Scenario: Promotion waits on deletion

- **WHEN** a staff promotion waits on the deletion transaction
- **THEN** it finds no suggestion after the commit and publishes nothing

### Requirement: No submission data survives or reappears after the data commit

After the data transaction commits, no suggestion or quota row of that identity SHALL exist, and no later submission attempt SHALL create one, even transiently committed, including the first submission of an identity that had no quota row.

#### Scenario: First submission races the deletion

- **WHEN** a guest with no quota row submits for the first time while its deletion runs
- **THEN** either the suggestion commits first and is deleted by the transaction, or the submission is refused

#### Scenario: Submission after the data commit

- **WHEN** the identity submits after the data transaction committed
- **THEN** the submission is refused, no quota row exists afterwards and the Auth deletion succeeds

### Requirement: Review entries record minimal evidence

A review entry SHALL hold the published entry's reference and the request time. Until it is resolved it SHALL also hold the contributor's declared contact name and email and the asset IDs of the deleted submission, as unverified evidence, and nothing else from it. Review entries SHALL be readable only by the service role.

#### Scenario: Entry recorded without a content copy

- **WHEN** a deleted suggestion had been promoted
- **THEN** its review entry holds the reference, the request time and the evidence fields, and no title, description or other contributed text

### Requirement: The Auth identity is deleted after its data

The data transaction SHALL durably record the deletion, after which no new suggestion or upload authorization SHALL be accepted for that identity. The backend SHALL then hard-delete the Auth identity, revoking its sessions and refresh tokens. An interrupted deletion SHALL be completed by a retry or by an operator without the app. Suggestions SHALL keep blocking the deletion of an Auth user that still owns them.

#### Scenario: Process stops after the data commit

- **WHEN** the deletion function stops right after the data transaction commits and the app is never reopened
- **THEN** the operator completes the Auth deletion from the record alone, without the app, the original access token or enumeration of Auth users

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

Upload preparation SHALL refuse an identity whose deletion is recorded. An upload authorized before the record became visible SHALL NOT be referenceable by the deleted identity; another account MAY reference the same image.

#### Scenario: Preparation races the data commit

- **WHEN** a preparation passes the identity check just before the deletion commits and its upload completes up to one hour later
- **THEN** the deleted identity cannot reference that upload

### Requirement: The deletion record survives until the Auth deletion is confirmed

A service-role-only deletion record SHALL exist from the data commit. It SHALL hold the plain account ID only while the Auth deletion is pending and SHALL clear it when the Auth deletion is confirmed, which completes the record. A completed record SHALL keep only what confirms the outcome and SHALL be removed by the first scheduled run after 30 days from completion. No record SHALL be removed before completion.

#### Scenario: Receipt after completion

- **WHEN** a request completed less than 30 days ago
- **THEN** its recovery tokens still report the account as deleted

#### Scenario: Expired record

- **WHEN** the scheduled run finds a record completed more than 30 days ago
- **THEN** it removes the record, and a status request with its token then finds no record

### Requirement: Pending deletions are completed on a schedule

A scheduled job SHALL run the completion of pending Auth deletions and the removal of expired records at least weekly, without the app. A record pending for more than one day SHALL alert the owner, so that a persistent failure is handled well before the 30 days promised in the app. A failed Auth deletion SHALL make the run fail.

#### Scenario: Persistent Auth failure

- **WHEN** a record stays pending because the Auth deletion keeps failing
- **THEN** the run reports a failure, the owner is alerted within a day of the next scheduled run, and the record stays pending until the deletion is confirmed

### Requirement: The outcome is recoverable without the access token

The app SHALL generate a random recovery token, persist it before sending the request and send it only in the request body. The backend SHALL store only digests. A status request with a token SHALL return the Auth deletion state and nothing that identifies the account. A token SHALL authorize no other operation.

#### Scenario: Response lost after deletion

- **WHEN** the account was deleted, the response was lost and the access token has expired
- **THEN** a status request with the recovery token reports the account as deleted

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
- **THEN** the app shows the outcome as unconfirmed with the web help link and keeps the local session and draft

### Requirement: Status requests and deletion requests have separate authority

A status request without a valid access token SHALL reach the backend through the deployed gateway. The deletion request SHALL be refused, before any data change, without a verified anonymous session.

#### Scenario: Status request through the gateway

- **WHEN** a status request with only a recovery token and no access token is sent to the deployed function
- **THEN** it reaches the handler and returns the state, while a deletion request without a verified session is refused before any data changes

### Requirement: Repeated deletion requests are idempotent

An authenticated repeat for an account that already has a record SHALL delete nothing more and return that record. A different recovery token SHALL be added to the record without invalidating earlier ones, which stay valid until the receipt expires.

#### Scenario: Repeat from a second device state

- **WHEN** the first request committed with token A and lost its response, and the still-valid session repeats with token B
- **THEN** no further data is deleted, and both A and B report the outcome until the receipt expires

### Requirement: The device retires account-bound state

After the deletion is confirmed, the app SHALL durably record which draft identity to retire, remove that draft and its staged files, and end the requesting session under the shared Auth admission only if it is still current. It SHALL consider retirement complete only after each step is confirmed, resuming at the next start otherwise. A successor session and its draft SHALL be preserved. Favourites and settings SHALL remain available.

#### Scenario: A newer draft is saved during retirement

- **WHEN** a save replaces the deleted identity's draft A with draft B while retirement runs
- **THEN** B survives, because retirement removes the stored draft only if it is still A, in the same serialized boundary as saves

#### Scenario: A queued save of the deleted draft completes after retirement

- **WHEN** a save of draft A was suspended and completes after retirement removed A
- **THEN** the save is refused and A does not reappear

#### Scenario: Restart after the receipt expired

- **WHEN** the deletion was confirmed, removing A's staged files failed, and the app restarts more than 30 days later with session B active
- **THEN** the durably recorded confirmation lets retirement finish A's files without a status request, and B is untouched

#### Scenario: Staged file removal fails after the draft was cleared

- **WHEN** the persisted draft was cleared but removing its staged files failed, and the app restarts with a successor session that has its own draft
- **THEN** the retry removes the original staged files, and the successor session and its draft remain intact

#### Scenario: Successor session before the local end

- **WHEN** another session was installed on the device after the deletion request was sent
- **THEN** the local end leaves that session untouched and only the requesting session's local state is retired

#### Scenario: Restart after deletion

- **WHEN** the app restarts after a confirmed deletion and before any new contribution
- **THEN** no anonymous account is created, unfinished local cleanup completes and the catalog still syncs

### Requirement: Reading does not depend on the deleted account

App and website SHALL render catalog entries and media without an author value and without any account record.

#### Scenario: Missing author

- **WHEN** a catalog entry or media item has no author value or originated from a deleted account
- **THEN** app and website render it without failure

### Requirement: A web page explains deletion without the app

The public website SHALL provide a route, reachable signed out and linked from the legal pages and store listings, that explains how to delete the account in the app and how to submit a request by email without the app, with the 30-day handling time. It SHALL describe only channels active at its publication.

#### Scenario: Signed-out visitor

- **WHEN** a person without the app opens the route from the Privacy Policy or a store listing
- **THEN** they can read how to send a request and the handling time without signing in

### Requirement: Disclosures follow availability

The in-app deletion text on the website and in the store declarations SHALL be published only when the app version offering it is available, and SHALL name that version. Until then, they SHALL describe only the channels already active. The text SHALL state that a status email already being sent when the deletion is processed may still be delivered to the address given in that suggestion.

#### Scenario: One store makes the build available first

- **WHEN** one store makes the version with «Elimina i miei dati» available before the other
- **THEN** the published text names that version, so neither store's users are told of an action their installed version lacks

#### Scenario: Status email in flight

- **WHEN** a status notification claimed its send before the data commit
- **THEN** that one email may still be delivered, as the text declares, and no notification is admitted for the deleted rows afterwards

### Requirement: The Google Play deletion URL follows the assisted procedure

The deletion URL SHALL be declared to Google Play only once the assisted procedure of `assist-privacy-requests` handles a request from a person without the app up to the outcome its evidence allows.

#### Scenario: App uninstalled

- **WHEN** a person who uninstalled the app starts from the URL declared on Google Play
- **THEN** the request is handled up to the outcome its evidence allows, and an address belonging to another account obtains nothing on that account
